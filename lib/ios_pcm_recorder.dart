import 'dart:async';
import 'package:flutter/services.dart';

/// One native capture path for raw and voice-processing experiments.
class IosPcmRecorder {
  static const _control = MethodChannel('voloc/voice_capture');
  static const _events = EventChannel('voloc/voice_capture/pcm');
  StreamSubscription<dynamic>? _subscription;
  Completer<void>? _ended;

  Future<Stream<Uint8List>> start({required bool voiceProcessing}) async {
    final ready = Completer<void>();
    final output = StreamController<Uint8List>();
    _ended = Completer<void>();
    _subscription = _events.receiveBroadcastStream({
      'voiceProcessing': voiceProcessing,
    }).listen((event) {
      if (event is Map && event['ready'] == true) {
        if (!ready.isCompleted) ready.complete();
      } else if (event is Uint8List) {
        output.add(event);
      }
    }, onError: (Object error, StackTrace stack) {
      if (!ready.isCompleted) {
        ready.completeError(error, stack);
      } else {
        output.addError(error, stack);
      }
    }, onDone: () async {
      if (!ready.isCompleted) ready.completeError(StateError('Capture ended before ready'));
      await output.close();
      if (!_ended!.isCompleted) _ended!.complete();
    });
    try {
      await ready.future;
      return output.stream;
    } catch (_) {
      await _subscription?.cancel();
      _subscription = null;
      rethrow;
    }
  }

  Future<void> stop() async {
    if (_subscription == null) return;
    try {
      await _control.invokeMethod<void>('stop');
      await _ended?.future;
    } finally {
      await _subscription?.cancel();
      _subscription = null;
    }
  }
}
