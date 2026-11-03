import 'dart:async';
import 'dart:isolate';
import 'dart:math' show sqrt;

import 'package:flutter/foundation.dart';
import 'package:flutter_open_chinese_convert/flutter_open_chinese_convert.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sherpa_onnx/sherpa_onnx.dart' as sherpa_onnx;

import 'asr_models.dart';
import 'funasr_ffi.dart';
import 'model_downloader.dart';

/// Two-pass ASR engine.
///
/// Pass 1 (draft): the per-language streaming upgrade (background download)
/// runs on the VAD isolate — emits live, unpunctuated text while the user
/// speaks. All app languages are covered (zh/en/yue); until the upgrade
/// lands there is no draft text, only pass-2 finals.
/// Pass 2 (final): on each VAD segment end, the segment's audio goes to the
/// ASR isolate, the selected model (SenseVoice or the user-chosen dedicated
/// model) re-transcribes it (accurate + punctuation) and the UI replaces
/// that segment's draft.
///
/// User settings live here and persist via shared_preferences:
///   - defaultLanguage: preselected by the new-conversation setup page.
///   - modelChoice: per-language model id ('bundled' = recommended, or a
///     DedicatedModel id).
///   - language/script: effective per-conversation values, owned by the
///     setup page / quick picker, never reset by the engine.
/// Traditional Chinese output is produced in the UI isolate with OpenCC
/// (s2t) — the platform channel cannot run in the background isolates.
///
/// Message flow (mirrors the sherpa-onnx flutter example):
///   UI -> VAD isolate:            _AudioChunk
///   VAD isolate -> UI:            _DraftText / _SpeechState / _SegmentDetected
///   VAD isolate -> ASR isolate:   _AsrSegmentRequest
///   ASR isolate -> UI:            _SegmentFound
///   UI -> ASR isolate:            _RebuildFinal
///   UI -> VAD isolate:            _SetDraftEnabled
enum EngineState { uninitialized, initializing, ready, error }

class FinalSegment {
  final int index;
  String raw; // model output (Simplified Chinese for zh)
  String text; // display text (converted when script == traditional)
  // True once text is in its final display form (immediately for
  // simplified, after OpenCC for traditional) — the save flow waits for it.
  bool converted = false;
  // Manually entered or user-edited text — script switches must not
  // reconvert (or revert) it.
  bool edited = false;
  // True while pass 2 is still decoding — text holds the draft preview
  // until the final result replaces it in place.
  bool decoding = false;
  // Segment start in seconds relative to the conversation's audio start
  // (null for manual/editor lines). Drives timestamped exports.
  double? start;
  FinalSegment(this.index, {this.raw = ''}) : text = raw;
}

class AsrService extends ChangeNotifier {
  EngineState state = EngineState.uninitialized;
  String? error;
  final List<FinalSegment> finals = [];
  String draft = '';
  bool isSpeech = false;

  // ── User settings ──
  /// Persisted default, preselected by the new-conversation setup page.
  String defaultLanguage = 'zh';
  /// Per-language model choice: language -> model id; 'bundled' means
  /// "recommended" (a legacy stored value — new flows always store real ids).
  final Map<String, String> modelChoice = {
    'zh': 'bundled',
    'yue': 'bundled',
    'en': 'bundled',
  };
  /// Effective values for the current conversation.
  String language = 'zh';
  String script = 'simplified';
  String? modelsDir;

  /// Model download progress by model id (drives the home progress bar and
  /// the settings page rows).
  final Map<String, DownloadProgress> downloads = {};

  static const _prefDefaultLanguage = 'asr.default.language';
  static const _prefModelChoice = 'asr.model.';

  /// A draft pass exists for the session language only when its streaming
  /// upgrade is on disk — there is no bundled streaming model to fall back on.
  bool get _draftSupported {
    const draftable = ['zh', 'en', 'yue'];
    final dir = modelsDir;
    if (!draftable.contains(language) || dir == null) return false;
    return draftModelFor(language)?.isDownloaded(dir) ?? false;
  }

  // Segment indices are monotonic across sessions; on reset we drop results
  // still in flight from before the reset. Manual segments count down from
  // -1 so they can never collide with VAD segment indices.
  int _maxIndex = -1;
  int _resetBarrier = -1;
  int _manualSeq = 0;
  String _draftRaw = '';

