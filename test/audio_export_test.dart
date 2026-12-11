import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:voloc/audio_export.dart';
import 'package:voloc/transcript_store.dart';

import 'path_provider_mock.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('voloc/audio_encoder');
  late List<String> calls;
  late File output;
  var failEncode = false;

  setUp(() {
    mockPathProvider();
    calls = [];
    failEncode = false;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      switch (call.method) {
        case 'begin':
          output = File(
              (call.arguments as Map<Object?, Object?>)['path']! as String);
          if (!output.existsSync()) output.createSync();
        case 'encode':
          if (failEncode) throw PlatformException(code: 'encode');
          expect(call.arguments, isA<Uint8List>());
          output.writeAsBytesSync(call.arguments! as Uint8List,
              mode: FileMode.append);
        case 'finish':
          break;
      }
      return null;
    });
    addTearDown(() => TestDefaultBinaryMessengerBinding
        .instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null));
  });

  test('legacy AAC export does not transcode', () async {
    final path = await TranscriptStore().saveLines(null, []);
    final legacy = File(TranscriptStore.audioPath(path))
      ..writeAsBytesSync([7, 8]);
    expect((await prepareAudioExport(path)).path, legacy.path);
    expect(calls, isEmpty);
  });

  test('PCM is encoded at export and appended after existing AAC', () async {
    final path = await TranscriptStore().saveLines(null, []);
    final legacy = File(TranscriptStore.audioPath(path))
      ..writeAsBytesSync([7, 8]);
    final pcm = File(TranscriptStore.pcmPath(path))
      ..writeAsBytesSync([1, 2, 3, 4]);
    expect(calls, isEmpty);
    final exported = await prepareAudioExport(path);
    expect(exported.readAsBytesSync(), [7, 8, 1, 2, 3, 4]);
    expect(calls, ['begin', 'encode', 'finish']);
    expect(legacy.readAsBytesSync(), [7, 8]);
    expect(pcm.readAsBytesSync(), [1, 2, 3, 4]);
  });

  test(
      'failed export removes partial output, retains source, and permits retry',
      () async {
    final path = await TranscriptStore().saveLines(null, []);
    final pcm = File(TranscriptStore.pcmPath(path))..writeAsBytesSync([1, 2]);
    failEncode = true;
    await expectLater(
        prepareAudioExport(path), throwsA(isA<PlatformException>()));
    expect(output.existsSync(), isFalse);
    expect(pcm.readAsBytesSync(), [1, 2]);
    expect(calls.last, 'finish');
    failEncode = false;
    expect((await prepareAudioExport(path)).readAsBytesSync(), [1, 2]);
  });

  test('no audio fails without invoking encoder', () async {
    final path = await TranscriptStore().saveLines(null, []);
    await expectLater(prepareAudioExport(path), throwsStateError);
    expect(calls, isEmpty);
  });

  test('a new export sweeps stale export temp dirs, keeps its own', () async {
    final tmp = await getTemporaryDirectory();
    final stale1 = Directory(p.join(tmp.path, 'audio-export-old1'))
      ..createSync();
    File(p.join(stale1.path, 'old.aac')).writeAsBytesSync([9]);
    Directory(p.join(tmp.path, 'audio-export-old2')).createSync();

    final path = await TranscriptStore().saveLines(null, []);
    File(TranscriptStore.pcmPath(path)).writeAsBytesSync([1, 2]);
    final exported = await prepareAudioExport(path);

    expect(stale1.existsSync(), isFalse);
    expect(Directory(p.join(tmp.path, 'audio-export-old2')).existsSync(),
        isFalse);
    expect(exported.existsSync(), isTrue);
    expect(exported.parent.path, contains('audio-export-'));
  });
}
