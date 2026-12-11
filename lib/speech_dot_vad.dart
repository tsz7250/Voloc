import 'dart:async';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:sherpa_onnx/sherpa_onnx.dart' as sherpa_onnx;

import 'asr_core.dart' show pcmWindows, vadConfig;

/// Instant red-dot speech feedback for the recording AppBar.
///
/// The recognition pipeline's speech state (`AsrService.isSpeech`) comes from
/// the VAD isolate behind draft decoding and the disk-backed reader, so it can
/// lag by seconds on long segments. This class runs a second, tiny Silero VAD
/// in its own isolate fed straight from the mic stream — same semantics, no
/// backlog. States are only emitted on change.
class SpeechDotVad {
  ReceivePort? _port;
  SendPort? _vadPort;
  final _speech = StreamController<bool>.broadcast();

  /// Speech state changes (true = VAD currently detects speech).
  Stream<bool> get speech => _speech.stream;

  /// Spawns the isolate and loads the VAD. Never throws — returns false when
  /// unavailable (no models dir, load failure), letting the caller fall back.
  Future<bool> start({String? modelsDir}) async {
    if (modelsDir == null || _port != null) return false;
    _port = ReceivePort();
    final ready = Completer<bool>();
    _port!.listen((message) {
      if (message is _DotReady) {
        _vadPort = message.port;
        if (!ready.isCompleted) ready.complete(true);
      } else if (message is bool) {
        // The controller may already be closed during teardown — late states
        // queued behind the shutdown are dropped.
        if (!_speech.isClosed) _speech.add(message);
      } else {
        // Uncaught isolate error (VAD load failure etc.), arrives as
        // [error, stack] on the onError port.
        if (!ready.isCompleted) ready.complete(false);
      }
    });
    try {
      await Isolate.spawn(
        _entry,
        _DotInit(_port!.sendPort, modelsDir),
        onError: _port!.sendPort,
      );
    } catch (e) {
      debugPrint('Speech dot isolate failed to spawn: $e');
      stop();
      return false;
    }
    final ok = await ready.future;
    if (!ok) {
      stop();
      return false;
    }
    return true;
  }

  /// Feed one mic chunk (16 kHz mono PCM16 little-endian).
  void acceptPcm(Uint8List data) => _vadPort?.send(data);

  /// Asks the isolate to free its VAD and exit; safe to call repeatedly.
  void stop() {
    _vadPort?.send(const _DotStop());
    _vadPort = null;
    // The port stays open so the shutdown is actually delivered — the
    // isolate frees its VAD and exits on its own; the port is reclaimed
    // with this object. Closing it here would drop the shutdown message
    // and leak the model instance.
    _port = null;
    if (!_speech.isClosed) _speech.close();
  }
}

class _DotInit {
  final SendPort ui;
  final String modelsDir;
  const _DotInit(this.ui, this.modelsDir);
}

class _DotReady {
  final SendPort port;
  const _DotReady(this.port);
}

class _DotStop {
  const _DotStop();
}

Future<void> _entry(_DotInit req) async {
  await sherpa_onnx.initBindingsAsync();
  final vad = sherpa_onnx.VoiceActivityDetector(
    config: vadConfig(req.modelsDir),
    // Small buffer suffices — the dot only reads isDetected(), never drains
    // segments (unlike the recognition VAD's 300 s buffer).
    bufferSizeInSeconds: 60,
  );
  final port = ReceivePort();
  req.ui.send(_DotReady(port.sendPort));

  final pending = <double>[];
  var lastDetected = false;
  port.listen((message) {
    if (message is! Uint8List) {
      vad.free();
      port.close();
      return;
    }
    for (final window in pcmWindows(message, pending)) {
      vad.acceptWaveform(window);
    }
    final detected = vad.isDetected();
    if (detected != lastDetected) {
      lastDetected = detected;
      req.ui.send(detected);
    }
  });
}