  /// Samples fed to [acceptWaveform] for the current conversation (including
  /// the resume base) — the audio-clock source for segment start times.
  int samplesFed = 0;

  Isolate? _vadIsolate;
  Isolate? _asrIsolate;
  SendPort? _vadSendPort;
  SendPort? _asrSendPort;
  ReceivePort? _vadReceivePort;
  ReceivePort? _asrReceivePort;

  /// Copy bundled assets to disk without starting the isolates — enough for
  /// download/delete state checks. Tolerates failures (test env, early boot).
  Future<void> ensureModelsDir() async {
    if (modelsDir != null) return;
    try {
      modelsDir = await prepareModels();
    } catch (_) {}
  }

  Future<void> init() async {
    if (state != EngineState.uninitialized) return;
    state = EngineState.initializing;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      defaultLanguage = prefs.getString(_prefDefaultLanguage) ?? defaultLanguage;
      for (final lang in modelChoice.keys.toList()) {
        final v = prefs.getString('$_prefModelChoice$lang');
        if (v != null) modelChoice[lang] = v;
      }

      final modelsDir = await prepareModels();
      this.modelsDir = modelsDir;

      _asrReceivePort = ReceivePort();
      _vadReceivePort = ReceivePort();
      _asrIsolate = await Isolate.spawn(
        _asrIsolateEntry,
        _AsrInitRequest(
          readyPort: _asrReceivePort!.sendPort,
          resultPort: _vadReceivePort!.sendPort,
          modelsDir: modelsDir,
          language: language,
          choices: Map.of(modelChoice),
        ),
      );
      _asrSendPort = await _asrReceivePort!.first
          .timeout(const Duration(seconds: 120)) as SendPort;

      final vadReady = Completer<void>();
      var initDone = false;
      _vadReceivePort!.listen((message) {
        if (!initDone) {
          initDone = true;
          if (message is SendPort) {
            _vadSendPort = message;
            vadReady.complete();
          } else {
            vadReady.completeError(Exception('Unexpected VAD init: $message'));
          }
          return;
        }
        _onWorkerMessage(message);
      });

      _vadIsolate = await Isolate.spawn(
        _vadIsolateEntry,
        _VadInitRequest(
          asrSegmentPort: _asrSendPort!,
          uiSendPort: _vadReceivePort!.sendPort,
          modelsDir: modelsDir,
          draftEnabled: _draftSupported,
          draftLanguage: language,
        ),
      );
      await vadReady.future.timeout(const Duration(seconds: 120));

      state = EngineState.ready;
      // Punctuation is an automatic enhancement for every user (bundled
      // included) — fetch it in the background when missing.
      unawaited(_ensurePunctDownloaded());
      // Same for the per-language draft upgrade — invisible, no settings UI.
      unawaited(_ensureDraftDownloaded());
    } catch (e) {
      state = EngineState.error;
      error = '$e';
    }
    notifyListeners();
  }

  Future<void> _ensurePunctDownloaded() async {
    final dir = modelsDir;
    if (dir == null || punctModel.isDownloaded(dir)) return;
    try {
      await downloadDedicated(punctModel);
    } catch (_) {
      // Enhancement only — the next launch tries again.
    }
  }

  /// Download the current language's draft upgrade in the background, then
  /// hot-swap the running VAD isolate onto it.
  Future<void> _ensureDraftDownloaded() async {
    final dir = modelsDir;
    final m = draftModelFor(language);
    if (dir == null || m == null || m.isDownloaded(dir)) return;
    try {
      await downloadDedicated(m);
      _vadSendPort?.send(_SetDraftEnabled(_draftSupported, language: language));
    } catch (_) {
      // Enhancement only — the next launch tries again.
    }
  }

  void _onWorkerMessage(dynamic message) {
    if (message is _DraftText) {
      _setDraft(message.text);
    } else if (message is _SpeechState) {
      // Sent every chunk — notify only on change to keep the UI rebuild
      // rate sane while recording.
      if (isSpeech == message.isSpeech) return;
      isSpeech = message.isSpeech;
    } else if (message is _SegmentDetected) {
      // Placeholder so the UI shows pending text while the model decodes.
      // Carries the current draft as a grey-italic preview — pass 2 then
      // replaces it in place, so the live text never vanishes at a cut.
      if (message.index <= _resetBarrier) return;
      if (message.index > _maxIndex) _maxIndex = message.index;
      finals.add(FinalSegment(message.index, raw: _draftRaw)
        ..decoding = true
        ..start = _segmentStart(message.samples));
      _setDraft('');
    } else if (message is _SegmentFound) {
      // A segment still decoding from before the last reset — drop it.
      if (message.index <= _resetBarrier) return;
      if (message.text.isEmpty) {
        // No usable speech in the segment — drop its placeholder.
        finals.removeWhere((s) => s.index == message.index);
      } else {
        FinalSegment? s;
        for (final x in finals) {
          if (x.index == message.index) {
            s = x;
            break;
          }
        }
        if (s == null) {
          s = FinalSegment(message.index, raw: message.text);
          finals.add(s);
        } else {
          s.raw = message.text;
        }
        s.text = message.text;
        s.decoding = false;
        s.converted = script != 'traditional';
        if (script == 'traditional') {
          unawaited(_convertSegment(s));
        }
      }
    } else if (message is _ResetDone) {
      _resetBarrier = _maxIndex;
      finals.clear();
      _setDraft('');
    } else {
      return;
    }
    notifyListeners();
  }

  void _setDraft(String raw) {
    _draftRaw = raw;
    draft = raw;
    if (script == 'traditional' && raw.isNotEmpty) {
      unawaited(() async {
        try {
          final converted = await ChineseConverter.convert(raw, S2T());
          if (_draftRaw == raw && script == 'traditional') {
            draft = converted;
            notifyListeners();
          }
        } catch (_) {
          // Conversion unavailable — keep the raw text.
        }
      }());
    }
  }

  Future<void> _convertSegment(FinalSegment s) async {
    if (s.edited) return;
    try {
      final converted = await ChineseConverter.convert(s.raw, S2T());
      if (finals.contains(s) && script == 'traditional') {
        s.text = converted;
        s.converted = true;
        notifyListeners();
      }
    } catch (_) {
      // Conversion unavailable — keep the raw text.
    }
  }

  void acceptWaveform(Float32List samples) {
    samplesFed += samples.length;
    if (state != EngineState.ready) return;
    _vadSendPort?.send(_AudioChunk(samples));
  }

  /// Start time (seconds, relative to the conversation's audio) of the
  /// segment that just finished: total samples fed minus the segment's own.
  double _segmentStart(int segSamples) {
    final start = (samplesFed - segSamples) / 16000;
    return start < 0 ? 0 : start;
  }

  /// Set the audio-clock base for a (possibly resumed) conversation:
  /// [seconds] of audio already saved for it.
  void setAudioBase(double seconds) {
    samplesFed = (seconds * 16000).round();
  }

  /// Clear transcript state for a fresh conversation; isolates stay alive.
  /// Session language/script are left alone — the setup page owns them.
  void reset() {
    _manualSeq = 0;
    _vadSendPort?.send(_Reset());
    _vadSendPort?.send(_SetDraftEnabled(_draftSupported));
  }

  /// Re-create the final recognizer — call after the punctuation model (or a
  /// dedicated model) is downloaded/deleted so the change takes effect at
  /// once.
  void refreshFinal() {
    _asrSendPort?.send(_RebuildFinal(
        language: language, modelId: modelChoice[language] ?? 'bundled'));
  }

  /// Emit any open speech segment (call when recording stops).
  void flush() {
    _vadSendPort?.send(_Flush());
  }

  // ── Document editor ──

  /// Rebuild the transcript from hand-edited lines (document editor commit).
  /// Lines become manual, edit-locked segments (negative indices; script
  /// switches never reconvert them).
  void replaceTranscript(List<String> lines) {
    finals.clear();
    for (final line in lines) {
      final s = FinalSegment(--_manualSeq, raw: line);
      s.converted = true; // typed text is final — no OpenCC pass
      s.edited = true;
      finals.add(s);
    }
    notifyListeners();
  }

  // ── Settings ──

  // Session-effective (setup page / quick picker; not persisted).
  Future<void> setSessionLanguage(String value) async {
    if (value == language) return;
    language = value;
    notifyListeners();
    _asrSendPort?.send(_RebuildFinal(
        language: language, modelId: modelChoice[language] ?? 'bundled'));
    _vadSendPort?.send(_SetDraftEnabled(_draftSupported, language: language));
    // The new language's draft upgrade may not be on disk yet — fetch it in
    // the background and hot-swap when done.
    unawaited(_ensureDraftDownloaded());
  }

  Future<void> setSessionScript(String value) async {
    await _applyScript(value);
  }

  // Defaults (setup page preselect; persisted; current conversation unaffected).
  Future<void> setDefaultLanguage(String value) async {
    if (value == defaultLanguage) return;
    defaultLanguage = value;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefDefaultLanguage, value);
  }

  /// Choose the model for [language] ('bundled' or a model id). Missing
  /// downloads fall back to the bundled model until they finish.
  Future<void> setModelChoice(String language, String id) async {
    if (modelChoice[language] == id) return;
    modelChoice[language] = id;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('$_prefModelChoice$language', id);
    if (language == this.language) {
      _asrSendPort?.send(_RebuildFinal(language: language, modelId: id));
    }
  }

  /// Switch the session's output script; existing text is converted in place
  /// (manually edited segments keep their text).
  Future<void> _applyScript(String value) async {
    if (value == script) return;
    script = value;
    notifyListeners();

    if (value == 'traditional') {
      await Future
          .wait([for (final s in finals) if (!s.edited) _convertSegment(s)]);
      if (_draftRaw.isNotEmpty) {
        try {
          draft = await ChineseConverter.convert(_draftRaw, S2T());
        } catch (_) {}
      }
    } else {
      // Back to the model output — no lossy round-trip.
      for (final s in finals) {
        s.converted = true;
        if (!s.edited) s.text = s.raw;
      }
      draft = _draftRaw;
    }
    notifyListeners();
  }

  // ── Downloads ──

  /// Download a model (language model or punctuation), reporting progress in
  /// [downloads]. Callers own error display.
  Future<void> downloadDedicated(DedicatedModel m) async {
    final dir = modelsDir;
    if (dir == null) throw Exception('模型目錄尚未就緒');
    downloads[m.id] = DownloadProgress(
      modelId: m.id,
      fraction: 0,
      downloadedBytes: 0,
      totalBytes: m.totalBytes,
      currentFile: '',
    );
    notifyListeners();
    try {
      await downloadModel(m, dir, onProgress: (p) {
        downloads[m.id] = p;
        notifyListeners();
      });
      downloads.remove(m.id);
      refreshFinal(); // the new model (or punct) takes effect at once
    } catch (e) {
      downloads.remove(m.id);
      rethrow;
    } finally {
      notifyListeners();
    }
  }

  /// Uninstall a downloaded model. The shared punctuation model is kept on
  /// disk — other models may still need it.
  Future<void> deleteDedicated(DedicatedModel m) async {
    final dir = modelsDir;
    if (dir == null) return;
    await deleteModel(m, dir);
    refreshFinal();
    notifyListeners();
  }

  @override
  void dispose() {
    _vadIsolate?.kill(priority: Isolate.immediate);
    _asrIsolate?.kill(priority: Isolate.immediate);
    _vadReceivePort?.close();
    _asrReceivePort?.close();
    super.dispose();
  }
}

