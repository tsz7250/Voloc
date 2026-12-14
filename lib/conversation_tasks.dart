import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'app_settings.dart';
import 'asr_models.dart';
import 'asr_service.dart';
import 'transcript_store.dart';

enum ConversationStatus { idle, recording, queued, processing, failed }

/// Owns unfinished conversations independently of navigation routes.
class ConversationTasks extends ChangeNotifier {
  static final _instances = Expando<ConversationTasks>();

  static ConversationTasks forService(AsrService settings) =>
      _instances[settings] ?? ConversationTasks(settings);

  ConversationTasks(this.settings, {AsrService Function()? createEngine})
      : _createEngine =
            createEngine ?? (() => AsrService(sessionWorker: true)) {
    _instances[settings] = this;
    settings.modelInUse = isModelInUse;
    settings.onDraftReady = _onDraftReady;
  }

  void _onDraftReady(String lang) {
    if (_disposed) return;
    for (final task in _tasks) {
      if (task.engine.language == lang) task.engine.refreshDraft();
    }
  }

  /// Ensure [engine]'s current language has its draft model on disk.
  Future<void> prepareDraft(AsrService engine) async {
    await settings.ensureModelsDir();
    engine.modelsDir ??= settings.modelsDir;
    await settings.ensureDraftDownloaded(engine.language);
    engine.refreshDraft();
  }

  final AsrService settings;
  final AsrService Function() _createEngine;
  final List<ConversationTask> _tasks = [];
  int _running = 0;
  bool _disposed = false;

  ConversationTask? taskFor(String path) {
    for (final task in _tasks) {
      if (task.path == path) return task;
    }
    return null;
  }

  bool isBusy(String path) => taskFor(path)?.busy ?? false;

  void forget(String path) {
    final task = taskFor(path);
    if (task == null || task.busy || task._views != 0) return;
    _tasks.remove(task);
    task.dispose();
  }

  bool isModelInUse(String id) => _tasks.any(
        (task) =>
            task.busy &&
            ((modelById(id)?.supports(task.engine.language) ?? false) ||
                id == 'punct' ||
                id.startsWith('draft-')),
      );

  ConversationTask open({String? path}) {
    final existing = path == null ? null : taskFor(path);
    if (existing != null) {
      existing._views++;
      return existing;
    }
    final engine = _createEngine()
      ..language = settings.language
      ..modelsDir = settings.modelsDir
      ..modelChoice.addAll(settings.modelChoice)
      ..onDraftNeeded = settings.ensureDraftDownloaded;
    final task = ConversationTask._(this, engine, path);
    _tasks.add(task);
    return task;
  }

  void _changed() {
    if (_disposed) return;
    notifyListeners();
    settings.modelUsageChanged();
  }

  void _schedule() {
    if (_disposed) return;
    // Recording owns the CPU: while the mic is live, pass-2 of other
    // conversations waits — queued ones resume when the recording task's
    // _run completes (its whenComplete re-enters _schedule).
    final recording = _tasks.any((task) => task._recording);
    for (final task in List.of(_tasks)) {
      if (_running >= 2) break;
      if (task.status != ConversationStatus.queued || task._running) continue;
      if (recording && !task._recording) continue;
      _running++;
      task._running = true;
      unawaited(
        task._run().whenComplete(() {
          _running--;
          task._running = false;
          task._changed();
          _collect(task);
          _schedule();
        }),
      );
    }
  }

  void _collect(ConversationTask task) {
    if (!_disposed &&
        task._views == 0 &&
        !task.busy &&
        task.status != ConversationStatus.failed &&
        !task._running) {
      _tasks.remove(task);
      task.dispose();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    for (final task in _tasks) {
      task.dispose();
    }
    _tasks.clear();
    _instances[settings] = null;
    settings.modelInUse = null;
    settings.onDraftReady = null;
    super.dispose();
  }
}

class ConversationTask extends ChangeNotifier {
  ConversationTask._(this.owner, this.engine, this.path) {
    if (path != null) {
      final lines = _readLines(path!);
      final meta = _store.readMeta(path!);
      audioSeconds = meta.audioSeconds;
      engine.replaceTranscript(lines);
      _applySidecars(meta.starts, _store.readTrans(path!));
    }
    engine.addListener(_onEngineUpdate);
  }

  List<String> _readLines(String p) => _store
      .readSync(p)
      .split('\n')
      .where((line) => line.trim().isNotEmpty)
      .toList();

  /// Fill [engine.finals] with the sidecar start times and translations;
  /// restores the recorded conversation language so display-script OpenCC
  /// and backfill direction match the original recording.
  void _applySidecars(List<double?> starts, TranscriptTranslations trans) {
    final lang = trans.language;
    if (lang != null && lang.isNotEmpty) engine.language = lang;
    for (var i = 0; i < engine.finals.length; i++) {
      engine.finals[i].start = i < starts.length ? starts[i] : null;
      final t = i < trans.translations.length ? trans.translations[i] : null;
      if (t != null && t.isNotEmpty) engine.finals[i].translation = t;
    }
    unawaited(engine.convertSubtitleDisplays());
  }

