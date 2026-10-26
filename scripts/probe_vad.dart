// ignore_for_file: avoid_print
// VAD 切段行為探針：餵整個 wav，回報段數與各段長度分佈。
// 用法: dart run scripts/probe_vad.dart <wav> [threshold] [--split]
// --split 模擬 app 端的長段硬切（鏡像 asr_service.dart splitLongSegment）。
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';
import 'package:path/path.dart' as p;
import 'package:sherpa_onnx/sherpa_onnx.dart' as sherpa_onnx;

// 鏡像 lib/asr_service.dart splitLongSegment — dart run 無法 import flutter 套件。
List<int> mirrorSplit(Float32List samples,
    {int sampleRate = 16000, int maxSeconds = 30, int searchSeconds = 2, int windowMs = 150}) {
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
    var bestCut = deadline;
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
  if (cuts.isNotEmpty && samples.length - cuts.last < sampleRate) {
    cuts.removeLast();
  }
  return cuts;
}

Future<void> main(List<String> args) async {
  if (Platform.isWindows) {
    final ort = Platform.environment['SHERPA_ORT_DLL'];
    if (ort != null) DynamicLibrary.open(ort);
  }
  await sherpa_onnx.initBindingsAsync();

  String? wavPath;
  var threshold = 0.1;
  var useSplit = false;
  for (final a in args) {
    if (a == '--split') {
      useSplit = true;
    } else if (double.tryParse(a) != null) {
      threshold = double.parse(a);
    } else {
      wavPath = a;
    }
  }
  if (wavPath == null) exit(2);

  final wave = sherpa_onnx.readWave(wavPath);

  // 重取樣到 16k（VAD 不自動重取樣）
  var samples = wave.samples;
  if (wave.sampleRate != 16000) {
    final ratio = wave.sampleRate / 16000;
    final n = (samples.length / ratio).floor();
    final out = Float32List(n);
    for (var i = 0; i < n; i++) {
      final pos = i * ratio;
      final i0 = pos.floor();
      final a = samples[i0];
      final b = i0 + 1 < samples.length ? samples[i0 + 1] : a;
      out[i] = a + (b - a) * (pos - i0);
    }
    samples = out;
  }

  final vad = sherpa_onnx.VoiceActivityDetector(
    config: sherpa_onnx.VadModelConfig(
      sileroVad: sherpa_onnx.SileroVadModelConfig(
        model: p.join('assets/models', 'silero_vad.onnx'),
        threshold: threshold,
        minSilenceDuration: 0.5,
        minSpeechDuration: 0.25,
        maxSpeechDuration: 5.0,
      ),
      sampleRate: 16000,
      numThreads: 1,
      debug: false,
    ),
    bufferSizeInSeconds: 120,
  );

  var segments = 0;
  var speechSecs = 0.0;
  var maxSeg = 0.0;
  void drain() {
    while (!vad.isEmpty()) {
      final seg = vad.front();
      vad.pop();
      final cuts = useSplit ? mirrorSplit(seg.samples) : const <int>[];
      final bounds = cuts.isEmpty
          ? [seg.samples.length]
          : [...cuts, seg.samples.length];
      var from = 0;
      for (final to in bounds) {
        segments++;
        final secs = (to - from) / 16000;
        speechSecs += secs;
        if (secs > maxSeg) maxSeg = secs;
        from = to;
      }
    }
  }

  // chunk = 0 → one big feed per 30s (old transcribe behavior); else windows.
  final chunk = Platform.environment['VAD_CHUNK'] != null
      ? int.parse(Platform.environment['VAD_CHUNK']!)
      : 512;
  for (var off = 0; off < samples.length; off += chunk) {
    final end =
        off + chunk > samples.length ? samples.length : off + chunk;
    vad.acceptWaveform(Float32List.sublistView(samples, off, end));
    drain();
  }
  vad.flush();
  drain();
  vad.free();

  print('threshold=$threshold  段數=$segments  語音=${speechSecs.toStringAsFixed(0)}s  '
      '最長段=${maxSeg.toStringAsFixed(1)}s');
}