// ── Messages ──

class _AudioChunk {
  final Float32List samples;
  const _AudioChunk(this.samples);
}

class _Reset {}

class _Flush {}

class _ResetDone {}

class _SetDraftEnabled {
  final bool enabled;

  /// Session language at send time — a change makes the VAD isolate rebuild
  /// its draft recognizer (per-language draft model when downloaded).
  final String? language;
  const _SetDraftEnabled(this.enabled, {this.language});
}

class _RebuildFinal {
  final String language;
  final String modelId; // 'bundled' or a DedicatedModel id
  const _RebuildFinal({required this.language, required this.modelId});
}

class _AsrSegmentRequest {
  final int index;
  final Float32List samples;
  final int sampleRate;
  const _AsrSegmentRequest(
      {required this.index, required this.samples, required this.sampleRate});
}

class _SegmentDetected {
  final int index;

  /// Segment audio length in samples — pairs with the engine's sample feed
  /// counter to place the segment on the conversation's audio timeline.
  final int samples;
  const _SegmentDetected(this.index, {required this.samples});
}

class _SegmentFound {
  final int index;
  final String text;
  const _SegmentFound(this.index, this.text);
}

class _SpeechState {
  final bool isSpeech;
  const _SpeechState(this.isSpeech);
}

class _DraftText {
  final String text;
  const _DraftText(this.text);
}