  List<String?> _segmentTranslations(Iterable<FinalSegment> segments) => [
        for (final s in segments)
          s.translation.isEmpty ? null : s.translation,
      ];

  final ConversationTasks owner;
  final AsrService engine;
  final TranscriptStore _store = TranscriptStore();
  String? path;
  double audioSeconds = 0;
  ConversationStatus status = ConversationStatus.idle;
  String? error;
  RandomAccessFile? _audio;
  int _offset = 0;
  double _base = 0;
  bool _recording = false;
  bool _running = false;
  bool _preloaded = false;
  bool _disposed = false;
  int _views = 1;
  Completer<void>? _dataReady;
  Future<void> _saves = Future.value();
  Object? _saveError;
  String _lastSaved = '';
  List<double?> _lastStarts = [];
  List<String?> _lastTranslations = [];

  bool get busy =>
      _recording ||
      _running ||
      status == ConversationStatus.queued ||
      status == ConversationStatus.processing;

  void detach() {
    _views--;
    if (_views == 0 && _preloaded && !busy) {
      _preloaded = false;
      unawaited(engine.releaseWorkers());
    }
    owner._collect(this);
  }

  void _changed() {
    if (_disposed) return;
    notifyListeners();
    owner._changed();
  }

  /// Ensure the current language's draft model is on disk before recording.
  /// Throws on download failure so the UI can block recording and offer retry.
  Future<void> ensureDraftReady() => owner.prepareDraft(engine);

  /// Pre-warm model isolates on new conversations so tapping Record starts
  /// with near-zero delay; old conversations stay lightweight for reading.
  Future<void> preload() async {
    if (_disposed || busy || engine.state != EngineState.uninitialized) return;
    await owner.settings.ensureModelsDir();
    if (_disposed || _views == 0) return;
    engine.modelsDir ??= owner.settings.modelsDir;
    final dir = engine.modelsDir;
    if (dir == null) return;
    final hasFinal = kSettings.remoteConfig.isActive ||
        resolveFinalConfig(
                dir, engine.language, engine.modelChoice[engine.language] ?? bundledId) !=
            null;
    if (!hasFinal) return;
    _preloaded = true;
    unawaited(ensureDraftReady().catchError((_) {}));
    await engine.init();
  }

  Future<void> start() async {
    if (busy) throw StateError('Conversation is still processing');
    if (owner._tasks.any((task) => task._recording)) {
      throw StateError('Microphone is already in use');
    }
    path ??= await _store.saveLines(null, const []);
    final meta = _store.readMeta(path!);
    final lines = _readLines(path!);
    engine.replaceTranscript(lines);
    _applySidecars(meta.starts, _store.readTrans(path!));
    _lastSaved = lines.join('\n');
    _lastStarts = [for (final segment in engine.finals) segment.start];
    _lastTranslations = _segmentTranslations(engine.finals);
    final file = File(TranscriptStore.pcmPath(path!));
    _offset = file.existsSync() ? file.lengthSync() : 0;
    _audio = file.openSync(mode: FileMode.append);
    _base = audioSeconds;
    _saveError = null;
    error = null;
    _recording = true;
    status = ConversationStatus.queued;
    _changed();
    owner._schedule();
  }

  void acceptPcm(Uint8List bytes) {
    if (!_recording || _audio == null) return;
    try {
      _audio!.writeFromSync(bytes);
      _wakeReader();
    } catch (e) {
      error = '$e';
      status = ConversationStatus.failed;
      _wakeReader();
      _changed();
      rethrow;
    }
  }

  void _wakeReader() {
    _dataReady?.complete();
    _dataReady = null;
  }

  /// Closing the PCM file does not wait for recognition or export encoding.
  void stop() {
    if (!_recording) return;
    _recording = false;
    try {
      _audio?.flushSync();
    } catch (e) {
      error = '$e';
      status = ConversationStatus.failed;
    } finally {
      _audio?.closeSync();
      _audio = null;
      _wakeReader();
    }
    audioSeconds = _base +
        (File(TranscriptStore.pcmPath(path!)).lengthSync() - _offset) / 32000;
    try {
      _store.setAudioSeconds(path!, audioSeconds);
    } catch (e) {
      error = '$e';
      _saveError = e;
      status = ConversationStatus.failed;
    }
    if (status != ConversationStatus.failed) {
      status =
          _running ? ConversationStatus.processing : ConversationStatus.queued;
    }
    _changed();
  }

  void _onEngineUpdate() {
    if (_disposed) return;
    if (_running && engine.state != EngineState.error) _persistFinals();
    notifyListeners();
    if (engine.state == EngineState.error) _wakeReader();
  }

