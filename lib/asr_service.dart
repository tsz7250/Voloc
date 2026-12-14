import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' show sqrt;

import 'package:flutter/foundation.dart';
import 'package:flutter_open_chinese_convert/flutter_open_chinese_convert.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sherpa_onnx/sherpa_onnx.dart' as sherpa_onnx;

import 'app_settings.dart';
import 'asr_models.dart';
import 'funasr_ffi.dart';
import 'model_downloader.dart';
import 'remote_asr.dart';
import 'subtitle_scheduler.dart';
import 'translation_service.dart';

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
  // On-device subtitle translation of [text] — raw ML Kit output
  // (simplified Chinese when the subtitle target is Chinese; the display
  // script converts at render time). '' = none.
  String translation = '';

  /// [translation] in display form (OpenCC-converted when the subtitle
  /// script setting says so) — widgets render this, never the raw form.
  String translationDisplay = '';

  // True while the translation pass is still running.
  bool translating = false;
  FinalSegment(this.index, {this.raw = ''}) : text = raw;
}

class AsrService extends ChangeNotifier {
  AsrService({
    this.sessionWorker = false,
    TranslationService? translations,
    @visibleForTesting Future<String> Function(String)? toTraditional,
  })  : translations = translations ?? kTranslation,
        _toTraditional = toTraditional ?? _defaultToTraditional {
    // Unified Chinese script flips must reconvert both live transcript and
    // translation display forms — modes are read straight off kSettings.
    _lastChineseScript = kSettings.chineseScript;
    _subtitles = SubtitleScheduler(
      translations: this.translations,
      finals: finals,
      language: () => language,
      draftRaw: () => _draftRaw,
      isDisposed: () => _disposed,
      onChanged: notifyListeners,
    );
    kSettings.addListener(_onSettingsChanged);
    this.translations.onRemoteFallback = _onRemoteFallback;
  }

  final bool sessionWorker;

  /// On-device subtitle translation. Injectable so tests can fake it.
  final TranslationService translations;
  final Future<String> Function(String) _toTraditional;
  static Future<String> _defaultToTraditional(String text) =>
      ChineseConverter.convert(text, S2T());
  late final SubtitleScheduler _subtitles;
  String _lastChineseScript = 'traditional';
  RemoteConfig _lastRemoteCfg = const RemoteConfig();

  void _onSettingsChanged() {
    final cfg = kSettings.remoteConfig;
    if (cfg != _lastRemoteCfg) {
      _lastRemoteCfg = cfg;
      // 單一更新路徑 — cfg 專用訊息發給兩個 isolate 與翻譯 client。
      translations.configureRemote(cfg);
      _asrSendPort?.send(_RemoteCfgUpdate(cfg));
      _vadSendPort?.send(_RemoteCfgUpdate(cfg));
    }
    if (kSettings.chineseScript == _lastChineseScript) return;
    _lastChineseScript = kSettings.chineseScript;
    unawaited(_applyScript(kSettings.chineseScript));
    unawaited(_subtitles.reconvertDisplays());
  }
  bool _disposed = false;
  bool Function(String modelId)? modelInUse;
  void modelUsageChanged() => notifyListeners();
  final Map<int, Completer<void>> _barriers = {};
  int _barrierSequence = 0;
  int _converting = 0;
  Completer<void>? _conversionIdle;
  EngineState state = EngineState.uninitialized;
  String? error;
  final List<FinalSegment> finals = [];
  String draft = '';
  bool isSpeech = false;

  /// 遠端引擎退回本地時的一次性提示 kind。
  /// UI 顯示一次後清空；同一 kind 每次 session 只提示一次。
  RemoteFallbackKind? remoteFallback;
  final Set<RemoteFallbackKind> _fallbackShown = {};

  /// 遠端精修連線狀態（null = 尚未回報）— ASR isolate 的 client 回報。
  bool? remoteConnected;

  /// Live subtitle translation of [draft] in display form ('' = none) —
  /// trails the raw draft by the debounce in [SubtitleScheduler].
  String get draftTranslation => _subtitles.draftTranslation;
  bool get draftTranslating => _subtitles.draftTranslating;

  // ── User settings ──
  /// Persisted default, preselected by the new-conversation setup page.
  String defaultLanguage = 'zh';

  /// Per-language model choice: language -> model id; 'bundled' means
  /// "recommended" (a legacy stored value — new flows always store real ids).
  final Map<String, String> modelChoice = {
    'zh': bundledId,
    'yue': bundledId,
    'en': bundledId,
  };

  /// Effective language for the current conversation.
  String language = 'zh';

  /// Unified Chinese output script, owned by [kSettings].
  String get script => kSettings.chineseScript;
  String? modelsDir;

  /// Central download watch — the data layer lives in model_downloader.dart
  /// ([DownloadTracker]); this service stays the ChangeNotifier the UI
  /// listens to.
  late final DownloadTracker _tracker = DownloadTracker(
    modelsDir: () => modelsDir,
    onChanged: notifyListeners,
    onModelCompleted: refreshFinal,
  );

  /// Model download progress by model id (drives the home progress bar and
  /// the settings page rows).
  Map<String, DownloadProgress> get downloads => _tracker.downloads;

  static const _prefDefaultLanguage = 'asr.default.language';
  static const _prefModelChoice = 'asr.model.';

  /// A draft pass exists for the session language only when its streaming
  /// upgrade is on disk — there is no bundled streaming model to fall back on.
  bool get _draftSupported {
    final dir = modelsDir;
    if (dir == null) return false;
    return draftModelFor(language)?.isDownloaded(dir) ?? false;
  }

  // Segment indices are monotonic across sessions; on reset we drop results
  // still in flight from before the reset. Manual segments count down from
  // -1 so they can never collide with VAD segment indices.
  int _maxIndex = -1;
  int _resetBarrier = -1;
  int _manualSeq = 0;
  String _draftRaw = '';
  String _draftConvertedRaw = '';

  /// Samples fed to [acceptWaveform] for the current conversation (including
  /// the resume base) — the audio-clock source for segment start times.
  int samplesFed = 0;