class _VadInitRequest {
  final SendPort asrSegmentPort;
  final SendPort uiSendPort;
  final String modelsDir;
  final bool draftEnabled;
  final String draftLanguage;
  const _VadInitRequest({
    required this.asrSegmentPort,
    required this.uiSendPort,
    required this.modelsDir,
    required this.draftEnabled,
    required this.draftLanguage,
  });
}

class _AsrInitRequest {
  final SendPort readyPort;
  final SendPort resultPort;
  final String modelsDir;
  final String language;
  final Map<String, String> choices;
  const _AsrInitRequest({
    required this.readyPort,
    required this.resultPort,
    required this.modelsDir,
    required this.language,
    required this.choices,
  });
}

// ── Long-segment splitting ──

/// Root mean square of [samples] — quiet-window test for the force cut.
double rms(Float32List samples) {
  var sum = 0.0;
  for (final v in samples) {
    sum += v * v;
  }
  return sqrt(sum / samples.length);
}

/// Maximum audio seconds sent to pass 2 in one decode. Longer VAD segments
/// are split so phone decode latency stays bounded — sherpa's VAD lets
/// segments grow unbounded (maxSpeechDuration only raises the threshold, it
/// does not hard-cut; measured up to 194s on continuous speech).
const int kMaxSegmentSeconds = 30;

