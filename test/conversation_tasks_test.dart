import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:voloc/app_settings.dart';
import 'package:voloc/asr_service.dart';
import 'package:voloc/asr_models.dart';
import 'package:voloc/conversation_tasks.dart';
import 'package:voloc/remote_asr.dart';
import 'package:voloc/transcript_store.dart';
import 'package:voloc/translation_service.dart';

import 'fake_asr.dart';
import 'path_provider_mock.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AsrService settings;
  late ConversationTasks tasks;
  late List<FakeAsr> engines;

  setUp(() {
    mockPathProvider();
    SharedPreferences.setMockInitialValues({});
    settings = AsrService();
    engines = [];
    tasks = ConversationTasks(settings, createEngine: () {
      final engine = FakeAsr();
      engines.add(engine);
      return engine;
    });
    addTearDown(() {
      tasks.dispose();
      settings.dispose();
    });
  });

  test('leaving a page preserves trailing results, PCM, and partial VAD window',
      () async {
    final task = tasks.open();
    await task.start();
    final path = task.path!;
    task.acceptPcm(Uint8List(1026));
    task.stop();
    task.detach();
    expect(tasks.isBusy(path), isTrue);
    await waitFor(() => engines.single.flushes == 1);
    expect(engines.single.samplesFed, 1024);
    engines.single.emit('最後一句', start: 0.01);
    engines.single.finish.complete();
    await waitFor(() => !task.busy);
    expect(File(path).readAsStringSync(), '最後一句');
    expect(File(TranscriptStore.pcmPath(path)).lengthSync(), 1026);
    expect(File(TranscriptStore.audioPath(path)).existsSync(), isFalse);
    final meta = TranscriptStore().readMeta(path);
    expect(meta.audioSeconds, closeTo(513 / 16000, 0.000001));
    expect(meta.starts, [0.01]);
    await waitFor(() => tasks.taskFor(path) == null);
  });

  test('meta audioSeconds tracks live PCM while recording (kill-safe)',
      () async {
    final store = TranscriptStore();
    final task = tasks.open();
    await task.start();
    final path = task.path!;
    task.acceptPcm(Uint8List(1026)); // 513 samples
    engines.single.emit('即時句', start: 0);
    await waitFor(() => store.readMeta(path).starts.isNotEmpty);
    expect(store.readSync(path), '即時句');
    expect(store.readMeta(path).audioSeconds, closeTo(513 / 16000, 0.000001));
    expect(task.busy, isTrue); // still recording — kill would resume here
    task.stop();
    engines.single.finish.complete();
    await waitFor(() => !task.busy);
  });

  test('two conversations run independently and the third waits for a slot',
      () async {
    final conversations = <ConversationTask>[];
    for (var i = 0; i < 3; i++) {
      settings.language = i == 1 ? 'en' : 'zh';
      final task = tasks.open();
      conversations.add(task);
      await task.start();
      task.acceptPcm(Uint8List(1024));
      task.stop();
    }
    await waitFor(() => engines[0].flushes == 1 && engines[1].flushes == 1);
    expect(engines[2].initializations, 0);
    expect(conversations[2].status, ConversationStatus.queued);
    expect(engines[0].language, 'zh');
    expect(engines[1].language, 'en');
    engines[1].emit('second');
    engines[1].finish.complete();
    await waitFor(() => engines[2].flushes == 1);
    engines[2].emit('third');
    engines[2].finish.complete();
    engines[0].emit('first');
    engines[0].finish.complete();
    await waitFor(() => conversations.every((task) => !task.busy));
    expect(
        [for (final task in conversations) File(task.path!).readAsStringSync()],
        ['first', 'second', 'third']);
  });

  test('reopening processing conversation reuses state and prevents edits',
      () async {
    final task = tasks.open();
    await task.start();
    task.acceptPcm(Uint8List(1024));
    task.stop();
    final reopened = tasks.open(path: task.path);
    expect(identical(task, reopened), isTrue);
    await reopened.commitDocument(['must not overwrite']);
    expect(File(task.path!).readAsStringSync(), isEmpty);
    await expectLater(task.start(), throwsStateError);
    await waitFor(() => engines.single.flushes == 1);
    engines.single.finish.complete();
    await waitFor(() => !task.busy);
  });

  test(
      'resuming preserves old text, audio duration, and timestamps without replaying old PCM',
      () async {
    final store = TranscriptStore();
    final path = await store.saveLines(null, ['舊文字']);
    store.writeMeta(path, audioSeconds: 12, starts: [2]);
    File(TranscriptStore.audioPath(path)).writeAsBytesSync([1, 2]);
    File(TranscriptStore.pcmPath(path)).writeAsBytesSync(List.filled(2048, 0));
    final task = tasks.open(path: path);
    await task.start();
    task.acceptPcm(Uint8List(1024));
    task.stop();
    await waitFor(() => engines.single.flushes == 1);
    expect(engines.single.samplesFed, 12 * 16000 + 512);
    engines.single.emit('新文字', start: 12);
    engines.single.finish.complete();
    await waitFor(() => !task.busy);
    expect(store.readSync(path), '舊文字\n新文字');
    expect(store.readMeta(path).starts, [2.0, 12.0]);
    expect(store.readMeta(path).audioSeconds, closeTo(12.032, 0.000001));
    expect(File(TranscriptStore.pcmPath(path)).lengthSync(), 3072);
    expect(File(TranscriptStore.audioPath(path)).readAsBytesSync(), [1, 2]);
  });

  test('recognition and write failures retain audio and end processing state',
      () async {
    final task = tasks.open();
    await task.start();
    task.acceptPcm(Uint8List(1024));
    task.stop();
    await waitFor(() => engines.single.flushes == 1);
    engines.single.finish.completeError(StateError('recognition failed'));
    await waitFor(() => task.status == ConversationStatus.failed && !task.busy);
    expect(task.busy, isFalse);
    expect(File(TranscriptStore.pcmPath(task.path!)).lengthSync(), 1024);

    final second = tasks.open();
    await second.start();
    second.acceptPcm(Uint8List(1024));
    second.stop();
    await waitFor(() => engines[1].flushes == 1);
    File(second.path!).deleteSync();
    Directory(second.path!).createSync();
    engines[1].emit('cannot save');
    engines[1].finish.complete();
    await waitFor(
        () => second.status == ConversationStatus.failed && !second.busy);
    expect(second.busy, isFalse);
    expect(File(TranscriptStore.pcmPath(second.path!)).lengthSync(), 1024);
  });

  test('only the contiguous completed prefix is saved in transcript order',
      () async {
    final task = tasks.open();
    await task.start();
    task.stop();
    await waitFor(() => engines.single.flushes == 1);
    final first = FinalSegment(0, raw: 'first')..start = 1;
    engines.single.finals.add(first);
    engines.single.emit('second', index: 1, start: 2);
    await Future<void>.delayed(Duration.zero);
    expect(File(task.path!).readAsStringSync(), isEmpty);
    first.converted = true;
    engines.single.changed();
    engines.single.finish.complete();
    await waitFor(() => !task.busy);
    expect(File(task.path!).readAsStringSync(), 'first\nsecond');
    expect(TranscriptStore().readMeta(task.path!).starts, [1.0, 2.0]);
  });

  test('conversion failure falls back to raw text and marks it savable',
      () async {
    SharedPreferences.setMockInitialValues({});
    kSettings.chineseScript = 'simplified';
    addTearDown(() => kSettings.chineseScript = 'simplified');
    final engine = AsrService();
    addTearDown(engine.dispose);
    final segment = FinalSegment(0, raw: '简体');
    engine.finals.add(segment);
    await kSettings.setChineseScript('traditional');
    await waitFor(() => segment.converted);
    expect(segment.converted, isTrue);
    expect(segment.text, isNotEmpty);
  });

  test('model deletion is guarded for queued or running language fallbacks',
      () async {
    final task = tasks.open();
    await task.start();
    task.stop();
    expect(tasks.isModelInUse('paraformer-zh'), isTrue);
    await expectLater(settings.deleteDedicated(modelById('paraformer-zh')!),
        throwsStateError);
    await waitFor(() => engines.single.flushes == 1);
    engines.single.finish.complete();
    await waitFor(() => !task.busy);
    expect(tasks.isModelInUse('paraformer-zh'), isFalse);
  });

  test('queued conversations defer pass-2 while the microphone is recording',
      () async {
    // Fill both slots so the third stays queued (slot cap).
    final stopped = <ConversationTask>[];
    for (var i = 0; i < 2; i++) {
      final task = tasks.open();
      await task.start();
      task.acceptPcm(Uint8List(1024));
      task.stop();
      stopped.add(task);
    }
    settings.language = 'zh';
    final third = tasks.open();
    await third.start();
    third.acceptPcm(Uint8List(1024));
    third.stop();
    await waitFor(() => engines[0].flushes == 1 && engines[1].flushes == 1);
    expect(third.status, ConversationStatus.queued);

    // A new recording takes the next free slot; the queued task must wait
    // for the mic to stop instead of racing the recording for CPU.
    final rec = tasks.open();
    await rec.start();
    rec.acceptPcm(Uint8List(1024));
    engines[0].finish.complete();
    await waitFor(() => engines[3].initializations == 1);
    expect(third.status, ConversationStatus.queued);
    expect(engines[2].initializations, 0);

    rec.stop();
    engines[3].finish.complete();
    await waitFor(() => engines[2].flushes == 1);
    engines[2].emit('third', start: 0);
    engines[2].finish.complete();
    // Quiesce every task so the temp dir is unlocked at teardown.
    engines[1].finish.complete();
    await waitFor(() =>
        !third.busy && !rec.busy && stopped.every((task) => !task.busy));
    expect(File(third.path!).readAsStringSync(), 'third');
  });

  test('AsrService.dispose clears shared translations.onRemoteFallback', () {
    final tr = TranslationService();
    final service = AsrService(sessionWorker: true, translations: tr);
    expect(tr.onRemoteFallback, isNotNull);
    service.dispose();
    expect(tr.onRemoteFallback, isNull);
    // Calling after dispose must be a safe no-op.
    expect(
      () => tr.onRemoteFallback?.call(RemoteFallbackKind.translate),
      returnsNormally,
    );
  });

  test('stop waits for delayed translation and persists it to .trans',
      () async {
    final gate = Completer<String>();
    final tr = _DelayedTranslation(gate.future);
    final engine = FakeAsr(translations: tr);
    final localTasks =
        ConversationTasks(settings, createEngine: () => engine);
    addTearDown(localTasks.dispose);

    final task = localTasks.open();
    await task.start();
    await waitFor(() => engine.initializations == 1);
    task.stop();
    await waitFor(() => engine.flushes == 1);
    engine.emit('最後一句', start: 1.0);
    // Queue a delayed translation right before flush completes.
    final pendingTrans = tr.translate('最後一句', 'zh').then((out) {
      engine.finals.last.translation = out;
    });
    engine.finish.complete();
    // Give _run() a turn to reach translations.drained; task must still be busy.
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(task.busy, isTrue);

    gate.complete('last sentence');
    await pendingTrans;
    await waitFor(() => !task.busy);

    final saved = TranscriptStore().readTrans(task.path!);
    expect(saved.translations, ['last sentence']);
  });

  test('startup handshake ignores non-error messages and fails on isolate List error',
      () async {
    final service = AsrService(sessionWorker: true);
    addTearDown(service.dispose);

    final ready = Completer<void>();
    SendPort? captured;
    final port = ReceivePort();
    addTearDown(port.close);

    // Non-SendPort, non-List message before SendPort must not fail startup.
    service.handleStartupMessage('early-status', ready, (p) => captured = p);
    expect(ready.isCompleted, isFalse);

    service.handleStartupMessage(port.sendPort, ready, (p) => captured = p);
    await ready.future;
    expect(captured, port.sendPort);

    // Isolate.spawn onError delivers a List — startup must fail with StateError.
    final failed = Completer<void>();
    service.handleStartupMessage(
      ['boom', 'stack'],
      failed,
      (_) {},
    );
    await expectLater(failed.future, throwsStateError);
  });

  test('draft download completion hot-swaps matching active session workers only',
      () {
    settings.language = 'zh';
    final zhTask = tasks.open();
    settings.language = 'en';
    final enTask = tasks.open();
    addTearDown(() {
      zhTask.detach();
      enTask.detach();
    });
    settings.onDraftReady?.call('zh');
    expect(engines[0].draftRefreshes, 1);
    expect(engines[1].draftRefreshes, 0);
  });

  test('sessionWorker language switch delegates draft download to settings',
      () async {
    final requested = <String>[];
    final task = tasks.open();
    addTearDown(task.detach);
    engines.single.onDraftNeeded = (lang) async {
      requested.add(lang);
    };
    await engines.single.setSessionLanguage('en');
    expect(requested, ['en']);
  });

  test('ensureDraftReady throws when modelsDir is unavailable (blocks recording)',
      () async {
    final bareSettings = _NoModelsDirSettings();
    final bareTasks = ConversationTasks(bareSettings, createEngine: FakeAsr.new);
    addTearDown(() {
      bareTasks.dispose();
      bareSettings.dispose();
    });
    final task = bareTasks.open();
    addTearDown(task.detach);
    await expectLater(task.ensureDraftReady(), throwsStateError);
  });

  test('preload initializes new conversation and detach releases if never recorded',
      () async {
    final tmp = Directory.systemTemp.createTempSync('voloc-preload-');
    addTearDown(() => tmp.deleteSync(recursive: true));
    settings.modelsDir = tmp.path;
    await kSettings.setRemoteConfig(const RemoteConfig(
        enabled: true, host: '192.168.1.10', port: 8766, token: 'tok'));
    addTearDown(() => kSettings.setRemoteConfig(const RemoteConfig()));

    final task = tasks.open();
    await task.preload();
    expect(engines.single.initializations, 1);
    task.detach();
    expect(engines.single.releases, greaterThanOrEqualTo(1));
  });

  test('live recording drains VAD only (waitAsr=false) and post-stop replay waits for ASR',
      () async {
    final task = tasks.open();
    await task.start();
    task.acceptPcm(Uint8List(1024));
    await waitFor(() => engines.single.drainWaitAsr.isNotEmpty);
    expect(engines.single.drainWaitAsr.first, isFalse);

    // Write another chunk right before stopping so post-stop replay hits drain.
    task.acceptPcm(Uint8List(1024));
    task.stop();
    await waitFor(() => engines.single.flushes == 1);
    engines.single.finish.complete();
    await waitFor(() => !task.busy);
    task.detach();
  });
}

class _NoModelsDirSettings extends AsrService {
  @override
  Future<void> ensureModelsDir() async {}
}

class _DelayedTranslation extends TranslationService {
  final Future<String> reply;
  _DelayedTranslation(this.reply);

  Future<void> _q = Future.value();
  int _count = 0;

  @override
  Future<String> translate(String text, String language) {
    var out = '';
    _count++;
    _q = _q.then((_) async {
      try {
        out = await reply;
      } finally {
        _count--;
      }
    });
    return _q.then((_) => out);
  }

  @override
  Future<void> get drained => _count == 0 ? Future.value() : _q.then((_) {});
}
