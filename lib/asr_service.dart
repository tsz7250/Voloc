import 'dart:async';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:sherpa_onnx/sherpa_onnx.dart' as sherpa_onnx;

import 'asr_models.dart';

/// Two-pass ASR engine.
///
/// Pass 1 (draft): streaming zipformer runs on the VAD isolate — emits live,
/// unpunctuated text while the user speaks.
/// Pass 2 (final): on each VAD segment end, the segment's audio goes to the
/// ASR isolate, SenseVoice re-transcribes it (accurate + punctuation) and the
/// UI replaces that segment's draft.
///
/// Message flow (mirrors the sherpa-onnx flutter example):
///   UI -> VAD isolate:            _AudioChunk
///   VAD isolate -> UI:            _DraftText / _SpeechState / _SegmentDetected
///   VAD isolate -> ASR isolate:   _AsrSegmentRequest
///   ASR isolate -> UI:            _SegmentFound
enum EngineState { uninitialized, initializing, ready, error }

class FinalSegment {
  final int index;
  String text;
  FinalSegment(this.index, {this.text = ''});
}

class AsrService extends ChangeNotifier {
  EngineState state = EngineState.uninitialized;
  String? error;
  final List<FinalSegment> finals = [];
  String draft = '';
  bool isSpeech = false;
  // Segment indices are monotonic across sessions; on reset we drop results
  // still in flight from before the reset.
  int _maxIndex = -1;
  int _resetBarrier = -1;

  Isolate? _vadIsolate;
  Isolate? _asrIsolate;
  SendPort? _vadSendPort;
  ReceivePort? _vadReceivePort;
  ReceivePort? _asrReceivePort;

  Future<void> init() async {
    if (state != EngineState.uninitialized) return;
    state = EngineState.initializing;
    notifyListeners();
    try {
      final modelsDir = await prepareModels();

      _asrReceivePort = ReceivePort();
      _vadReceivePort = ReceivePort();
      _asrIsolate = await Isolate.spawn(
        _asrIsolateEntry,
        _AsrInitRequest(
          readyPort: _asrReceivePort!.sendPort,
          resultPort: _vadReceivePort!.sendPort,
          modelsDir: modelsDir,
        ),
      );
      final asrSegmentPort = await _asrReceivePort!.first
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
          asrSegmentPort: asrSegmentPort,
          uiSendPort: _vadReceivePort!.sendPort,
          modelsDir: modelsDir,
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
      draft = message.text;
    } else if (message is _SpeechState) {
      isSpeech = message.isSpeech;
    } else if (message is _SegmentDetected) {
      // Placeholder so the UI shows pending text while SenseVoice decodes.
      if (message.index <= _resetBarrier) return;
      if (message.index > _maxIndex) _maxIndex = message.index;
      finals.add(FinalSegment(message.index));
      draft = '';
    } else if (message is _SegmentFound) {
      // A segment still decoding from before the last reset — drop it.
      if (message.index <= _resetBarrier) return;
      if (message.text.isEmpty) {
        // No usable speech in the segment — drop its placeholder.
        finals.removeWhere((s) => s.index == message.index);
      } else {
        finals
            .firstWhere((s) => s.index == message.index, orElse: () {
          final s = FinalSegment(message.index);
          finals.add(s);
          return s;
        })
            .text = message.text;
      }
    } else if (message is _ResetDone) {
      _resetBarrier = _maxIndex;
      finals.clear();
      draft = '';
    } else {
      return;
    }
    notifyListeners();
  }

  void acceptWaveform(Float32List samples) {
    if (state != EngineState.ready) return;
    _vadSendPort?.send(_AudioChunk(samples));
  }

  /// Clear transcript state for a fresh session; isolates stay alive.
  void reset() {
    _vadSendPort?.send(_Reset());
  }

  /// Emit any open speech segment (call when recording stops).
  void flush() {
    _vadSendPort?.send(_Flush());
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
  const _VadInitRequest(
      {required this.asrSegmentPort,
      required this.uiSendPort,
      required this.modelsDir});
}

class _AsrInitRequest {
  final SendPort readyPort;
  final SendPort resultPort;
  final String modelsDir;
  const _AsrInitRequest(
      {required this.readyPort,
      required this.resultPort,
      required this.modelsDir});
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

  final receivePort = ReceivePort();
  req.uiSendPort.send(receivePort.sendPort);

  var segmentIndex = 0;
  var lastDraftSent = '';

  void drainSegments() {
    while (!vad.isEmpty()) {
      final segSamples = vad.front().samples;
      final idx = segmentIndex++;
      req.uiSendPort.send(_SegmentDetected(idx));
      req.asrSegmentPort.send(_AsrSegmentRequest(
        index: idx,
        samples: segSamples,
        sampleRate: 16000,
      ));
      vad.pop();
      // Draft belongs to the finished segment — start fresh.
      draftRecognizer.reset(draftStream);
      lastDraftSent = '';
      req.uiSendPort.send(_DraftText(''));
    }
  }

  receivePort.listen((message) {
    try {
      if (message is _Reset) {        vad.reset();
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
      if (message is! _AudioChunk) return;

      final samples = message.samples;

      vad.acceptWaveform(samples);

      // Pass 1: update the live draft.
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

      // VAD: emit completed speech segments to pass 2.
      req.uiSendPort.send(_SpeechState(vad.isDetected()));
      drainSegments();
    } catch (e, st) {
      debugPrint('VAD isolate error: $e\n$st');
    }
  });
}

// ── ASR isolate: SenseVoice final pass ──

Future<void> _asrIsolateEntry(_AsrInitRequest req) async {
  await sherpa_onnx.initBindingsAsync();

  final recognizer = sherpa_onnx.OfflineRecognizer(finalConfig(req.modelsDir));
  final receivePort = ReceivePort();
  req.readyPort.send(receivePort.sendPort);

  receivePort.listen((message) {
    if (message is! _AsrSegmentRequest) return;
    try {
      final stream = recognizer.createStream();
      stream.acceptWaveform(
          samples: message.samples, sampleRate: message.sampleRate);
      recognizer.decode(stream);
      final text = recognizer.getResult(stream).text;
      stream.free();
      req.resultPort.send(_SegmentFound(message.index, text));
    } catch (e, st) {
      debugPrint('ASR isolate error: $e\n$st');
    }
  });
}