/// Force-cut: after [kMaxSegmentSeconds] of open speech, cut at the first
/// quiet window (RMS below [kForceCutRms]) so the boundary lands on a
/// natural pause instead of mid-word; [kMaxSegmentForceCutSeconds] is the
/// no-pause fallback deadline.
const double kForceCutRms = 0.01;
const int kMaxSegmentForceCutSeconds = 35;

/// Split [samples] longer than [maxSeconds] into pieces. Each cut lands at
/// the end of the quietest [windowMs] window within [searchSeconds] before
/// the deadline — silero's official strategy of cutting at the most recent
/// breath pause. A tail shorter than 1s folds into the previous piece.
/// Returns cut positions in samples; empty when no split is needed.
List<int> splitLongSegment(
  Float32List samples, {
  int sampleRate = 16000,
  int maxSeconds = kMaxSegmentSeconds,
  int searchSeconds = 2,
  int windowMs = 150,
}) {
  final maxLen = maxSeconds * sampleRate;
  if (samples.length <= maxLen) return const [];

  final searchLen = searchSeconds * sampleRate;
  final winLen = windowMs * sampleRate ~/ 1000;
  final cuts = <int>[];
  var start = 0;
  while (samples.length - start > maxLen) {
    final deadline = start + maxLen;
    final searchStart =
        deadline - searchLen < start ? start : deadline - searchLen;
    var bestCut = deadline; // fallback: hard cut
    var bestRms = double.infinity;
    for (var pos = searchStart; pos + winLen <= deadline; pos += winLen) {
      var sum = 0.0;
      for (var i = pos; i < pos + winLen; i++) {
        final v = samples[i];
        sum += v * v;
      }
      final rms = sum / winLen;
      if (rms < bestRms) {
        bestRms = rms;
        bestCut = pos + winLen;
      }
    }
    cuts.add(bestCut);
    start = bestCut;
  }
  // A tail under 1s decodes to nothing useful — fold it into the last piece.
  if (cuts.isNotEmpty && samples.length - cuts.last < sampleRate) {
    cuts.removeLast();
  }
  return cuts;
}

// ── VAD isolate: Silero VAD + draft (streaming zipformer) ──

