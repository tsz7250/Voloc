// ignore_for_file: avoid_print
// 本機 ASR 測試腳本（不進 app）。
//
// 用法（repo 根目錄執行）：
//   dart run scripts/transcribe.dart <wav> [--lang auto|zh|en|ja|ko|yue]
//                                        [--model <dir> --kind sensevoice|paraformer|fireRedAsr|whisper|transducer|wenet-ctc|moonshine2|cohere]
//                                        [--tokens <path>]
//                                        [--punct <model.onnx>]
//                                        [--dpdfnet <models-directory>] (pass 2 only, 12 dB)
//                                        [--out <path>]
//
// <wav> 需為 16kHz 單聲道 PCM WAV；其他取樣率會印警告。
// 預設用 assets/models/sensevoice（與 app 內建相同）。
// 印出轉錄文字與 RTF（解碼時間 / 音長），RTF < 1 即表示即時跟得上。
//
// 注意：必須用 dart run（會帶入 DLL 搜尋路徑時請先把
// sherpa-onnx-c-api.dll 等所在目錄加入 PATH）。

import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';
import 'package:path/path.dart' as p;
import 'package:sherpa_onnx/sherpa_onnx.dart' as sherpa_onnx;
import 'package:voloc/asr_core.dart';

Future<void> main(List<String> args) async {
  // Windows: System32 ships an old onnxruntime (1.17) that shadows ours.
  // Preload ours by full path so the loader binds the dependency to it.
  final ort = Platform.environment['SHERPA_ORT_DLL'];
  if (ort != null && Platform.isWindows) {
    DynamicLibrary.open(ort);
  }
  await sherpa_onnx.initBindingsAsync();

  String? wavPath;
  var lang = 'auto';
  String? modelDir;
  var kind = 'sensevoice';
  var useVad = false;
  var mergeShort = false;
  String? tokens;
  String? punctPath;
  String? dpdfnetDir;
  String? dumpDenoisedWav;
  String? outPath;

  for (var i = 0; i < args.length; i++) {
    switch (args[i]) {
      case '--lang':
        lang = args[++i];
      case '--model':
        modelDir = args[++i];
      case '--kind':
        kind = args[++i];
      case '--vad':
        useVad = true;
      case '--merge-short':
        mergeShort = true;
      case '--tokens':
        tokens = args[++i];
      case '--punct':
        punctPath = args[++i];
      case '--dpdfnet':
        dpdfnetDir = args[++i];
      case '--dump-denoised-wav':
        dumpDenoisedWav = args[++i];
      case '--out':
        outPath = args[++i];
      default:
        wavPath = args[i];
    }
  }
  if (wavPath == null) {
    stderr.writeln('usage: dart run scripts/transcribe.dart <wav> [options]');
    exit(2);
  }
  if (kind == 'cohere' && lang == 'auto') {
    stderr.writeln('cohere 需要 --lang（14 語言代碼之一，不支援 auto，也不支援 yue）');
    exit(2);
  }
  final wave = sherpa_onnx.readWave(wavPath);
  final duration = wave.samples.length / wave.sampleRate;
  if (wave.sampleRate != 16000 || wave.samples.isEmpty) {
    throw ArgumentError('Evaluation requires nonempty 16 kHz PCM WAV');
  }
  if (wave.sampleRate != 16000) {
    stderr.writeln('警告: 取樣率 ${wave.sampleRate} Hz（非 16000），結果會不正確，'
        '請先轉檔成 16kHz 單聲道 WAV');
  }
  stderr.writeln(
      '音檔: $wavPath  ${duration.toStringAsFixed(1)}s  ${wave.sampleRate}Hz');

  final inputSamples = wave.samples;
  final inputRate = wave.sampleRate;
  var denoiseSecs = 0.0;

  final sw = Stopwatch()..start();
  sherpa_onnx.OfflineRecognizer? recognizer;
  var loadSecs = 0.0;
  if (dumpDenoisedWav == null) {
    final cfg = modelDir == null
        ? _senseVoiceConfig('assets/models', lang)
        : _dedicatedConfig(
            modelDir, kind, tokens ?? p.join(modelDir, 'tokens.txt'), lang);
    recognizer = sherpa_onnx.OfflineRecognizer(cfg);
    loadSecs = sw.elapsedMilliseconds / 1000;
  }
  sw.reset();

  sherpa_onnx.OfflinePunctuation? punct;
  if (punctPath != null) {
    punct = punctuationAt(punctPath);
    if (punct == null) stderr.writeln('警告: 找不到標點模型 $punctPath');
  }

  String addPunct(String t) {
    if (punct == null || t.isEmpty) return t;
    try {
      return punct.addPunct(t);
    } catch (_) {
      return t;
    }
  }

  final denoiseLoadWatch = Stopwatch()..start();
  final finalDenoiser = dpdfnetDir == null ? null :
      sherpa_onnx.OfflineSpeechDenoiser(dpdfnetConfig(dpdfnetDir));
  final denoiseLoadSecs = denoiseLoadWatch.elapsedMicroseconds / 1e6;
  var maxDenoiseSecs = 0.0;
  var decodeSecs = 0.0;
  final dumpedSamples = dumpDenoisedWav == null ? null : <double>[];
  String decodePiece(Float32List piece) {
    var samples = piece;
    if (finalDenoiser != null) {
      final timer = Stopwatch()..start();
      // Evaluation must fail rather than accidentally score a raw fallback.
      samples = enhanceFinalSegment(piece, 16000,
          (padded) => finalDenoiser.run(samples: padded, sampleRate: 16000),
          (error) => throw StateError('DPDFNet evaluation failed: $error'));
      final elapsed = timer.elapsedMicroseconds / 1e6;
      denoiseSecs += elapsed;
      if (elapsed > maxDenoiseSecs) maxDenoiseSecs = elapsed;
    }
    if (dumpedSamples != null) {
      dumpedSamples.addAll(samples);
      dumpedSamples.addAll(List<double>.filled(3200, 0.0)); // 0.2s pause
      return '';
    }
    final timer = Stopwatch()..start();
    final stream = recognizer!.createStream();
    try {
      stream.acceptWaveform(samples: samples, sampleRate: 16000);
      recognizer.decode(stream);
      return addPunct(recognizer.getResult(stream).text.trim());
    } finally {
      stream.free();
      decodeSecs += timer.elapsedMicroseconds / 1e6;
    }
  }
  sw.reset();

  var text = '';
  var segments = 0;
  var speechSecs = 0.0;
  if (useVad) {
    // 長音檔：Silero VAD 切段後逐段解碼（模擬 app 的 Pass 2 流程）。
    // VAD 不會自動重取樣 — offline stream 會，VAD 不會。
    var samples = inputSamples;
    if (inputRate != 16000) {
      stderr.writeln(
          'resample: rate=$inputRate len=${samples.length}');
      final ratio = inputRate / 16000;
      final n = (samples.length / ratio).floor();
      final out = Float32List(n);
      for (var i = 0; i < n; i++) {
        final pos = i * ratio;
        final i0 = pos.floor();
        final frac = pos - i0;
        final a = samples[i0];
        final b = i0 + 1 < samples.length ? samples[i0 + 1] : a;
        out[i] = a + (b - a) * frac;
      }
      samples = out;
      // shortcut: 線性內插無低通，48k→16k 有輕微混疊；正式用途請用 ffmpeg 轉檔
    }
    final vad = sherpa_onnx.VoiceActivityDetector(
      config: vadConfig('assets/models'),
      bufferSizeInSeconds: 120,
    );
    final parts = StringBuffer();
    void decodeSegment(Float32List samples) {
      final cuts = splitLongSegment(samples);
      final bounds =
          cuts.isEmpty ? [samples.length] : [...cuts, samples.length];
      var from = 0;
      final segText = StringBuffer();
      for (final to in bounds) {
        final piece = Float32List.sublistView(samples, from, to);
        from = to;
        segments++;
        speechSecs += piece.length / 16000;
        final t = decodePiece(piece);
        if (t.isNotEmpty) {
          if (segText.isNotEmpty) segText.write(' ');
          segText.write(t);
        }
      }
      if (segText.isNotEmpty) parts.writeln(segText);
    }

    // Cohere Nano 這類模型在 <4s 短片段上會漏內容（官方建議合併短段）—
    // 預設不合併（與 app 行為相同），--merge-short 時合併相鄰 VAD 段。
    final pending = <double>[];
    void drain() {
      while (!vad.isEmpty()) {
        final seg = vad.front();
        vad.pop();
        if (mergeShort) {
          pending.addAll(seg.samples);
          if (pending.length >= 4 * 16000) {
            final merged = Float32List.fromList(pending);
            pending.clear();
            decodeSegment(merged);
          }
        } else {
          decodeSegment(seg.samples);
        }
      }
    }

    // 餵 512 樣本視窗 — 與 app 相同。sherpa VAD 對大塊 acceptWaveform
    // 行為不定（實測 30s 大塊會漏偵測），官方亦警告 silero 以 512 視窗訓練。
    const chunk = 512;
    var openSamples = 0;
    for (var off = 0; off < samples.length; off += chunk) {
      final end =
          off + chunk > samples.length ? samples.length : off + chunk;
      final frame = Float32List(chunk)..setRange(0, end - off, samples, off);
      vad.acceptWaveform(frame);
      if (vad.isDetected()) {
        openSamples += chunk;
        var energy = 0.0;
        for (final value in frame) { energy += value * value; }
        if (openSamples >= 35 * 16000 ||
            (openSamples >= kMaxSegmentSeconds * 16000 && energy / chunk < 0.0001)) {
          vad.flush();
          openSamples = 0;
        }
      } else {
        openSamples = 0;
      }
      drain();
    }
    vad.flush();
    drain();
    if (mergeShort && pending.isNotEmpty) {
      decodeSegment(Float32List.fromList(pending));
    }
    vad.free();
    text = parts.toString().trim();
  } else {
    text = decodePiece(inputSamples);
  }
  recognizer?.free();
  punct?.free();
  finalDenoiser?.free();
  if (dumpDenoisedWav != null && dumpedSamples != null) {
    sherpa_onnx.writeWave(
      filename: dumpDenoisedWav,
      samples: Float32List.fromList(dumpedSamples),
      sampleRate: 16000,
    );
    stderr.writeln('已寫降噪 WAV: $dumpDenoisedWav (${(dumpedSamples.length / 16000).toStringAsFixed(1)}s)');
  }

  final totalSecs = sw.elapsedMicroseconds / 1e6 + denoiseSecs;
  final rtf = duration == 0 ? 0.0 : totalSecs / duration;
  print('── 轉錄結果 ──');
  print(text);
  print('── 效能 ──');
  if (useVad) {
    print('VAD 切出 $segments 段，語音共 ${speechSecs.toStringAsFixed(1)}s');
  }
  print('模型載入 ${loadSecs.toStringAsFixed(2)}s／'
      '降噪 ${denoiseSecs.toStringAsFixed(2)}s／解碼 ${decodeSecs.toStringAsFixed(2)}s／'
      '音長 ${duration.toStringAsFixed(1)}s／'
      'RTF ${rtf.toStringAsFixed(2)}${rtf < 1 ? '（即時跟得上）' : '（落後）'}');
  // 純 ASCII 效能行 — 給驅動腳本抽數值用(中文行過 console 編碼會失真)。
  print('PERF load=${loadSecs.toStringAsFixed(2)}s denoise=${denoiseSecs.toStringAsFixed(2)}s '
      'decode=${decodeSecs.toStringAsFixed(2)}s total=${totalSecs.toStringAsFixed(2)}s '
      'audio=${duration.toStringAsFixed(1)}s rtf=${rtf.toStringAsFixed(3)} '
      'denoise_rtf=${(denoiseSecs / duration).toStringAsFixed(4)} '
      'decode_rtf=${(decodeSecs / duration).toStringAsFixed(4)} '
      'max_denoise=${maxDenoiseSecs.toStringAsFixed(4)} '
      'denoise_load=${denoiseLoadSecs.toStringAsFixed(4)}');
  if (outPath != null) {
    File(outPath).writeAsStringSync(text);
    stderr.writeln('已寫 $outPath');
  }
}

