import 'dart:async';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:voloc/ios_pcm_recorder.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const events = 'voloc/voice_capture/pcm';
  const codec = StandardMethodCodec();
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  Future<void> send(ByteData? data) async {
    final done = Completer<void>();
    messenger.handlePlatformMessage(events, data, (_) => done.complete());
    await done.future;
  }

  tearDown(() {
    messenger.setMockMethodCallHandler(const MethodChannel(events), null);
    messenger.setMockMethodCallHandler(const MethodChannel('voloc/voice_capture'), null);
  });

  test('waits for native readiness and retains final PCM before stop completes', () async {
    messenger.setMockMethodCallHandler(const MethodChannel(events), (call) async {
      if (call.method == 'listen') {
        expect(call.arguments['voiceProcessing'], true);
        scheduleMicrotask(() => send(codec.encodeSuccessEnvelope({'ready': true})));
      }
      return null;
    });
    messenger.setMockMethodCallHandler(const MethodChannel('voloc/voice_capture'), (call) async {
      await send(codec.encodeSuccessEnvelope(Uint8List.fromList([3, 4])));
      await send(null);
      return null;
    });
    final recorder = IosPcmRecorder();
    final bytes = <int>[];
    final input = await recorder.start(voiceProcessing: true);
    final subscription = input.listen(bytes.addAll);
    await send(codec.encodeSuccessEnvelope(Uint8List.fromList([1, 2])));
    await recorder.stop();
    await Future<void>.delayed(Duration.zero);
    expect(bytes, [1, 2, 3, 4]);
    await subscription.cancel();
    await recorder.stop();
  });

  test('native initialization error fails start instead of hanging', () async {
    messenger.setMockMethodCallHandler(const MethodChannel(events), (call) async {
      if (call.method == 'listen') {
        scheduleMicrotask(() => send(codec.encodeErrorEnvelope(code: 'capture', message: 'No mic')));
      }
      return null;
    });
    await expectLater(IosPcmRecorder().start(voiceProcessing: false), throwsA(isA<PlatformException>()));
  });

  test('route failure delivers buffered PCM, error and stream completion', () async {
    messenger.setMockMethodCallHandler(const MethodChannel(events), (call) async {
      if (call.method == 'listen') {
        scheduleMicrotask(() => send(codec.encodeSuccessEnvelope({'ready': true})));
      }
      return null;
    });
    messenger.setMockMethodCallHandler(const MethodChannel('voloc/voice_capture'), (_) async => null);
    final recorder = IosPcmRecorder();
    final stream = await recorder.start(voiceProcessing: false);
    final done = Completer<void>();
    final bytes = <int>[];
    final errors = <Object>[];
    stream.listen(bytes.addAll, onError: errors.add, onDone: done.complete);
    await send(codec.encodeSuccessEnvelope(Uint8List.fromList([5, 6])));
    await send(codec.encodeErrorEnvelope(code: 'capture', message: 'Route changed'));
    await send(null);
    await done.future;
    await recorder.stop();
    expect(bytes, [5, 6]);
    expect(errors.single, isA<PlatformException>());
  });
}