Future<void> _vadIsolateEntry(_VadInitRequest req) async {
  await sherpa_onnx.initBindingsAsync();

  final vad = sherpa_onnx.VoiceActivityDetector(
    config: vadConfig(req.modelsDir),
    bufferSizeInSeconds: 300,
  );
  // Non-final: rebuilt when the draft upgrade installs or the session
  // language changes (per-language draft model). Null while no draft model
  // is on disk — pass 1 simply emits nothing until the download lands.
  var draftRecognizer = req.draftEnabled
      ? sherpa_onnx.OnlineRecognizer(
          draftConfig(req.modelsDir, language: req.draftLanguage)!)
      : null;
  var draftLanguage = req.draftLanguage;
  var draftStream = draftRecognizer?.createStream();
  var draftEnabled = req.draftEnabled;

  final receivePort = ReceivePort();
  req.uiSendPort.send(receivePort.sendPort);

  var segmentIndex = 0;
  var lastDraftSent = '';
  // Samples fed while speech is open — drives the ~30s force cut below.
  var openSamples = 0;

  void drainSegments() {
    while (!vad.isEmpty()) {
      final segSamples = vad.front().samples;
      // Hard-cap pass-2 decode latency: split overly long VAD segments into
      // pieces that each decode in seconds on a phone.
      final cuts = splitLongSegment(segSamples);
      final bounds =
          cuts.isEmpty ? [segSamples.length] : [...cuts, segSamples.length];
      var from = 0;
      for (final to in bounds) {
        final idx = segmentIndex++;
        req.uiSendPort.send(_SegmentDetected(idx, samples: to - from));
        req.asrSegmentPort.send(_AsrSegmentRequest(
          index: idx,
          samples: Float32List.sublistView(segSamples, from, to),
          sampleRate: 16000,
        ));
        from = to;
      }
      vad.pop();
      // Draft belongs to the finished segment — start fresh.
      draftRecognizer?.reset(draftStream!);
      lastDraftSent = '';
      req.uiSendPort.send(_DraftText(''));
    }
  }

  /// End the open speech segment now and hand it to pass 2 — bounds the
  /// live draft length and the pass-2 wait on continuous speech.
  void forceCut() {
    vad.flush();
    openSamples = 0;
    drainSegments();
  }

  receivePort.listen((message) {
    try {
      if (message is _Reset) {
        vad.reset();
        openSamples = 0;
        draftStream?.free();
        draftStream = draftRecognizer?.createStream();
        // segmentIndex is never reset — indices stay monotonic so the UI can
        // drop stale results from before the reset.
        req.uiSendPort.send(_ResetDone());
        return;
      }
      if (message is _Flush) {
        vad.flush();
        openSamples = 0;
        drainSegments();
        return;
      }
      if (message is _SetDraftEnabled) {
        draftEnabled = message.enabled;
        final lang = message.language;
        if (lang != null && lang != draftLanguage) {
          // Session language changed — drop the old draft (its model does
          // not match the new language).
          draftLanguage = lang;
          draftStream?.free();
          draftRecognizer?.free();
          draftRecognizer = null;
          draftStream = null;
          lastDraftSent = '';
          req.uiSendPort.send(_DraftText(''));
        }
        final cfg = draftConfig(req.modelsDir, language: draftLanguage);
        if (draftRecognizer == null && cfg != null) {
          // Build when the upgrade for [draftLanguage] is on disk — covers
          // the first install and the post-download hot-swap.
          draftRecognizer = sherpa_onnx.OnlineRecognizer(cfg);
          draftStream = draftRecognizer!.createStream();
          lastDraftSent = '';
          req.uiSendPort.send(_DraftText(''));
        }
        if (!draftEnabled || draftRecognizer == null) {
          draftRecognizer?.reset(draftStream!);
          lastDraftSent = '';
          req.uiSendPort.send(_DraftText(''));
        }
        return;
      }
      if (message is! _AudioChunk) return;

      final samples = message.samples;

      vad.acceptWaveform(samples);

      // Force-cut long open speech: after 30s wait for a quiet window (a
      // natural pause — no mid-word split), hard-cut at 35s if none appears.
      if (vad.isDetected()) {
        openSamples += samples.length;
        final seconds = openSamples / 16000;
        if (seconds >= kMaxSegmentForceCutSeconds ||
            (seconds >= kMaxSegmentSeconds && rms(samples) < kForceCutRms)) {
          forceCut();
        }
      } else {
        openSamples = 0;
      }

      // Pass 1: update the live draft (only while a draft model is loaded).
      final r = draftRecognizer;
      final s = draftStream;
      if (draftEnabled && r != null && s != null) {
        s.acceptWaveform(samples: samples, sampleRate: 16000);
        while (r.isReady(s)) {
          r.decode(s);
        }
        final draftText = r.getResult(s).text;
        if (draftText != lastDraftSent) {
          lastDraftSent = draftText;
          req.uiSendPort.send(_DraftText(draftText));
        }
      }

      // VAD: emit completed speech segments to pass 2.
      req.uiSendPort.send(_SpeechState(vad.isDetected()));
      drainSegments();
    } catch (e, st) {
      debugPrint('VAD isolate error: $e\n$st');
    }
  });
}

