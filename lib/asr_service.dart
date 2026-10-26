import 'dart:async';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:flutter_open_chinese_convert/flutter_open_chinese_convert.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sherpa_onnx/sherpa_onnx.dart' as sherpa_onnx;

import 'asr_models.dart';

/// Two-pass ASR engine.
///
/// Pass 1 (draft): streaming zipformer runs on the VAD isolate — emits live,
/// unpunctuated text while the user speaks. Skipped for languages the
/// zipformer doesn't cover (ja/ko/yue).
/// Pass 2 (final): on each VAD segment end, the segment's audio goes to the
/// ASR isolate, the selected model (SenseVoice or a downloaded dedicated
/// model) re-transcribes it (accurate + punctuation) and the UI replaces
/// that segment's draft.
///
/// User settings (language, output script, dedicated model) live here and
/// persist via shared_preferences. Traditional Chinese output is produced in
/// the UI isolate with OpenCC (s2t) — the platform channel cannot run in the
/// background isolates.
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
  FinalSegment(this.index, {this.raw = ''}) : text = raw;
}

class AsrService extends ChangeNotifier {
  EngineState state = EngineState.uninitialized;
  String? error;
  final List<FinalSegment> finals = [];
  String draft = '';
  bool isSpeech = false;

  // ── User settings ──
  // Two layers: the persisted defaults (settings sheet) and the effective
  // per-conversation values (quick picker on the main screen). A new
  // conversation (reset) reverts the effective values to the defaults.
  /// Defaults, persisted.
  String defaultLanguage = 'zh';
  String defaultScript = 'simplified';
  /// Effective values for the current conversation.
  String language = 'zh';
  String script = 'simplified';
  /// Device tier: 'high' (best accuracy, bigger downloads) | 'low' (small
  /// models). Decides which dedicated model is recommended per language.
  String tier = 'high';
  String? modelsDir;

  static const _prefDefaultLanguage = 'asr.default.language';
  static const _prefDefaultScript = 'asr.default.script';
  static const _prefTier = 'asr.tier';

  bool get _draftSupported => language == 'zh' || language == 'en';

  // Segment indices are monotonic across sessions; on reset we drop results
  // still in flight from before the reset.
  int _maxIndex = -1;
  int _resetBarrier = -1;
  String _draftRaw = '';

  Isolate? _vadIsolate;
  Isolate? _asrIsolate;
  SendPort? _vadSendPort;
  SendPort? _asrSendPort;
  ReceivePort? _vadReceivePort;
  ReceivePort? _asrReceivePort;

  Future<void> init() async {
    if (state != EngineState.uninitialized) return;
    state = EngineState.initializing;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      defaultLanguage = prefs.getString(_prefDefaultLanguage) ?? defaultLanguage;
      defaultScript = prefs.getString(_prefDefaultScript) ?? defaultScript;
      tier = prefs.getString(_prefTier) ?? tier;
      language = defaultLanguage;
      script = defaultScript;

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
          tier: tier,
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
        ),
      );
      await vadReady.future.timeout(const Duration(seconds: 120));

      state = EngineState.ready;
    } catch (e) {
      state = EngineState.error;
      error = '$e';
    }
    notifyListeners();
  }

  void _onWorkerMessage(dynamic message) {
    if (message is _DraftText) {
      _setDraft(message.text);
    } else if (message is _SpeechState) {
      isSpeech = message.isSpeech;
    } else if (message is _SegmentDetected) {
      // Placeholder so the UI shows pending text while the model decodes.
      if (message.index <= _resetBarrier) return;
      if (message.index > _maxIndex) _maxIndex = message.index;
      finals.add(FinalSegment(message.index));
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
    if (state != EngineState.ready) return;
    _vadSendPort?.send(_AudioChunk(samples));
  }

  /// Clear transcript state for a fresh session; isolates stay alive. A new
  /// conversation reverts the effective language/script to the defaults.
  void reset() {
    if (language != defaultLanguage) {
      language = defaultLanguage;
      notifyListeners();
      _asrSendPort?.send(_RebuildFinal(language: language, tier: tier));
    }
    if (script != defaultScript) {
      script = defaultScript;
      notifyListeners();
    }
    _vadSendPort?.send(_Reset());
    _vadSendPort?.send(_SetDraftEnabled(_draftSupported));
  }

  /// Re-create the final recognizer — call after the punctuation model (or a
  /// dedicated model) is downloaded/deleted so the change takes effect at
  /// once.
  void refreshFinal() {
    _asrSendPort?.send(_RebuildFinal(language: language, tier: tier));
  }

  /// Emit any open speech segment (call when recording stops).
  void flush() {
    _vadSendPort?.send(_Flush());
  }

  // ── Settings ──

  // Session-effective (main-screen quick picker; not persisted).
  Future<void> setSessionLanguage(String value) async {
    if (value == language) return;
    language = value;
    notifyListeners();
    _asrSendPort?.send(_RebuildFinal(language: language, tier: tier));
    _vadSendPort?.send(_SetDraftEnabled(_draftSupported));
  }

  Future<void> setSessionScript(String value) async {
    await _applyScript(value);
  }

  // Defaults (settings sheet; persisted; current conversation unaffected).
  Future<void> setDefaultLanguage(String value) async {
    if (value == defaultLanguage) return;
    defaultLanguage = value;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefDefaultLanguage, value);
  }

  Future<void> setDefaultScript(String value) async {
    if (value == defaultScript) return;
    defaultScript = value;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefDefaultScript, value);
  }

  /// Switch the device tier ('high' | 'low'); changes the recommended model.
  Future<void> setTier(String value) async {
    if (value == tier) return;
    tier = value;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefTier, value);
    _asrSendPort?.send(_RebuildFinal(language: language, tier: tier));
  }

  /// Switch the session's output script; existing text is converted in place.
  Future<void> _applyScript(String value) async {
    if (value == script) return;
    script = value;
    notifyListeners();

    if (value == 'traditional') {
      await Future.wait(finals.map(_convertSegment));
      if (_draftRaw.isNotEmpty) {
        try {
          draft = await ChineseConverter.convert(_draftRaw, S2T());
        } catch (_) {}
      }
    } else {
      // Back to the model output — no lossy round-trip.
      for (final s in finals) {
        s.text = s.raw;
        s.converted = script != 'traditional';
      }
      draft = _draftRaw;
    }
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
  const _SetDraftEnabled(this.enabled);
}

