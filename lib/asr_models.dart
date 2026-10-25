import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sherpa_onnx/sherpa_onnx.dart' as sherpa_onnx;

/// Copy bundled model assets (assets/models/**) to the app support directory
/// — sherpa-onnx needs real file paths, not asset URIs.
/// Returns the models directory on disk.
Future<String> prepareModels() async {
  final manifest = await AssetManifest.loadFromAssetBundle(rootBundle);
  final assets =
      manifest.listAssets().where((a) => a.startsWith('assets/models/'));
  final base = (await getApplicationSupportDirectory()).path;
  for (final src in assets) {
    final rel = p.joinAll(p.split(src).skip(1)); // strip 'assets/'
    final dst = p.join(base, rel);
    final f = File(dst);
    final data = await rootBundle.load(src);
    if (f.existsSync() && f.lengthSync() == data.lengthInBytes) continue;
    await f.create(recursive: true);
    await f.writeAsBytes(
        data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes));
  }
  return p.join(base, 'models');
}

/// Silero VAD: emit a segment after 0.5s of silence, cap segments at 10s
/// so continuous speech never backs up.
sherpa_onnx.VadModelConfig vadConfig(String dir) => sherpa_onnx.VadModelConfig(
      sileroVad: sherpa_onnx.SileroVadModelConfig(
        model: p.join(dir, 'silero_vad.onnx'),
        threshold: 0.1,
        minSilenceDuration: 0.5,
        minSpeechDuration: 0.25,
        maxSpeechDuration: 5.0,
      ),
      sampleRate: 16000,
      numThreads: 1,
      debug: true, // diagnostics: log per-window speech probabilities
    );

/// Pass 1 (draft): streaming zipformer bilingual zh-en, int8.
sherpa_onnx.OnlineRecognizerConfig draftConfig(String dir) =>
    sherpa_onnx.OnlineRecognizerConfig(
      model: sherpa_onnx.OnlineModelConfig(
        transducer: sherpa_onnx.OnlineTransducerModelConfig(
          encoder: p.join(dir, 'zipformer/encoder.int8.onnx'),
          decoder: p.join(dir, 'zipformer/decoder.onnx'),
          joiner: p.join(dir, 'zipformer/joiner.int8.onnx'),
        ),
        tokens: p.join(dir, 'zipformer/tokens.txt'),
        modelType: 'zipformer',
        numThreads: 2,
      ),
    );

/// Pass 2 (final): SenseVoice int8 — zh/en, punctuation + ITN.
sherpa_onnx.OfflineRecognizerConfig finalConfig(String dir) =>
    sherpa_onnx.OfflineRecognizerConfig(
      model: sherpa_onnx.OfflineModelConfig(
        senseVoice: sherpa_onnx.OfflineSenseVoiceModelConfig(
          model: p.join(dir, 'sensevoice/model.int8.onnx'),
          language: 'auto',
          useInverseTextNormalization: true,
        ),
        tokens: p.join(dir, 'sensevoice/tokens.txt'),
        numThreads: 2,
      ),
    );
