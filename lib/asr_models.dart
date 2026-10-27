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

// ── Downloadable dedicated (per-language) models ──
//
// Models are fetched as individual files from the official sherpa-onnx
// HuggingFace mirrors — no archives to unpack.

class DownloadFile {
  final String dir; // subdirectory under the models dir
  final String name;
  final String url;
  final int sizeBytes;
  const DownloadFile(this.dir, this.name, this.url, this.sizeBytes);
}

class DedicatedModel {
  final String id; // also the on-disk directory name
  final String language; // comma-separated target languages, e.g. 'zh,yue,en'
  final String kind; // 'paraformer' | 'whisper' | 'transducer' | 'sensevoice'
  final String label;
  final String note;
  final List<DownloadFile> files;

  /// True when the model emits punctuation by itself (Whisper); every other
  /// model is paired with the shared punctuation model by default.
  final bool selfPunctuating;
  const DedicatedModel({
    required this.id,
    required this.language,
    required this.kind,
    required this.label,
    required this.note,
    required this.files,
    this.selfPunctuating = false,
  });

  /// All model files (punct is optional) present with the expected size.
  bool isDownloaded(String modelsDir) {
    for (final f in files.where((f) => f.dir == id)) {
      final file = File(p.join(modelsDir, f.dir, f.name));
      if (!file.existsSync() || file.lengthSync() != f.sizeBytes) return false;
    }
    return true;
  }

  /// True when [language] is one of this model's target languages.
  bool supports(String language) => this.language.split(',').contains(language);

  int get totalBytes => files.fold(0, (a, f) => a + f.sizeBytes);

  sherpa_onnx.OfflineRecognizerConfig buildConfig(String modelsDir) {
    final d = p.join(modelsDir, id);
    switch (kind) {
      case 'paraformer':
        return sherpa_onnx.OfflineRecognizerConfig(
          model: sherpa_onnx.OfflineModelConfig(
            paraformer: sherpa_onnx.OfflineParaformerModelConfig(
                model: p.join(d, 'model.int8.onnx')),
            tokens: p.join(d, 'tokens.txt'),
            numThreads: 2,
          ),
        );
      case 'whisper':
        return sherpa_onnx.OfflineRecognizerConfig(
          model: sherpa_onnx.OfflineModelConfig(
            whisper: sherpa_onnx.OfflineWhisperModelConfig(
              encoder: p.join(d, 'base.en-encoder.int8.onnx'),
              decoder: p.join(d, 'base.en-decoder.int8.onnx'),
            ),
            tokens: p.join(d, 'base.en-tokens.txt'),
            numThreads: 2,
          ),
        );
      case 'sensevoice': // 粵語強化版 — 解碼語言用 auto（官方範例同）
        return sherpa_onnx.OfflineRecognizerConfig(
          model: sherpa_onnx.OfflineModelConfig(
            senseVoice: sherpa_onnx.OfflineSenseVoiceModelConfig(
              model: p.join(d, 'model.int8.onnx'),
              language: 'auto',
              useInverseTextNormalization: true,
            ),
            tokens: p.join(d, 'tokens.txt'),
            numThreads: 2,
          ),
        );
      case 'transducer': // NeMo Parakeet TDT
        return sherpa_onnx.OfflineRecognizerConfig(
          model: sherpa_onnx.OfflineModelConfig(
            transducer: sherpa_onnx.OfflineTransducerModelConfig(
              encoder: p.join(d, 'encoder.int8.onnx'),
              decoder: p.join(d, 'decoder.int8.onnx'),
              joiner: p.join(d, 'joiner.int8.onnx'),
            ),
            tokens: p.join(d, 'tokens.txt'),
            modelType: 'nemo_transducer',
            numThreads: 2,
          ),
        );
      case 'moonshine2': // Moonshine v2 — 輕量英文,自帶標點
        return sherpa_onnx.OfflineRecognizerConfig(
          model: sherpa_onnx.OfflineModelConfig(
            moonshine: sherpa_onnx.OfflineMoonshineModelConfig(
              encoder: p.join(d, 'encoder_model.ort'),
              mergedDecoder: p.join(d, 'decoder_model_merged.ort'),
            ),
            tokens: p.join(d, 'tokens.txt'),
            numThreads: 2,
          ),
        );
      default:
        throw UnsupportedError('Unknown model kind: $kind');
    }
  }
}

const String _hf =
    'https://huggingface.co/csukuangfj/sherpa-onnx-';

/// Shared punctuation model (CT-Transformer, zh+en) — used by every model
/// except Whisper, which punctuates by itself.
const DownloadFile punctFile = DownloadFile(
    'punct',
    'model.onnx',
    '${_hf}punct-ct-transformer-zh-en-vocab272727-2024-04-12/resolve/main/model.onnx',
    294372519);

/// The punctuation model as a standalone downloadable unit — lets SenseVoice
/// users (no dedicated model) add punctuation too. Never listed as an ASR
/// model (language is empty so it never matches a language filter).
const DedicatedModel punctModel = DedicatedModel(
  id: 'punct',
  language: '',
  kind: 'none',
  label: '標點模型',
  note: '自動加標點（Whisper 免）',
  files: [punctFile],
);