  Isolate? _vadIsolate;
  Isolate? _asrIsolate;
  SendPort? _vadSendPort;
  SendPort? _asrSendPort;
  ReceivePort? _vadReceivePort;
  ReceivePort? _asrReceivePort;

  /// Called by the global settings instance when a language's draft model
  /// finishes downloading, so active session workers hot-swap immediately.
  void Function(String language)? onDraftReady;

  /// Called by a sessionWorker when it needs a language's draft model
  /// downloaded through the shared settings instance.
  Future<void> Function(String language)? onDraftNeeded;

  final Map<String, Future<void>> _draftDownloads = {};
  Future<void>? _initializing;
  bool _cancelInit = false;

  /// Copy bundled assets to disk without starting the isolates — enough for
  /// download/delete state checks. Tolerates failures (test env, early boot).
  Future<void> ensureModelsDir() async {
    if (modelsDir != null) return;
    try {
      modelsDir = await prepareModels();
      if (!sessionWorker && !_disposed) {
        unawaited(_tracker.ensureStarted());
        unawaited(_ensurePunctDownloaded());
        _ensureDraftInBackground();
      }
    } catch (_) {}
  }

  Future<void> loadPreferences() async {
    final prefs = await SharedPreferences.getInstance();
    defaultLanguage = prefs.getString(_prefDefaultLanguage) ?? defaultLanguage;
    for (final lang in modelChoice.keys.toList()) {
      final value = prefs.getString('$_prefModelChoice$lang');
      if (value == 'remote') {
        // Legacy per-language PC choice — reset to bundled local fallback.
        modelChoice[lang] = bundledId;
        await prefs.setString('$_prefModelChoice$lang', bundledId);
      } else if (value != null) {
        modelChoice[lang] = value;
      }
    }
  }

  Future<void> init() {
    if (_initializing != null) return _initializing!;
    if (state != EngineState.uninitialized) return Future.value();
    return _initializing = _init().whenComplete(() => _initializing = null);
  }

  Future<void> _init() async {
    _cancelInit = false;
    state = EngineState.initializing;
    if (!_disposed) notifyListeners();
    try {
      if (!sessionWorker) await loadPreferences();

      final modelsDir = this.modelsDir ?? await prepareModels();
      if (_disposed || _cancelInit) {
        _killWorkers();
        return;
      }
      this.modelsDir = modelsDir;
      // The yue draft no longer ships its own model (pass 1 re-decodes the
      // final WSYue files) — drop the retired trilingual download from old
      // installs; drafts have no settings UI, so code must clean it up.
      try {
        Directory('$modelsDir/draft-yue-para').deleteSync(recursive: true);
      } catch (_) {
        // Absent on new installs — nothing to clean.
      }
      if (!sessionWorker) unawaited(_tracker.ensureStarted());
      _lastRemoteCfg = kSettings.remoteConfig;
      translations.configureRemote(kSettings.remoteConfig);

      _asrReceivePort = ReceivePort();
      _vadReceivePort = ReceivePort();
      final asrReady = Completer<void>();
      final vadReady = Completer<void>();
      _asrReceivePort!.listen(
        (message) => handleStartupMessage(
          message,
          asrReady,
          (port) => _asrSendPort = port,
        ),
      );
      _vadReceivePort!.listen(
        (message) => handleStartupMessage(
          message,
          vadReady,
          (port) => _vadSendPort = port,
        ),
      );
      _asrIsolate = await Isolate.spawn(
        _asrIsolateEntry,
        _AsrInitRequest(
          readyPort: _asrReceivePort!.sendPort,
          resultPort: _asrReceivePort!.sendPort,
          modelsDir: modelsDir,
          language: language,
          choices: Map.of(modelChoice),
          remoteCfg: kSettings.remoteConfig,
        ),
        onError: _asrReceivePort!.sendPort,
      );
      if (_disposed || _cancelInit) {
        _killWorkers();
        return;
      }
      await asrReady.future.timeout(const Duration(seconds: 120));
      if (_disposed || _cancelInit) {
        _killWorkers();
        return;
      }

      _vadIsolate = await Isolate.spawn(
        _vadIsolateEntry,
        _VadInitRequest(
          asrSegmentPort: _asrSendPort!,
          uiSendPort: _vadReceivePort!.sendPort,
          modelsDir: modelsDir,
          draftEnabled: _draftSupported,
          draftLanguage: language,
          remoteCfg: kSettings.remoteConfig,
        ),
        onError: _vadReceivePort!.sendPort,
      );
      if (_disposed || _cancelInit) {
        _killWorkers();
        return;
      }
      await vadReady.future.timeout(const Duration(seconds: 120));

      if (_disposed || _cancelInit) {
        _killWorkers();
        return;
      }
      state = EngineState.ready;
      // Punctuation is an automatic enhancement for every user (bundled
      // included) — fetch it in the background when missing.
      if (!sessionWorker) unawaited(_ensurePunctDownloaded());
      // Same for the per-language draft upgrade — invisible, no settings UI.
      if (!sessionWorker) _ensureDraftInBackground();
      // Subtitle packs: fetch on first recording when the live mode shows
      // subtitles — the on-demand fallback for users who skipped onboarding.
      if (kSettings.subtitleMode != SubtitleMode.source) {
        unawaited(_ensureSubtitlePacks());
      }
    } catch (e) {
      state = EngineState.error;
      error = '$e';
    }
    if (!_disposed) notifyListeners();
  }

  /// Effective pass-2 model id for [language] ('bundled' = recommended).
  String _modelIdFor(String language) => modelChoice[language] ?? bundledId;

  Future<void> _ensurePunctDownloaded() async {
    final dir = modelsDir;
    if (dir == null || punctModel.isDownloaded(dir)) return;
    // Only models without their own punctuation use the shared punct model —
    // self-punctuating users never download it.
    final choice = resolveFinalConfig(dir, language, _modelIdFor(language));
    if (choice == null || choice.selfPunctuating) return;
    try {
      await downloadDedicated(punctModel);
    } catch (_) {
      // Enhancement only — the next launch tries again.
    }
  }