class _RebuildFinal {
  final String language;
  final String tier;
  const _RebuildFinal({required this.language, required this.tier});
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
  const _SegmentDetected(this.index);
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
  const _VadInitRequest({
    required this.asrSegmentPort,
    required this.uiSendPort,
    required this.modelsDir,
    required this.draftEnabled,
  });
}

class _AsrInitRequest {
  final SendPort readyPort;
  final SendPort resultPort;
  final String modelsDir;
  final String language;
  final String tier;
  const _AsrInitRequest({
    required this.readyPort,
    required this.resultPort,
    required this.modelsDir,
    required this.language,
    required this.tier,
  });
}

// ── Long-segment splitting ──

/// Maximum audio seconds sent to pass 2 in one decode. Longer VAD segments
/// are split so phone decode latency stays bounded — sherpa's VAD lets
/// segments grow unbounded (maxSpeechDuration only raises the threshold, it
/// does not hard-cut; measured up to 194s on continuous speech).
const int kMaxSegmentSeconds = 30;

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
  final draftRecognizer = sherpa_onnx.OnlineRecognizer(draftConfig(req.modelsDir));
  var draftStream = draftRecognizer.createStream();
  var draftEnabled = req.draftEnabled;

  final receivePort = ReceivePort();
  req.uiSendPort.send(receivePort.sendPort);

  var segmentIndex = 0;
  var lastDraftSent = '';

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
        req.uiSendPort.send(_SegmentDetected(idx));
        req.asrSegmentPort.send(_AsrSegmentRequest(
          index: idx,
          samples: Float32List.sublistView(segSamples, from, to),
          sampleRate: 16000,
        ));
        from = to;
      }
      vad.pop();
      // Draft belongs to the finished segment — start fresh.
      draftRecognizer.reset(draftStream);
      lastDraftSent = '';
      req.uiSendPort.send(_DraftText(''));
    }
  }

  receivePort.listen((message) {
    try {
      if (message is _Reset) {
        vad.reset();
        draftStream.free();
        draftStream = draftRecognizer.createStream();
        // segmentIndex is never reset — indices stay monotonic so the UI can
        // drop stale results from before the reset.
        req.uiSendPort.send(_ResetDone());
        return;
      }
      if (message is _Flush) {
        vad.flush();
        drainSegments();
        return;
      }
      if (message is _SetDraftEnabled) {
        draftEnabled = message.enabled;
        if (!draftEnabled) {
          draftRecognizer.reset(draftStream);
          lastDraftSent = '';
          req.uiSendPort.send(_DraftText(''));
        }
        return;
      }
      if (message is! _AudioChunk) return;

      final samples = message.samples;

      vad.acceptWaveform(samples);

      // Pass 1: update the live draft (zh-en zipformer only).
      if (draftEnabled) {
        draftStream.acceptWaveform(samples: samples, sampleRate: 16000);
        while (draftRecognizer.isReady(draftStream)) {
          draftRecognizer.decode(draftStream);
        }
        final draftText = draftRecognizer.getResult(draftStream).text;
        if (draftText != lastDraftSent) {
          lastDraftSent = draftText;
          req.uiSendPort.send(_DraftText(draftText));
        }
        if (draftRecognizer.isEndpoint(draftStream)) {
          draftRecognizer.reset(draftStream);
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

  final choice = resolveFinalConfig(req.modelsDir, req.language, req.tier);
  var recognizer = sherpa_onnx.OfflineRecognizer(choice.config);
  var punct = choice.selfPunctuating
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
            req.modelsDir, message.language, message.tier);
        final newRecognizer = sherpa_onnx.OfflineRecognizer(choice.config);
        final newPunct = choice.selfPunctuating
            ? null
            : createPunctuation(req.modelsDir);
        recognizer.free();
        punct?.free();
        recognizer = newRecognizer;
        punct = newPunct;
        debugPrint('ASR model switched: language=${message.language}');
      } catch (e, st) {
        debugPrint('Failed to switch ASR model: $e\n$st');
      }
      return;
    }
    if (message is! _AsrSegmentRequest) return;
    try {
      final stream = recognizer.createStream();
      stream.acceptWaveform(
          samples: message.samples, sampleRate: message.sampleRate);
      recognizer.decode(stream);
      var text = recognizer.getResult(stream).text;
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