// ── ASR isolate: final pass ──

Future<void> _asrIsolateEntry(_AsrInitRequest req) async {
  await sherpa_onnx.initBindingsAsync();

  // 'bundled' is a legacy stored value meaning "recommended model".
  final choice = resolveFinalConfig(
      req.modelsDir, req.language, req.choices[req.language] ?? 'bundled');
  if (choice == null) {
    throw StateError(
        'no final ASR model downloaded for ${req.language} — onboarding '
        'download must complete before entering the app');
  }
  // Fun-ASR-Nano runs on the llama.cpp FFI path; [choice.config] is a
  // placeholder then and must not be instantiated. Nano is self-punctuating.
  var funasr = choice.funasr ? FunasrAsr.tryOpen(req.modelsDir) : null;
  var recognizer = funasr != null
      ? null
      : sherpa_onnx.OfflineRecognizer(choice.config!);
  var punct = funasr != null || choice.selfPunctuating
      ? null
      : createPunctuation(req.modelsDir);
  final receivePort = ReceivePort();
  req.readyPort.send(receivePort.sendPort);

  receivePort.listen((message) {
    if (message is _RebuildFinal) {
      // Settings change: rebuild with the new model/language. Isolate
      // messages are processed sequentially, so no decode is in flight.
      try {
        final choice = resolveFinalConfig(
            req.modelsDir, message.language, message.modelId);
        if (choice == null) {
          // Nothing usable on disk for the new language — keep the current
          // recognizer until a download lands.
          debugPrint(
              'no ASR model for ${message.language}, keeping the current one');
          return;
        }
        final newFunasr = choice.funasr
            ? FunasrAsr.tryOpen(req.modelsDir)
            : null;
        final newRecognizer = newFunasr != null
            ? null
            : sherpa_onnx.OfflineRecognizer(choice.config!);
        final newPunct = newFunasr != null || choice.selfPunctuating
            ? null
            : createPunctuation(req.modelsDir);
        recognizer?.free();
        punct?.free();
        funasr?.close();
        recognizer = newRecognizer;
        punct = newPunct;
        funasr = newFunasr;
        debugPrint('ASR model switched: language=${message.language}');
      } catch (e, st) {
        debugPrint('Failed to switch ASR model: $e\n$st');
      }
      return;
    }
    if (message is! _AsrSegmentRequest) return;
    final f = funasr;
    if (f != null) {
      try {
        final sw = Stopwatch()..start();
        final text = f.transcribe(message.samples);
        final wall = sw.elapsedMilliseconds;
        debugPrint('funasr: $wall ms / ${message.samples.length ~/ 16000} s'
            ' RTF=${(wall / 1000 / (message.samples.length / 16000)).toStringAsFixed(3)}');
        req.resultPort.send(_SegmentFound(message.index, text));
      } catch (e, st) {
        debugPrint('funasr error: $e\n$st');
        req.resultPort.send(_SegmentFound(message.index, ''));
      }
      return;
    }
    final r = recognizer;
    if (r == null) return;
    try {
      final stream = r.createStream();
      stream.acceptWaveform(
          samples: message.samples, sampleRate: message.sampleRate);
      r.decode(stream);
      var text = r.getResult(stream).text;
      stream.free();
      final p = punct; // local: punct is reassigned by _RebuildFinal below
      if (p != null && text.isNotEmpty) {
        try {
          text = p.addPunct(text);
        } catch (_) {}
      }
      req.resultPort.send(_SegmentFound(message.index, text));
    } catch (e, st) {
      debugPrint('ASR isolate error: $e\n$st');
    }
  });
}