  void _persistFinals() {
    // A later conversion may finish first; save only the contiguous final prefix.
    final segments = engine.finals
        .takeWhile((s) => !s.decoding && s.converted)
        .where((s) => s.text.isNotEmpty)
        .toList();
    final lines = segments.map((s) => s.text).toList();
    final text = lines.join('\n');
    final starts = [for (final segment in segments) segment.start];
    final translations = _segmentTranslations(segments);
    if (text == _lastSaved &&
        listEquals(starts, _lastStarts) &&
        listEquals(translations, _lastTranslations)) {
      return;
    }
    _lastSaved = text;
    _lastStarts = starts;
    _lastTranslations = translations;
    final savedPath = path!;
    _saves = _saves.then((_) async {
      await _store.saveLines(
        savedPath,
        lines,
      );
      // Compute the duration at write time: while recording, the
      // audioSeconds field still holds the previous session's base, and a
      // kill mid-recording would otherwise shift every resumed timestamp.
      final seconds = _base +
          (File(TranscriptStore.pcmPath(savedPath)).lengthSync() - _offset) /
              32000;
      _store.writeMeta(
        savedPath,
        audioSeconds: seconds,
        starts: starts,
      );
      _store.writeTrans(
        savedPath,
        language: engine.language,
        translations: translations,
      );
      owner._changed();
    }).catchError((Object e) {
      _saveError = e;
    });
  }

  /// Rewrite the translation sidecar from the engine finals — the reading
  /// view's backfill path (recording persists through [_persistFinals]).
  /// Best-effort: the conversation may have been deleted mid-backfill.
  void persistTranslations() {
    final p = path;
    if (p == null || busy) return;
    try {
      _store.writeTrans(
        p,
        language: engine.language,
        translations: _segmentTranslations(engine.finals),
      );
    } catch (_) {
      // File vanished (deleted concurrently) — nothing to persist.
    }
  }

  Future<void> _run() async {
    RandomAccessFile? reader;
    try {
      status = _recording
          ? ConversationStatus.recording
          : ConversationStatus.processing;
      _changed();
      await engine.init();
      if (_disposed) return;
      if (engine.state != EngineState.ready) {
        throw StateError(engine.error ?? 'Recognizer initialization failed');
      }
      engine.setAudioBase(_base);
      reader = File(TranscriptStore.pcmPath(path!)).openSync();
      reader.setPositionSync(_offset);
      final pending = <double>[];
      while (!_disposed) {
        if (error != null || engine.state == EngineState.error) {
          throw StateError(error ?? engine.error!);
        }
        // Disk-backed replay bounds PCM memory even when recognition is slower.
        final available = reader.lengthSync() - reader.positionSync();
        final readSize = available > 32768 ? 32768 : available - available % 2;
        final bytes = reader.readSync(readSize);
        if (bytes.isEmpty) {
          if (!_recording) {
            if (available != 0) {
              throw const FormatException('Incomplete PCM sample');
            }
            break;
          }
          _dataReady = Completer<void>();
          await _dataReady!.future;
          continue;
        }
        for (final window in pcmWindows(bytes, pending)) {
          engine.acceptWaveform(window);
        }
        await engine.drain(waitAsr: !_recording);
      }
      if (_disposed) return;
      if (pending.isNotEmpty) {
        // Preserve the last partial VAD window without changing the audio file.
        final tail = Float32List(512)..setAll(0, pending);
        engine.acceptWaveform(tail);
      }
      await engine.flush();
      await engine.translations.drained;
      _persistFinals();
      await _saves;
      if (_saveError != null) throw _saveError!;
      if (engine.state == EngineState.error) throw StateError(engine.error!);
      status = ConversationStatus.idle;
    } catch (e) {
      error = '$e';
      status = ConversationStatus.failed;
    } finally {
      reader?.closeSync();
      await engine.releaseWorkers();
    }
  }

  Future<void> commitDocument(List<String> lines) async {
    if (busy) return;
    final oldLines =
        path == null ? <String>[] : _store.readSync(path!).split('\n');
    final oldStarts =
        path == null ? <double?>[] : _store.readMeta(path!).starts;
    final oldTrans = path == null
        ? (language: null, translations: <String?>[])
        : _store.readTrans(path!);
    final starts = [
      for (var i = 0; i < lines.length; i++)
        i < oldLines.length && i < oldStarts.length && lines[i] == oldLines[i]
            ? oldStarts[i]
            : null,
    ];
    // Unchanged lines keep their stored translation; rewritten lines go
    // null and are re-translated by the backfill below (mode permitting).
    final translations = [
      for (var i = 0; i < lines.length; i++)
        i < oldLines.length &&
                i < oldTrans.translations.length &&
                lines[i] == oldLines[i]
            ? oldTrans.translations[i]
            : null,
    ];
    final savedPath = await _store.saveLines(path, lines);
    _store.writeMeta(savedPath, audioSeconds: audioSeconds, starts: starts);
    _store.writeTrans(savedPath,
        language: engine.language, translations: translations);
    path = savedPath;
    engine.replaceTranscript(lines);
    _applySidecars(
        starts, (language: engine.language, translations: translations));
    _changed();
  }

  @override
  void dispose() {
    _disposed = true;
    _audio?.closeSync();
    _audio = null;
    _wakeReader();
    engine.removeListener(_onEngineUpdate);
    engine.dispose();
    super.dispose();
  }
}