  /// Re-check the current language's draft model on disk and hot-swap the
  /// running VAD isolate if it is now available.
  void refreshDraft() {
    _vadSendPort?.send(_SetDraftEnabled(_draftSupported, language: language));
  }

  void _ensureDraftInBackground([String? lang]) {
    unawaited(ensureDraftDownloaded(lang).catchError((_) {}));
  }

  /// Ensure [lang]'s draft model is on disk; deduplicates concurrent calls
  /// and notifies active session workers via [onDraftReady] on completion.
  /// Throws on download failure so callers that require a draft can block.
  Future<void> ensureDraftDownloaded([String? lang]) {
    final target = lang ?? language;
    final dir = modelsDir;
    if (dir == null) {
      return Future.error(StateError('模型目錄尚未就緒'));
    }
    final m = draftModelFor(target);
    if (m == null || m.isDownloaded(dir)) {
      return Future.value();
    }
    final inFlight = _draftDownloads[m.id];
    if (inFlight != null) return inFlight;
    final future = () async {
      await downloadDedicated(m);
      if (!_disposed) {
        if (target == language) refreshDraft();
        onDraftReady?.call(target);
      }
    }();
    _draftDownloads[m.id] = future;
    future.whenComplete(() => _draftDownloads.remove(m.id));
    return future;
  }

  /// Subtitle language packs — one-time (~60MB); translations fail soft
  /// until they land, so errors are swallowed here.
  Future<void> _ensureSubtitlePacks() async {
    try {
      await translations.ensurePacks();
    } catch (_) {
      // Offline — the next recording (or mode switch) retries.
    }
  }

  /// Route worker messages during isolate startup: only `Isolate.spawn`'s
  /// `onError` (`List`) and explicit `_RecognitionFailed` fail the handshake.
  @visibleForTesting
  void handleStartupMessage(
    dynamic message,
    Completer<void> ready,
    void Function(SendPort) onPort,
  ) {
    if (!ready.isCompleted) {
      if (message is SendPort) {
        onPort(message);
        ready.complete();
      } else if (message is List || message is _RecognitionFailed) {
        ready.completeError(
          StateError(message is _RecognitionFailed ? message.error : '$message'),
        );
      } else {
        _onWorkerMessage(message);
      }
    } else {
      _onWorkerMessage(message);
    }
  }