sherpa_onnx.OfflineRecognizerConfig _senseVoiceConfig(
    String modelsRoot, String language) {
  final dir = p.join(modelsRoot, 'sensevoice');
  return sherpa_onnx.OfflineRecognizerConfig(
    model: sherpa_onnx.OfflineModelConfig(
      senseVoice: sherpa_onnx.OfflineSenseVoiceModelConfig(
        model: p.join(dir, 'model.int8.onnx'),
        language: language,
        useInverseTextNormalization: true,
      ),
      tokens: p.join(dir, 'tokens.txt'),
      numThreads: 2,
    ),
  );
}

sherpa_onnx.OfflineRecognizerConfig _dedicatedConfig(
    String dir, String kind, String tokensPath, String lang) {
  switch (kind) {
    case 'fireRedAsr':
      return sherpa_onnx.OfflineRecognizerConfig(
        model: sherpa_onnx.OfflineModelConfig(
          fireRedAsr: sherpa_onnx.OfflineFireRedAsrModelConfig(
            encoder: p.join(dir, 'encoder.int8.onnx'),
            decoder: p.join(dir, 'decoder.int8.onnx'),
          ),
          tokens: tokensPath,
          numThreads: 2,
        ),
      );
    case 'sensevoice': // 粵語強化版（解碼語言 auto）
      return sherpa_onnx.OfflineRecognizerConfig(
        model: sherpa_onnx.OfflineModelConfig(
          senseVoice: sherpa_onnx.OfflineSenseVoiceModelConfig(
            model: p.join(dir, 'model.int8.onnx'),
            language: 'auto',
            useInverseTextNormalization: true,
          ),
          tokens: tokensPath,
          numThreads: 2,
        ),
      );
    default:
      // 其餘 kind 與 app 共用組態（asr_core.dart）。
      try {
        return offlineConfigFor(kind, dir, tokens: tokensPath, language: lang);
      } on UnsupportedError {
        stderr.writeln('未知 kind: $kind');
        exit(2);
      }
  }
}
