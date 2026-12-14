// ignore_for_file: avoid_print
// 串流草稿（Pass 1）評測腳本（不進 app）。
//
// 用法（repo 根目錄執行）：
//   dart run scripts/probe_stream.dart <wav> --model <dir>
//        [--model-type zipformer|zipformer2] [--threads 2] [--out hyp.txt]
//
// <dir> 需含 encoder(.int8).onnx、decoder(.onnx)、joiner(.int8).onnx、tokens.txt。
// 餵音方式鏡像 lib/asr_service.dart 的草稿路徑：acceptWaveform →
// decode-while-ready → getResult，全程不重置（無 VAD 段界）。
// 印出轉錄文字與 RTF（解碼時間 / 音長）。
//
// 注意：先跑 buildDebugDllPath.ps1 之類把 sherpa-onnx-c-api.dll 目錄加入
// PATH，或設 SHERPA_ORT_DLL 指向 onnxruntime.dll 全路徑（詳 transcribe.dart）。

import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';
import 'package:path/path.dart' as p;
import 'package:sherpa_onnx/sherpa_onnx.dart' as sherpa_onnx;
import 'package:voloc/asr_core.dart';

Future<void> main(List<String> args) async {
  final ort = Platform.environment['SHERPA_ORT_DLL'];
  if (ort != null && Platform.isWindows) {
    DynamicLibrary.open(ort);
  }
  await sherpa_onnx.initBindingsAsync();

  String? wavPath;
  String? modelDir;
  var modelType = 'zipformer2';
  var threads = 2;
  var chunk = 16000;
  var blankPenalty = 0.0;
  var decoding = 'greedy_search';
  var kind = 'transducer'; // transducer | paraformer | wenet-ctc-redecode
  var useVad = false;
  var modelsDir = 'assets/models';
  String? outPath;

  for (var i = 0; i < args.length; i++) {
    switch (args[i]) {
      case '--model':
        modelDir = args[++i];
      case '--model-type':
        modelType = args[++i];
      case '--threads':
        threads = int.parse(args[++i]);
      case '--chunk':
        chunk = int.parse(args[++i]);
      case '--blank-penalty':
        blankPenalty = double.parse(args[++i]);
      case '--decoding':
        decoding = args[++i];
      case '--kind':
        kind = args[++i];
      case '--vad':
        useVad = true;
      case '--models-dir':
        modelsDir = args[++i];
      case '--out':
        outPath = args[++i];
      default:
        wavPath = args[i];
    }
  }
  if (wavPath == null || modelDir == null) {
    stderr.writeln(
        'usage: dart run scripts/probe_stream.dart <wav> --model <dir> '
        '[--model-type zipformer|zipformer2] [--threads N] [--out hyp.txt]');
    exit(2);
  }

  final wave = sherpa_onnx.readWave(wavPath);
  final duration = wave.samples.length / wave.sampleRate;
  stderr.writeln(
      '音檔: $wavPath  ${duration.toStringAsFixed(1)}s  ${wave.sampleRate}Hz  '
      'model=$modelDir type=$modelType threads=$threads');

  List<Float32List> extractVadPieces() {
    final vad = sherpa_onnx.VoiceActivityDetector(
        config: vadConfig(modelsDir), bufferSizeInSeconds: 30);
    final pieces = <Float32List>[];
    void drain() {
      while (!vad.isEmpty()) {
        final seg = vad.front().samples;
        vad.pop();
        if (seg.isEmpty) continue;
        final cuts = splitLongSegment(seg);
        if (cuts.isEmpty) {
          pieces.add(seg);
        } else {
          var prev = 0;
          for (final cut in cuts) {
            pieces.add(Float32List.sublistView(seg, prev, cut));
            prev = cut;
          }
          pieces.add(Float32List.sublistView(seg, prev));
        }
      }
    }
    const win = 512;
    for (var off = 0; off < wave.samples.length; off += win) {
      final end = off + win > wave.samples.length ? wave.samples.length : off + win;
      vad.acceptWaveform(Float32List.sublistView(wave.samples, off, end));
      drain();
    }
    vad.flush();
    drain();
    vad.free();
    return pieces;
  }

  double loadSecs;
  double decodeSecs;
  String text;

  if (kind == 'wenet-ctc-redecode') {
    final sw = Stopwatch()..start();
    final offCfg = sherpa_onnx.OfflineRecognizerConfig(
      model: sherpa_onnx.OfflineModelConfig(
        wenetCtc: sherpa_onnx.OfflineWenetCtcModelConfig(
          model: p.join(modelDir, 'model.int8.onnx'),
        ),
        tokens: p.join(modelDir, 'tokens.txt'),
        numThreads: threads,
      ),
    );
    final rec = sherpa_onnx.OfflineRecognizer(offCfg);
    loadSecs = sw.elapsedMilliseconds / 1000;
    sw.reset();

    final pieces = extractVadPieces();
    final parts = <String>[];
    for (final seg in pieces) {
      var lastWall = 0.0;
      var sinceLast = 0.0;
      var lastText = '';
      for (var off = 0; off < seg.length; off += chunk) {
        final end = off + chunk > seg.length ? seg.length : off + chunk;
        sinceLast += (end - off) / wave.sampleRate;
        final prefixSecs = end / wave.sampleRate;
        if (!draftRedecodeDue(sinceLast, lastWall, prefixSecs)) continue;
        final t = Stopwatch()..start();
        final s = rec.createStream();
        s.acceptWaveform(
            samples: Float32List.sublistView(seg, 0, end),
            sampleRate: wave.sampleRate);
        rec.decode(s);
        lastText = rec.getResult(s).text.trim();
        s.free();
        lastWall = t.elapsedMicroseconds / 1e6;
        sinceLast = 0.0;
      }
      if (lastText.isNotEmpty) parts.add(lastText);
    }
    rec.free();
    decodeSecs = sw.elapsedMilliseconds / 1000;
    text = parts.join(' ');
  } else {
    final transducer = sherpa_onnx.OnlineTransducerModelConfig(
      encoder: p.join(modelDir, 'encoder.int8.onnx'),
      decoder: p.join(modelDir, 'decoder.onnx'),
      joiner: p.join(modelDir, 'joiner.int8.onnx'),
    );
    final paraformer = sherpa_onnx.OnlineParaformerModelConfig(
      encoder: p.join(modelDir, 'encoder.int8.onnx'),
      decoder: p.join(modelDir, 'decoder.int8.onnx'),
    );
    final cfg = sherpa_onnx.OnlineRecognizerConfig(
      model: sherpa_onnx.OnlineModelConfig(
        transducer: kind == 'transducer'
            ? transducer
            : const sherpa_onnx.OnlineTransducerModelConfig(),
        paraformer: kind == 'paraformer'
            ? paraformer
            : const sherpa_onnx.OnlineParaformerModelConfig(),
        tokens: p.join(modelDir, 'tokens.txt'),
        modelType: kind == 'transducer' ? modelType : '',
        numThreads: threads,
      ),
      enableEndpoint: false,
      blankPenalty: blankPenalty,
      decodingMethod: decoding,
    );

    final sw = Stopwatch()..start();
    final recognizer = sherpa_onnx.OnlineRecognizer(cfg);
    loadSecs = sw.elapsedMilliseconds / 1000;
    sw.reset();

    final stream = recognizer.createStream();
    if (useVad) {
      final tailZeros = Float32List(kDraftTailSamples);
      final pieces = extractVadPieces();
      final parts = <String>[];
      for (final seg in pieces) {
        for (var off = 0; off < seg.length; off += chunk) {
          final end = off + chunk > seg.length ? seg.length : off + chunk;
          stream.acceptWaveform(
              samples: Float32List.fromList(seg.sublist(off, end)),
              sampleRate: wave.sampleRate);
          while (recognizer.isReady(stream)) {
            recognizer.decode(stream);
          }
        }
        stream.acceptWaveform(samples: tailZeros, sampleRate: wave.sampleRate);
        while (recognizer.isReady(stream)) {
          recognizer.decode(stream);
        }
        final segText = recognizer.getResult(stream).text.trim();
        if (segText.isNotEmpty) parts.add(segText);
        recognizer.reset(stream);
      }
      text = parts.join(' ');
    } else {
      for (var off = 0; off < wave.samples.length; off += chunk) {
        final end =
            off + chunk > wave.samples.length ? wave.samples.length : off + chunk;
        stream.acceptWaveform(
            samples: Float32List.fromList(
                wave.samples.sublist(off, end)),
            sampleRate: wave.sampleRate);
        while (recognizer.isReady(stream)) {
          recognizer.decode(stream);
        }
      }
      stream.inputFinished();
      while (recognizer.isReady(stream)) {
        recognizer.decode(stream);
      }
      text = recognizer.getResult(stream).text.trim();
    }
    stream.free();
    recognizer.free();
    decodeSecs = sw.elapsedMilliseconds / 1000;
  }

  final rtf = duration == 0 ? 0.0 : decodeSecs / duration;
  print('── 轉錄結果 ──');
  print(text);
  print('── 效能 ──');
  print('模型載入 ${loadSecs.toStringAsFixed(2)}s／'
      '解碼 ${decodeSecs.toStringAsFixed(2)}s／'
      '音長 ${duration.toStringAsFixed(1)}s／'
      'RTF ${rtf.toStringAsFixed(2)}${rtf < 1 ? '（即時跟得上）' : '（落後）'}');
  // 純 ASCII 效能行 — 給驅動腳本抽數值用(中文行過 console 編碼會失真)。
  print('PERF load=${loadSecs.toStringAsFixed(2)}s decode=${decodeSecs.toStringAsFixed(2)}s '
      'audio=${duration.toStringAsFixed(1)}s rtf=${rtf.toStringAsFixed(3)}');
  if (outPath != null) {
    File(outPath).writeAsStringSync(text);
    stderr.writeln('已寫 $outPath');
  }
}