  void _onWorkerMessage(dynamic message) {
    if (message is _WorkerBarrier) {
      _barriers.remove(message.id)?.complete();
      return;
    } else if (message is _RecognitionFailed || message is List) {
      state = EngineState.error;
      error = message is _RecognitionFailed ? message.error : '$message';
      for (final barrier in _barriers.values) {
        barrier.completeError(StateError(error!));
      }
      _barriers.clear();
    } else if (message is _RemoteStatus) {
      if (remoteConnected != message.up) {
        remoteConnected = message.up;
        notifyListeners();
      }
    } else if (message is _RemoteFallback) {
      _onRemoteFallback(message.kind);
    } else if (message is _DraftText) {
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
      final snapRaw = _draftRaw;
      final needsConvert = script == 'traditional' &&
          snapRaw.isNotEmpty &&
          _draftConvertedRaw != snapRaw;
      final seg = FinalSegment(message.index, raw: snapRaw)
        ..text = draft
        ..decoding = true
        ..start = _segmentStart(message.samples);
      finals.add(seg);
      _setDraft('');
      if (needsConvert) {
        unawaited(_convertDecodingPreview(seg, snapRaw));
      }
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
          if (script == 'traditional') s.text = '';
          finals.add(s);
        } else {
          s.raw = message.text;
        }
        s.decoding = false;
        s.converted = script != 'traditional';
        if (script == 'traditional') {
          unawaited(_convertSegment(s));
        } else {
          s.text = message.text;
          unawaited(_subtitles.translateSegmentIfDue(s));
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

  /// 一次性遠端 fallback 提示 — 同一 kind 每次 session 只出現一次。
  void _onRemoteFallback(RemoteFallbackKind kind) {
    if (_fallbackShown.add(kind)) {
      remoteFallback = kind;
      notifyListeners();
    }
  }

  void _setDraft(String raw) {
    _draftRaw = raw;
    _subtitles.onDraftChanged(raw);
    if (raw.isEmpty || script != 'traditional') {
      draft = raw;
      _draftConvertedRaw = '';
      return;
    }
    unawaited(() async {
      try {
        final converted = await _toTraditional(raw);
        if (!_disposed &&
            script == 'traditional' &&
            _draftRaw.startsWith(raw) &&
            raw.length > _draftConvertedRaw.length) {
          draft = converted;
          _draftConvertedRaw = raw;
          notifyListeners();
        }
      } catch (_) {
        // Conversion unavailable — keep the raw text.
        if (!_disposed &&
            _draftRaw.startsWith(raw) &&
            raw.length > _draftConvertedRaw.length) {
          draft = raw;
          _draftConvertedRaw = raw;
          notifyListeners();
        }
      }
    }());
  }

  Future<void> _convertDecodingPreview(FinalSegment s, String raw) async {
    try {
      final converted = await _toTraditional(raw);
      if (!_disposed &&
          s.decoding &&
          finals.contains(s) &&
          s.raw == raw &&
          script == 'traditional') {
        s.text = converted;
        notifyListeners();
      }
    } catch (_) {
      if (!_disposed && s.decoding && finals.contains(s) && s.raw == raw) {
        s.text = raw;
        notifyListeners();
      }
    }
  }

  Future<void> _convertSegment(FinalSegment s) async {
    if (s.edited) return;
    if (_converting++ == 0) _conversionIdle = Completer<void>();
    try {
      final converted = await _toTraditional(s.raw);
      if (!_disposed && finals.contains(s) && script == 'traditional') {
        s.text = converted;
        s.converted = true;
        unawaited(_subtitles.translateSegmentIfDue(s));
        notifyListeners();
      }
    } catch (_) {
      // Conversion unavailable — keep the raw text.
      if (!_disposed && finals.contains(s)) s.text = s.raw;
      s.converted = true;
      unawaited(_subtitles.translateSegmentIfDue(s));
      if (!_disposed) notifyListeners();
    } finally {
      if (--_converting == 0) _conversionIdle?.complete();
    }
  }

  @visibleForTesting
  void debugOnDraft(String text) => _onWorkerMessage(_DraftText(text));

  @visibleForTesting
  void debugOnSegmentDetected(int index, {int samples = 16000}) =>
      _onWorkerMessage(_SegmentDetected(index, samples: samples));

  @visibleForTesting
  void debugOnSegmentFound(int index, String text) =>
      _onWorkerMessage(_SegmentFound(index, text));

  /// Translate every final segment still missing its translation.
  Future<void> backfillTranslations({
    bool reading = false,
    void Function(int done, int total)? onProgress,
  }) =>
      _subtitles.backfill(reading: reading, onProgress: onProgress);

  /// Fill in display forms for translations loaded from the sidecar.
  Future<void> convertSubtitleDisplays() => _subtitles.convertMissingDisplays();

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
    _asrSendPort?.send(
      _RebuildFinal(language: language, modelId: _modelIdFor(language)),
    );
  }

  /// Emit any open speech segment (call when recording stops).
  Future<void> flush() async {
    await drain(flush: true);
    await _conversionIdle?.future;
  }

  /// Bound replay buffering and acknowledge all work before the barrier.
  /// When [waitAsr] is false (live recording), only the VAD/draft isolate is
  /// drained so slow pass-2 decoding never stalls live draft streaming.
  Future<void> drain({bool flush = false, bool waitAsr = true}) {
    if (state != EngineState.ready || _vadSendPort == null) {
      return Future.error(StateError(error ?? 'Recognizer is not ready'));
    }
    final id = ++_barrierSequence;
    final done = Completer<void>();
    _barriers[id] = done;
    _vadSendPort!.send(_WorkerBarrier(id, flush: flush, waitAsr: waitAsr));
    return done.future;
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
    _asrSendPort?.send(
      _RebuildFinal(language: language, modelId: _modelIdFor(language)),
    );
    _vadSendPort?.send(_SetDraftEnabled(_draftSupported, language: language));
    // The new language's draft upgrade may not be on disk yet — fetch it in
    // the background and hot-swap when done.
    if (sessionWorker) {
      final needed = onDraftNeeded;
      if (needed != null) unawaited(needed(language).catchError((_) {}));
    } else {
      _ensureDraftInBackground(language);
    }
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

  /// Reconvert live transcript lines in place when the global Chinese script
  /// flips (manually edited segments keep their text).
  Future<void> _applyScript(String value) async {
    notifyListeners();

    if (value == 'traditional') {
      await Future.wait([
        for (final s in finals)
          if (!s.edited) _convertSegment(s),
      ]);
      final raw = _draftRaw;
      if (raw.isNotEmpty) {
        try {
          final converted = await _toTraditional(raw);
          if (!_disposed && _draftRaw == raw && script == 'traditional') {
            draft = converted;
            _draftConvertedRaw = raw;
          }
        } catch (_) {
          if (!_disposed && _draftRaw == raw) {
            draft = raw;
            _draftConvertedRaw = raw;
          }
        }
      }
    } else {
      // Back to the model output — no lossy round-trip.
      for (final s in finals) {
        s.converted = true;
        if (!s.edited) s.text = s.raw;
      }
      draft = _draftRaw;
      _draftConvertedRaw = '';
    }
    if (!_disposed) notifyListeners();
  }

  // ── Downloads ──

  /// Download a model (language model or punctuation). Progress is reported
  /// in [downloads] by the central watcher. Callers own error display.
  Future<void> downloadDedicated(DedicatedModel m) async {
    final dir = modelsDir;
    if (dir == null) throw Exception('模型目錄尚未就緒');
    await _tracker.ensureStarted();
    downloads[m.id] = DownloadProgress.forModel(
      m,
      fraction: 0,
      currentFile: '',
    );
    if (!_disposed) notifyListeners();
    try {
      // Awaited downloads report progress through the per-call callbacks —
      // the shared updates stream never sees those tasks.
      await downloadModel(
        m,
        dir,
        onProgress: (f, fraction) =>
            _tracker.foldFileProgress(m, dir, f, fraction),
      );
      // Models without their own punctuation need the shared punct model —
      // fetch it right after (best effort; the wizard lists it separately
      // and the next launch retries).
      if (!m.selfPunctuating &&
          !punctModel.isDownloaded(dir) &&
          !downloads.containsKey(punctModel.id)) {
        try {
          await downloadDedicated(punctModel);
        } catch (_) {}
      }
      if (m.language.isNotEmpty && !m.id.startsWith('draft-')) {
        for (final lang in m.language.split(',')) {
          _ensureDraftInBackground(lang);
        }
      }
      downloads.remove(m.id);
      refreshFinal(); // the new model (or punct) takes effect at once
    } catch (e) {
      downloads.remove(m.id);
      rethrow;
    } finally {
      if (!_disposed) notifyListeners();
    }
  }

  /// Uninstall a downloaded model. The shared punctuation model is kept on
  /// disk — other models may still need it.
  Future<void> deleteDedicated(DedicatedModel m) async {
    if (modelInUse?.call(m.id) ?? false) {
      throw StateError('Model is in use');
    }
    final dir = modelsDir;
    if (dir == null) return;
    await deleteModel(m, dir);
    refreshFinal();
    notifyListeners();
  }

  Future<void>? _releasing;

  Future<void> releaseWorkers() {
    _cancelInit = true;
    return _releasing ??= _releaseWorkers().whenComplete(() => _releasing = null);
  }

  Future<void> _releaseWorkers() async {
    final pending = <Future<void>>[];
    for (final port in [_vadSendPort, _asrSendPort]) {
      if (port == null) continue;
      final id = ++_barrierSequence;
      final done = Completer<void>();
      _barriers[id] = done;
      pending.add(done.future);
      port.send(_Shutdown(id));
    }
    try {
      await Future.wait(pending).timeout(const Duration(seconds: 5));
    } catch (_) {
      // A failed worker may not acknowledge shutdown; reclaim its isolate.
    }
    _killWorkers();
  }

  void _killWorkers() {
    _vadIsolate?.kill(priority: Isolate.immediate);
    _asrIsolate?.kill(priority: Isolate.immediate);
    _vadReceivePort?.close();
    _asrReceivePort?.close();
    _vadIsolate = null;
    _asrIsolate = null;
    _vadReceivePort = null;
    _asrReceivePort = null;
    _vadSendPort = null;
    _asrSendPort = null;
    _maxIndex = -1;
    _resetBarrier = -1;
    draft = '';
    _draftRaw = '';
    _draftConvertedRaw = '';
    _subtitles.reset();
    isSpeech = false;
    remoteConnected = null;
    for (final barrier in _barriers.values) {
      barrier.completeError(StateError('Recognizer stopped'));
    }
    _barriers.clear();
    state = EngineState.uninitialized;
  }

  @override
  void dispose() {
    _disposed = true;
    kSettings.removeListener(_onSettingsChanged);
    if (translations.onRemoteFallback == _onRemoteFallback) {
      translations.onRemoteFallback = null;
    }
    _subtitles.dispose();
    _tracker.dispose();
    unawaited(releaseWorkers());
    super.dispose();
  }
}

// ── Messages ──

class _AudioChunk {
  final Float32List samples;
  const _AudioChunk(this.samples);
}

class _Reset {}

class _WorkerBarrier {
  final int id;
  final bool flush;
  final bool waitAsr;
  const _WorkerBarrier(this.id, {this.flush = false, this.waitAsr = true});
}

class _Shutdown {
  final int id;
  const _Shutdown(this.id);
}

class _RecognitionFailed {
  final String error;
  const _RecognitionFailed(this.error);
}

class _ResetDone {}

class _SetDraftEnabled {
  final bool enabled;

  /// Session language at send time — a change makes the VAD isolate rebuild
  /// its draft recognizer (per-language draft model when downloaded).
  final String? language;
  const _SetDraftEnabled(this.enabled, {this.language});
}

class _RemoteFallback {
  final RemoteFallbackKind kind;
  const _RemoteFallback(this.kind);
}

/// 遠端精修連線狀態（client onUp/onDown + 每次請求後回報）。
class _RemoteStatus {
  final bool up;
  const _RemoteStatus(this.up);
}

/// PC 設定變更 — 兩 isolate 各收一條；init 後的唯一 cfg 更新路徑。
class _RemoteCfgUpdate {
  final RemoteConfig cfg;
  const _RemoteCfgUpdate(this.cfg);
}

class _RebuildFinal {
  final String language;
  final String modelId; // 'bundled' | a DedicatedModel id
  const _RebuildFinal({required this.language, required this.modelId});
}

class _AsrSegmentRequest {
  final int index;
  final Float32List samples;
  final int sampleRate;
  const _AsrSegmentRequest({
    required this.index,
    required this.samples,
    required this.sampleRate,
  });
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
  final RemoteConfig? remoteCfg;
  const _VadInitRequest({
    required this.asrSegmentPort,
    required this.uiSendPort,
    required this.modelsDir,
    required this.draftEnabled,
    required this.draftLanguage,
    this.remoteCfg,
  });
}

class _AsrInitRequest {
  final SendPort readyPort;
  final SendPort resultPort;
  final String modelsDir;
  final String language;
  final Map<String, String> choices;
  final RemoteConfig? remoteCfg;
  const _AsrInitRequest({
    required this.readyPort,
    required this.resultPort,
    required this.modelsDir,
    required this.language,
    required this.choices,
    this.remoteCfg,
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

/// Force-cut: after [kMaxSegmentSeconds] of open speech, cut at the first
/// quiet window (RMS below [kForceCutRms]) so the boundary lands on a
/// natural pause instead of mid-word; [kMaxSegmentForceCutSeconds] is the
/// no-pause fallback deadline.
const double kForceCutRms = 0.01;
const int kMaxSegmentForceCutSeconds = 35;

// ── VAD isolate: Silero VAD + draft (online streaming / offline re-decode) ──

Future<void> _vadIsolateEntry(_VadInitRequest req) async {
  await sherpa_onnx.initBindingsAsync();

  final vad = sherpa_onnx.VoiceActivityDetector(
    config: vadConfig(req.modelsDir),
    bufferSizeInSeconds: 300,
  );
  // Draft pass 1, two modes per language — non-final: rebuilt when the draft
  // upgrade installs or the session language changes. Null while no draft
  // model is on disk — pass 1 simply emits nothing until then.
  //  - online (zh/en): streaming recognizer, decode-while-ready per chunk.
  //  - offline re-decode (yue): the final WSYue model re-decodes the open
  //    segment's prefix whenever draftRedecodeDue fires — no usable
  //    streaming Cantonese model exists (trilingual paraformer measured
  //    CER ~39% on our harness, ~2× worse than re-decoding WSYue).
  final draftCfg = req.draftEnabled
      ? draftConfig(req.modelsDir, language: req.draftLanguage)
      : (online: null, offline: null);
  var draftRecognizer = draftCfg.online != null
      ? sherpa_onnx.OnlineRecognizer(draftCfg.online!)
      : null;
  var draftOffline = draftCfg.offline != null
      ? sherpa_onnx.OfflineRecognizer(draftCfg.offline!)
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
  // Offline re-decode state: chunks of the open segment, fresh audio since
  // the last re-decode, and its wall time (paces the next one).
  final segChunks = <Float32List>[];
  var segBufSamples = 0;
  var segNewSecs = 0.0;
  var lastDecodeWallSecs = 0.0;
  // Silence samples since VAD last saw speech — drives the streaming draft's
  // power gate (draftFeedDue): decoding stops kDraftTailSamples past the
  // flip chunk and stays idle until speech reopens.
  var draftTailSilence = 0;

  // PC 偽串流 — 宣告在前（resetDraftPreview 會引用）；client 於下方賦值。
  var streamHealthy = false;
  late final RemoteClient streamClient;

  /// Drop the offline re-decode buffer (segment ended / reset / disabled /
  /// language switched).
  void clearSegBuf() {
    segChunks.clear();
    segBufSamples = 0;
    segNewSecs = 0;
    lastDecodeWallSecs = 0;
  }

  /// New segment / disabled draft / reset — clear both draft modes.
  void resetDraftPreview() {
    if (streamHealthy) {
      streamClient.stopStream(); // 伺服器清空視窗，回空文字重置預覽。
    } else if (draftOffline != null) {
      clearSegBuf();
    } else {
      draftRecognizer?.reset(draftStream!);
    }
    lastDraftSent = '';
    req.uiSendPort.send(_DraftText(''));
  }

  /// Decode every frame the streaming draft has buffered and push new text.
  /// Cheap no-op when nothing is ready.
  void drainDraft() {
    final r = draftRecognizer;
    final s = draftStream;
    if (r == null || s == null) return;
    while (r.isReady(s)) {
      r.decode(s);
    }
    final draftText = normalizeDraftCase(r.getResult(s).text);
    if (draftText != lastDraftSent) {
      lastDraftSent = draftText;
      req.uiSendPort.send(_DraftText(draftText));
    }
  }

  // PC 偽串流 — 健康時取代本地草稿：音訊塊轉發、視窗文字回來當預覽；
  // 斷線即恢復本地草稿（onDown → streamHealthy=false，下一塊走原路徑）。
  streamClient = RemoteClient(
    config: req.remoteCfg ?? const RemoteConfig(),
    onStreamText: (text) {
      lastDraftSent = text;
      req.uiSendPort.send(_DraftText(text));
    },
    onUp: () {
      streamHealthy = true;
      resetDraftPreview();
    },
    onDown: () {
      streamHealthy = false;
      req.uiSendPort.send(const _RemoteFallback(RemoteFallbackKind.stream));
    },
  );
  if ((req.remoteCfg ?? const RemoteConfig()).isActive) {
    unawaited(streamClient.connect());
  }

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
        req.asrSegmentPort.send(
          _AsrSegmentRequest(
            index: idx,
            samples: Float32List.sublistView(segSamples, from, to),
            sampleRate: 16000,
          ),
        );
        from = to;
      }
      vad.pop();
      // Draft belongs to the finished segment — start fresh.
      resetDraftPreview();
    }
  }

  /// End the open speech segment now and hand it to pass 2 — bounds the
  /// live draft length and the pass-2 wait on continuous speech.
  void forceCut() {
    vad.flush();
    openSamples = 0;
    drainSegments();
  }

  void acceptInput(Float32List samples) {
    vad.acceptWaveform(samples);

    // Speech state first — isSpeech consumers (red-dot fallback) must not
    // wait behind draft decode, which can block this isolate for seconds.
    req.uiSendPort.send(_SpeechState(vad.isDetected()));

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
    // PC 偽串流健康時整段跳過 — 同手機 yue 草稿的閘門：偵測到語音才上傳
    // （靜音不上傳，窗口純語音，Qwen3 不吃前導靜音才不會碎片化）。
    final dec = draftOffline;
    if (streamHealthy) {
      if (vad.isDetected()) streamClient.feedStream(samples);
    } else {
      // 串流斷線重試 — 冷卻節流在 client 內；連上後 onUp 恢復 PC 預覽。
      unawaited(streamClient.connect());
      if (draftEnabled && dec != null) {
      // Offline re-decode mode (yue): accumulate the open segment, decode its
      // whole prefix whenever the pacing rule fires. Short prefixes decode
      // in well under a second — the preview is near-continuous early on and
      // paces itself as the segment grows.
      if (vad.isDetected()) {
        segChunks.add(samples);
        segBufSamples += samples.length;
        segNewSecs += samples.length / 16000;
        if (draftRedecodeDue(
            segNewSecs, lastDecodeWallSecs, segBufSamples / 16000)) {
          final buf = Float32List(segBufSamples);
          var pos = 0;
          for (final c in segChunks) {
            buf.setAll(pos, c);
            pos += c.length;
          }
          final sw = Stopwatch()..start();
          final stream = dec.createStream();
          stream.acceptWaveform(samples: buf, sampleRate: 16000);
          dec.decode(stream);
          final text = dec.getResult(stream).text;
          stream.free();
          lastDecodeWallSecs = sw.elapsedMicroseconds / 1e6;
          segNewSecs = 0;
          if (text != lastDraftSent) {
            lastDraftSent = text;
            req.uiSendPort.send(_DraftText(text));
          }
        }
      } else {
        // No open segment — nothing to preview.
        clearSegBuf();
      }
    } else {
      final r = draftRecognizer;
      final s = draftStream;
      if (draftEnabled && r != null && s != null) {
        // Power gate: feed only while speech is open or within the tail
        // window after it — silence between sentences decodes nothing. The
        // settle drain flushes frames still waiting for right-context.
        final detected = vad.isDetected();
        final feed = draftFeedDue(detected, draftTailSilence, samples.length);
        draftTailSilence = detected ? 0 : draftTailSilence + samples.length;
        if (feed) {
          s.acceptWaveform(samples: samples, sampleRate: 16000);
          drainDraft();
        }
      }
    }
    }

    drainSegments();
  }

  void flushInput() {
    vad.flush();
    openSamples = 0;
    // Recording ended — drain the recognizer's buffered frames so its state
    // settles; the preview text itself is cleared by the segment-end reset
    // below (the finals take over).
    drainDraft();
    drainSegments();
  }

  receivePort.listen((message) {
    try {
      if (message is _Shutdown) {
        streamClient.dispose();
        draftStream?.free();
        draftRecognizer?.free();
        draftOffline?.free();
        vad.free();
        req.uiSendPort.send(_WorkerBarrier(message.id));
        receivePort.close();
        return;
      }
      if (message is _Reset) {
        vad.reset();
        openSamples = 0;
        draftTailSilence = 0;
        draftStream?.free();
        draftStream = draftRecognizer?.createStream();
        clearSegBuf();
        // segmentIndex is never reset — indices stay monotonic so the UI can
        // drop stale results from before the reset.
        req.uiSendPort.send(_ResetDone());
        return;
      }
      if (message is _WorkerBarrier) {
        if (message.flush) {
          flushInput();
        }
        if (message.waitAsr) {
          req.asrSegmentPort.send(message);
        } else {
          req.uiSendPort.send(message);
        }
        return;
      }
      if (message is _RemoteCfgUpdate) {
        // PC 串流設定變更 — 重連或收攤；斷線後本地草稿自然接手。
        streamClient.configure(message.cfg);
        streamHealthy = streamClient.healthy;
        if (!streamHealthy && message.cfg.isActive) {
          unawaited(streamClient.connect());
        }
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
          draftOffline?.free();
          draftRecognizer = null;
          draftStream = null;
          draftOffline = null;
          // Seg-state must clear unconditionally here — resetDraftPreview
          // would take the online branch now that draftOffline is null and
          // leave stale yue audio in the buffer.
          clearSegBuf();
          draftTailSilence = 0;
          lastDraftSent = '';
          req.uiSendPort.send(_DraftText(''));
        }
        final cfg = draftConfig(req.modelsDir, language: draftLanguage);
        if (draftRecognizer == null &&
            draftOffline == null &&
            (cfg.online != null || cfg.offline != null)) {
          // Build when the upgrade for [draftLanguage] is on disk — covers
          // the first install and the post-download hot-swap. Local catch:
          // a corrupt draft must not error the whole engine (it's an
          // enhancement) — purge so the next launch re-downloads.
          try {
            if (cfg.online != null) {
              draftRecognizer = sherpa_onnx.OnlineRecognizer(cfg.online!);
              draftStream = draftRecognizer!.createStream();
            } else {
              draftOffline = sherpa_onnx.OfflineRecognizer(cfg.offline!);
            }
          } catch (e) {
            debugPrint('Draft model failed to load; purging: $e');
            purgeModelDir(req.modelsDir, draftModelFor(draftLanguage)!.id);
          }
          lastDraftSent = '';
          req.uiSendPort.send(_DraftText(''));
        }
        if (!draftEnabled || (draftRecognizer == null && draftOffline == null)) {
          resetDraftPreview();
        }
        return;
      }
      if (message is! _AudioChunk) return;

      final samples = message.samples;
      acceptInput(samples);
    } catch (e, st) {
      debugPrint('VAD isolate error: $e\n$st');
      req.uiSendPort.send(_RecognitionFailed('$e'));
    }
  });
}

// ── ASR isolate: final pass ──

/// Opened pass-2 engines for one model choice.
typedef _FinalEngines = ({
  FunasrAsr? funasr,
  sherpa_onnx.OfflineRecognizer? recognizer,
  sherpa_onnx.OfflinePunctuation? punct,
});

class _NativeUnavailableError extends StateError {
  _NativeUnavailableError(super.message);
}

/// Build (not yet owned) pass-2 engines for [choice]. Fun-ASR-Nano runs on
/// the llama.cpp FFI path; [choice.config] is a placeholder then and must
/// not be instantiated. Nano is self-punctuating.
_FinalEngines _buildFinal(
  FinalConfigChoice choice,
  String modelsDir,
) {
  final funasr = choice.funasr ? FunasrAsr.tryOpen(modelsDir) : null;
  if (choice.funasr && funasr == null) {
    final detail = FunasrAsr.lastError ?? 'native library unavailable';
    debugPrint('Fun-ASR-Nano failed to open: $detail');
    throw _NativeUnavailableError('Fun-ASR-Nano: $detail');
  }
  return (
    funasr: funasr,
    recognizer:
        funasr != null ? null : sherpa_onnx.OfflineRecognizer(choice.config!),
    punct: funasr != null || choice.selfPunctuating
        ? null
        : createPunctuation(modelsDir),
  );
}

Future<void> _asrIsolateEntry(_AsrInitRequest req) async {
  await sherpa_onnx.initBindingsAsync();
  if (!['off', 'system', 'dpdfnet'].contains(kDenoiseMode)) {
    throw StateError('Unknown VOLOC_DENOISE: $kDenoiseMode');
  }

  var sessionLanguage = req.language;
  var currentLocalChoiceId = req.choices[req.language] ?? bundledId;
  var remoteCfg = req.remoteCfg ?? const RemoteConfig();
  FunasrAsr? funasr;
  sherpa_onnx.OfflineRecognizer? recognizer;
  sherpa_onnx.OfflinePunctuation? punct;
  var localEnginesBuilt = false;

  void buildLocal({required bool throwIfMissing}) {
    final choice = resolveFinalConfig(
      req.modelsDir,
      sessionLanguage,
      currentLocalChoiceId,
    );
    if (choice == null) {
      if (throwIfMissing) {
        throw StateError(
          'no final ASR model downloaded for $sessionLanguage — onboarding '
          'download must complete before entering the app',
        );
      }
      debugPrint('no ASR model for $sessionLanguage, keeping the current one');
      return;
    }
    final _FinalEngines eng;
    try {
      eng = _buildFinal(choice, req.modelsDir);
    } on _NativeUnavailableError catch (e) {
      // Native library missing — keep downloaded model files intact, but never
      // silently swallow the user's explicit model choice.
      if (throwIfMissing) rethrow;
      req.resultPort.send(_RecognitionFailed('$e'));
      return;
    } catch (e) {
      // Corrupt/truncated download — purge so the next launch re-downloads.
      debugPrint('ASR model ${choice.id} failed to load; purging: $e');
      purgeModelDir(req.modelsDir, choice.id);
      if (throwIfMissing) rethrow;
      return;
    }
    recognizer?.free();
    punct?.free();
    funasr?.close();
    funasr = eng.funasr;
    recognizer = eng.recognizer;
    punct = eng.punct;
    localEnginesBuilt = true;
  }

  /// Client 工廠 — 回呼集中在此，任何建立路徑都必然回報狀態。
  RemoteClient makeRemoteClient() => RemoteClient(
        config: remoteCfg,
        onUp: () => req.resultPort.send(const _RemoteStatus(true)),
        onDown: () => req.resultPort.send(const _RemoteStatus(false)),
      );
  RemoteClient? remoteClient;
  if (remoteCfg.isActive) {
    // 遠端精修啟用 — 不預建本地引擎，失敗才惰性載入該語言的手機模型。
    remoteClient = makeRemoteClient();
  } else {
    buildLocal(throwIfMissing: true);
  }
  sherpa_onnx.OfflineSpeechDenoiser? denoiser;
  final denoiseLoad = Stopwatch()..start();
  if (kDenoiseMode == 'dpdfnet') {
    try {
      denoiser = sherpa_onnx.OfflineSpeechDenoiser(dpdfnetConfig(req.modelsDir));
    } catch (e) {
      debugPrint('DPDFNet initialization failed; using raw: $e');
    }
  }
  denoiseLoad.stop();
  final receivePort = ReceivePort();
  req.readyPort.send(receivePort.sendPort);
  if (remoteClient != null) {
    unawaited(remoteClient.connect().then(
      (ok) => req.resultPort.send(_RemoteStatus(ok)),
    ));
  }

  await for (final message in receivePort) {
    if (message is _RemoteCfgUpdate) {
      remoteCfg = message.cfg;
      if (!remoteCfg.isActive) {
        remoteClient?.dispose();
        remoteClient = null;
        req.resultPort.send(const _RemoteStatus(false));
        if (!localEnginesBuilt) buildLocal(throwIfMissing: false);
        continue;
      }
      if (remoteClient == null) {
        remoteClient = makeRemoteClient();
      } else {
        remoteClient.configure(remoteCfg);
      }
      await remoteClient.connect();
      req.resultPort.send(_RemoteStatus(remoteClient.healthy));
      continue;
    }
    if (message is _Shutdown) {
      remoteClient?.dispose();
      denoiser?.free();
      recognizer?.free();
      punct?.free();
      funasr?.close();
      req.resultPort.send(_WorkerBarrier(message.id));
      receivePort.close();
      break;
    }
    if (message is _WorkerBarrier) {
      req.resultPort.send(message);
      continue;
    }
    if (message is _RebuildFinal) {
      // Settings change: rebuild with the new model/language. Messages are
      // strictly serialized by `await for`, so no decode is in flight.
      try {
        sessionLanguage = message.language;
        currentLocalChoiceId = message.modelId;
        if (!localEnginesBuilt && remoteCfg.isActive) {
          // 遠端運作中尚未建本地引擎 — 僅記下新語言/模型，退回時再建。
          continue;
        }
        buildLocal(throwIfMissing: false);
        debugPrint('ASR model switched: language=${message.language}');
      } catch (e, st) {
        debugPrint('Failed to switch ASR model: $e\n$st');
      }
      continue;
    }
    if (message is! _AsrSegmentRequest) continue;
    if (remoteCfg.isActive) {
      // 遠端精修 — 逾時動態 3-10 秒（隨段落長度）；失敗退該語言本地模型並提示一次。
      final dur = message.samples.length / message.sampleRate;
      final timeout = Duration(
          milliseconds: ((dur * 0.25 + 1.0).clamp(3.0, 10.0) * 1000).round());
      final client = remoteClient;
      if (client != null && !client.healthy) {
        // 重試 — client 內建 3 秒冷卻節流；PC 後開也能自動恢復。
        unawaited(client.connect());
      }
      if (client != null && client.healthy) {
        final text =
            await client.transcribe(message.samples, message.sampleRate,
                timeout);
        req.resultPort.send(_RemoteStatus(client.healthy));
        if (text != null && text.isNotEmpty) {
          debugPrint('REMOTE_PERF segment=${message.index} '
              'audio=${dur.toStringAsFixed(1)}');
          req.resultPort.send(_SegmentFound(message.index, text));
          continue;
        }
      }
      req.resultPort.send(const _RemoteFallback(RemoteFallbackKind.asr));
      if (!localEnginesBuilt) {
        buildLocal(throwIfMissing: false);
        if (localEnginesBuilt) {
          debugPrint('Remote unreachable — local fallback engines built');
        }
      }
    }
    final wallWatch = Stopwatch()..start();
    var fallback = kDenoiseMode == 'dpdfnet' && denoiser == null;
    final samples = denoiser == null
        ? message.samples
        : enhanceFinalSegment(message.samples, message.sampleRate,
            (padded) => denoiser!.run(samples: padded, sampleRate: message.sampleRate),
            (e) {
              fallback = true;
              debugPrint('DPDFNet segment ${message.index} failed; using raw: $e');
            });
    final denoiseUs = wallWatch.elapsedMicroseconds;
    void logPerformance() {
      final total = wallWatch.elapsedMicroseconds / 1e6;
      final audio = message.samples.length / message.sampleRate;
      debugPrint('FINAL_PERF mode=$kDenoiseMode segment=${message.index} '
          'audio=$audio denoise=${denoiseUs / 1e6} '
          'decode=${total - denoiseUs / 1e6} total=$total '
          'rtf=${audio == 0 ? 0 : total / audio} fallback=$fallback '
          'denoise_load=${denoiseLoad.elapsedMicroseconds / 1e6}');
    }
    final f = funasr;
    if (f != null) {
      try {
        final sw = Stopwatch()..start();
        final text = f.transcribe(samples);
        final wall = sw.elapsedMilliseconds;
        debugPrint(
          'funasr: $wall ms / ${message.samples.length ~/ 16000} s'
          ' RTF=${(wall / 1000 / (message.samples.length / 16000)).toStringAsFixed(3)}',
        );
        req.resultPort.send(_SegmentFound(message.index, text));
      } catch (e, st) {
        debugPrint('funasr error: $e\n$st');
        req.resultPort.send(_RecognitionFailed('$e'));
      } finally {
        logPerformance();
      }
      continue;
    }
    final r = recognizer;
    if (r == null) continue;
    try {
      final stream = r.createStream();
      stream.acceptWaveform(
        samples: samples,
        sampleRate: message.sampleRate,
      );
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
      req.resultPort.send(_RecognitionFailed('$e'));
    } finally {
      logPerformance();
    }
  }
}
