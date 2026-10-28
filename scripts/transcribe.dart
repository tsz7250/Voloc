// ignore_for_file: avoid_print
// 本機 ASR 測試腳本（不進 app）。
//
// 用法（repo 根目錄執行）：
//   dart run scripts/transcribe.dart <wav> [--lang auto|zh|en|ja|ko|yue]
//                                        [--model <dir> --kind sensevoice|paraformer|fireRedAsr|whisper|transducer|wenet-ctc|moonshine2]
//                                        [--tokens <path>]
//                                        [--punct <model.onnx>]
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
  String? tokens;
  String? punctPath;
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
      case '--tokens':
        tokens = args[++i];
      case '--punct':
        punctPath = args[++i];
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

  final wave = sherpa_onnx.readWave(wavPath);
  final duration = wave.samples.length / wave.sampleRate;
  if (wave.sampleRate != 16000) {
    stderr.writeln('警告: 取樣率 ${wave.sampleRate} Hz（非 16000），結果會不正確，'
        '請先轉檔成 16kHz 單聲道 WAV');
  }
  stderr.writeln(
      '音檔: $wavPath  ${duration.toStringAsFixed(1)}s  ${wave.sampleRate}Hz');

  final cfg = modelDir == null
      ? _senseVoiceConfig('assets/models', lang)
      : _dedicatedConfig(modelDir, kind, tokens ?? p.join(modelDir, 'tokens.txt'));

  final sw = Stopwatch()..start();
  final recognizer = sherpa_onnx.OfflineRecognizer(cfg);
  final loadSecs = sw.elapsedMilliseconds / 1000;
  sw.reset();

  sherpa_onnx.OfflinePunctuation? punct;
  if (punctPath != null) {
    punct = sherpa_onnx.OfflinePunctuation(
      config: sherpa_onnx.OfflinePunctuationConfig(
        model: sherpa_onnx.OfflinePunctuationModelConfig(
          ctTransformer: punctPath,
          numThreads: 1, // 鏡像 asr_models.dart createPunctuation
          debug: false,
        ),
      ),
    );
  }

  String addPunct(String t) {
    if (punct == null || t.isEmpty) return t;
    try {
      return punct.addPunct(t);
    } catch (_) {
      return t;
    }
  }

  var text = '';
  var segments = 0;
  var speechSecs = 0.0;
  if (useVad) {
    // 長音檔：Silero VAD 切段後逐段解碼（模擬 app 的 Pass 2 流程）。
    // VAD 不會自動重取樣 — offline stream 會，VAD 不會。
    var samples = wave.samples;
    if (wave.sampleRate != 16000) {
      stderr.writeln(
          'resample: rate=${wave.sampleRate} len=${samples.length}');
      final ratio = wave.sampleRate / 16000;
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
      config: sherpa_onnx.VadModelConfig(
        sileroVad: sherpa_onnx.SileroVadModelConfig(
          model: p.join('assets/models', 'silero_vad.onnx'),
          threshold: 0.1,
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
    final parts = StringBuffer();
    void drain() {
      while (!vad.isEmpty()) {
        final seg = vad.front();
        vad.pop();
        // 鏡像 app 端 splitLongSegment（dart run 無法 import flutter 套件）。
        final cuts = mirrorSplit(seg.samples);
        final bounds = cuts.isEmpty
            ? [seg.samples.length]
            : [...cuts, seg.samples.length];
        var from = 0;
        final segText = StringBuffer();
        for (final to in bounds) {
          final piece = Float32List.sublistView(seg.samples, from, to);
          from = to;
          segments++;
          speechSecs += piece.length / 16000;
          final stream = recognizer.createStream();
          stream.acceptWaveform(samples: piece, sampleRate: 16000);
          recognizer.decode(stream);
          final t = addPunct(recognizer.getResult(stream).text.trim());
          stream.free();
          if (t.isNotEmpty) segText.write(t);
        }
        if (segText.isNotEmpty) parts.writeln(segText);
      }
    }

    // 餵 512 樣本視窗 — 與 app 相同。sherpa VAD 對大塊 acceptWaveform
    // 行為不定（實測 30s 大塊會漏偵測），官方亦警告 silero 以 512 視窗訓練。
    const chunk = 512;
    for (var off = 0; off < samples.length; off += chunk) {
      final end =
          off + chunk > samples.length ? samples.length : off + chunk;
      vad.acceptWaveform(Float32List.sublistView(samples, off, end));
      drain();
    }
    vad.flush();
    drain();
    vad.free();
    text = parts.toString().trim();
  } else {
    final stream = recognizer.createStream();
    stream.acceptWaveform(samples: wave.samples, sampleRate: wave.sampleRate);
    recognizer.decode(stream);
    text = addPunct(recognizer.getResult(stream).text.trim());
    stream.free();
  }
  recognizer.free();
  punct?.free();
  final decodeSecs = sw.elapsedMilliseconds / 1000;

  final rtf = duration == 0 ? 0.0 : decodeSecs / duration;
  print('── 轉錄結果 ──');
  print(text);
  print('── 效能 ──');
  if (useVad) {
    print('VAD 切出 $segments 段，語音共 ${speechSecs.toStringAsFixed(1)}s');
  }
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
    String dir, String kind, String tokensPath) {
  switch (kind) {
    case 'paraformer':
      return sherpa_onnx.OfflineRecognizerConfig(
        model: sherpa_onnx.OfflineModelConfig(
          paraformer: sherpa_onnx.OfflineParaformerModelConfig(
              model: p.join(dir, 'model.int8.onnx')),
          tokens: tokensPath,
          numThreads: 2,
        ),
      );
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
    case 'whisper':
      return sherpa_onnx.OfflineRecognizerConfig(
        model: sherpa_onnx.OfflineModelConfig(
          whisper: sherpa_onnx.OfflineWhisperModelConfig(
            encoder: p.join(dir, 'base.en-encoder.int8.onnx'),
            decoder: p.join(dir, 'base.en-decoder.int8.onnx'),
          ),
          tokens: p.join(dir, 'base.en-tokens.txt'),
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
    case 'wenet-ctc': // WSYue u2pp conformer CTC — 組態鏡像 asr_models.dart
      return sherpa_onnx.OfflineRecognizerConfig(
        model: sherpa_onnx.OfflineModelConfig(
          wenetCtc:
              sherpa_onnx.OfflineWenetCtcModelConfig(
                  model: p.join(dir, 'model.int8.onnx')),
          tokens: tokensPath,
          numThreads: 2,
        ),
      );
    case 'moonshine2': // Moonshine v2 — 組態鏡像 asr_models.dart（自帶標點）
      return sherpa_onnx.OfflineRecognizerConfig(
        model: sherpa_onnx.OfflineModelConfig(
          moonshine: sherpa_onnx.OfflineMoonshineModelConfig(
            encoder: p.join(dir, 'encoder_model.ort'),
            mergedDecoder: p.join(dir, 'decoder_model_merged.ort'),
          ),
          tokens: tokensPath,
          numThreads: 2,
        ),
      );
    case 'transducer':
      return sherpa_onnx.OfflineRecognizerConfig(
        model: sherpa_onnx.OfflineModelConfig(
          transducer: sherpa_onnx.OfflineTransducerModelConfig(
            encoder: p.join(dir, 'encoder.int8.onnx'),
            decoder: p.join(dir, 'decoder.int8.onnx'),
            joiner: p.join(dir, 'joiner.int8.onnx'),
          ),
          tokens: tokensPath,
          modelType: 'nemo_transducer',
          numThreads: 2,
        ),
      );
    default:
      stderr.writeln('未知 kind: $kind');
      exit(2);
  }
}