const List<DedicatedModel> dedicatedModels = [
  DedicatedModel(
    id: 'paraformer-zh',
    language: 'zh',
    kind: 'paraformer',
    label: 'Paraformer 中文',
    note: '推薦・快',
    files: [
      DownloadFile(
          'paraformer-zh',
          'model.int8.onnx',
          '${_hf}paraformer-zh-2023-09-14/resolve/main/model.int8.onnx',
          243371218),
      DownloadFile(
          'paraformer-zh',
          'tokens.txt',
          '${_hf}paraformer-zh-2023-09-14/resolve/main/tokens.txt',
          75756),
      punctFile,
    ],
  ),
  DedicatedModel(
    id: 'sensevoice-yue',
    language: 'yue',
    kind: 'sensevoice',
    label: '粵語強化 SenseVoice',
    note: '粵語 21.8k 小時微調・需標點模型',
    files: [
      DownloadFile(
          'sensevoice-yue',
          'model.int8.onnx',
          '${_hf}sense-voice-zh-en-ja-ko-yue-int8-2025-09-09/resolve/main/model.int8.onnx',
          237115547),
      DownloadFile(
          'sensevoice-yue',
          'tokens.txt',
          '${_hf}sense-voice-zh-en-ja-ko-yue-int8-2025-09-09/resolve/main/tokens.txt',
          315894),
      punctFile,
    ],
  ),
  DedicatedModel(
    id: 'parakeet-v2',
    language: 'en',
    kind: 'transducer',
    label: 'Parakeet TDT v2',
    note: '最高準確・較大',
    files: [
      DownloadFile(
          'parakeet-v2',
          'encoder.int8.onnx',
          '${_hf}nemo-parakeet-tdt-0.6b-v2-int8/resolve/main/encoder.int8.onnx',
          652184296),
      DownloadFile(
          'parakeet-v2',
          'decoder.int8.onnx',
          '${_hf}nemo-parakeet-tdt-0.6b-v2-int8/resolve/main/decoder.int8.onnx',
          7257753),
      DownloadFile(
          'parakeet-v2',
          'joiner.int8.onnx',
          '${_hf}nemo-parakeet-tdt-0.6b-v2-int8/resolve/main/joiner.int8.onnx',
          1739080),
      DownloadFile(
          'parakeet-v2',
          'tokens.txt',
          '${_hf}nemo-parakeet-tdt-0.6b-v2-int8/resolve/main/tokens.txt',
          9384),
      punctFile,
    ],
  ),
  DedicatedModel(
    id: 'moonshine-v2-en',
    language: 'en',
    kind: 'moonshine2',
    label: 'Moonshine v2 英文',
    note: '輕量・快・自帶標點',
    selfPunctuating: true,
    files: [
      DownloadFile(
          'moonshine-v2-en',
          'encoder_model.ort',
          'https://huggingface.co/csukuangfj2/sherpa-onnx-moonshine-base-en-quantized-2026-02-27/resolve/main/encoder_model.ort',
          31326816),
      DownloadFile(
          'moonshine-v2-en',
          'decoder_model_merged.ort',
          'https://huggingface.co/csukuangfj2/sherpa-onnx-moonshine-base-en-quantized-2026-02-27/resolve/main/decoder_model_merged.ort',
          109424400),
      DownloadFile(
          'moonshine-v2-en',
          'tokens.txt',
          'https://huggingface.co/csukuangfj2/sherpa-onnx-moonshine-base-en-quantized-2026-02-27/resolve/main/tokens.txt',
          549350),
    ],
  ),
];

/// The recommended model for [language] — used to preselect the wizard and to
/// mark suggestions. Every supported language has one; never null for zh/yue/en.
DedicatedModel? modelFor(String language,
    {List<DedicatedModel> models = dedicatedModels}) {
  final String want;
  switch (language) {
    case 'zh':
      want = 'paraformer-zh';
    case 'yue':
      want = 'sensevoice-yue';
    case 'en':
      want = 'parakeet-v2';
    default:
      return null;
  }
  for (final m in models) {
    if (m.id == want) return m;
  }
  return null;
}

/// Human readable model size for listings.
String modelSizeLabel(int bytes) {
  final gb = bytes / (1024 * 1024 * 1024);
  if (gb >= 1) return '${gb.toStringAsFixed(1)} GB';
  return '${(bytes / (1024 * 1024)).round()} MB';
}

/// Pass 2 (final): the per-language user-chosen model when downloaded, else
/// the bundled SenseVoice. [modelId] is 'bundled' or a DedicatedModel id; a
/// missing or incomplete download falls through to the bundled model.
/// [models] is injectable for tests.
({sherpa_onnx.OfflineRecognizerConfig config, bool selfPunctuating})
    resolveFinalConfig(String dir, String language, String modelId,
        {List<DedicatedModel> models = dedicatedModels}) {
  if (modelId != 'bundled') {
    for (final m in models) {
      if (m.id == modelId && m.isDownloaded(dir)) {
        return (config: m.buildConfig(dir), selfPunctuating: m.selfPunctuating);
      }
    }
  }
  return (config: senseVoiceConfig(dir, language), selfPunctuating: false);
}

sherpa_onnx.OfflineRecognizerConfig senseVoiceConfig(
    String dir, String language) => sherpa_onnx.OfflineRecognizerConfig(
      model: sherpa_onnx.OfflineModelConfig(
        senseVoice: sherpa_onnx.OfflineSenseVoiceModelConfig(
          model: p.join(dir, 'sensevoice/model.int8.onnx'),
          language: language,
          useInverseTextNormalization: true,
        ),
        tokens: p.join(dir, 'sensevoice/tokens.txt'),
        numThreads: 2,
      ),
    );

/// Punctuation recognizer built from the shared CT-Transformer model;
/// null when it has not been downloaded. Callers skip this for
/// self-punctuating models (Whisper).
sherpa_onnx.OfflinePunctuation? createPunctuation(String dir) {
  final f = File(p.join(dir, 'punct', 'model.onnx'));
  if (!f.existsSync()) return null;
  return sherpa_onnx.OfflinePunctuation(
    config: sherpa_onnx.OfflinePunctuationConfig(
      model: sherpa_onnx.OfflinePunctuationModelConfig(
        ctTransformer: f.path,
        numThreads: 1,
        debug: false,
      ),
    ),
  );
}
