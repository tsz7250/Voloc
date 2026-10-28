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
      // flip to true only when tuning VAD — logs every window in release too
      debug: false,
    );

/// Pass 1 (draft): per-language downloaded upgrade when present, else the
/// bundled bilingual zh-en zipformer. The bundled model is also the only
/// draft for yue — no streaming yue model exists.
sherpa_onnx.OnlineRecognizerConfig draftConfig(String dir,
    {String language = 'zh'}) {
  final m = draftModelFor(language);
  if (m != null && m.isDownloaded(dir)) {
    // Streaming Paraformer (yue) uses a different config shape than the
    // zipformer transducers.
    if (m.kind == 'online-paraformer') {
      return sherpa_onnx.OnlineRecognizerConfig(
        model: sherpa_onnx.OnlineModelConfig(
          paraformer: sherpa_onnx.OnlineParaformerModelConfig(
            encoder: p.join(dir, m.id, 'encoder.int8.onnx'),
            decoder: p.join(dir, m.id, 'decoder.int8.onnx'),
          ),
          tokens: p.join(dir, m.id, 'tokens.txt'),
          numThreads: 2,
        ),
        blankPenalty: m.blankPenalty,
      );
    }
    return sherpa_onnx.OnlineRecognizerConfig(
      model: sherpa_onnx.OnlineModelConfig(
        transducer: sherpa_onnx.OnlineTransducerModelConfig(
          encoder: p.join(dir, m.id, 'encoder.int8.onnx'),
          decoder: p.join(dir, m.id, 'decoder.onnx'),
          joiner: p.join(dir, m.id, 'joiner.int8.onnx'),
        ),
        tokens: p.join(dir, m.id, 'tokens.txt'),
        modelType: 'zipformer2',
        numThreads: 2,
      ),
      blankPenalty: m.blankPenalty,
    );
  }
  return sherpa_onnx.OnlineRecognizerConfig(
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
}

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
  final String kind; // 'paraformer' | 'sensevoice' | 'transducer' | 'moonshine2' | 'funasr-llm'
  final String label;
  final String note;
  final List<DownloadFile> files;

  /// True when the model emits punctuation by itself (Whisper); every other
  /// model is paired with the shared punctuation model by default.
  final bool selfPunctuating;

  /// Online draft models only: transducer blank penalty. The X-ASR int8
  /// export falls into blank-emission loops at the default 0 — 1.5 unsticks
  /// it (measured, build/draft-eval).
  final double blankPenalty;
  const DedicatedModel({
    required this.id,
    required this.language,
    required this.kind,
    required this.label,
    required this.note,
    required this.files,
    this.selfPunctuating = false,
    this.blankPenalty = 0.0,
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
      case 'wenet-ctc': // WSYue-ASR u2pp conformer CTC(粵語專門,離線)
        return sherpa_onnx.OfflineRecognizerConfig(
          model: sherpa_onnx.OfflineModelConfig(
            wenetCtc: sherpa_onnx.OfflineWenetCtcModelConfig(
                model: p.join(d, 'model.int8.onnx')),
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

/// Full HF host base for non-csukuangfj repos (draft models).
const String _hfBase = 'https://huggingface.co/';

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
    note: '輕量・快',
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
    id: 'funasr-nano',
    language: 'zh',
    kind: 'funasr-llm',
    label: 'Fun-ASR-Nano',
    note: '最高準確・自帶標點',
    selfPunctuating: true,
    files: [
      DownloadFile(
          'funasr-nano',
          'funasr-encoder-f16.gguf',
          'https://huggingface.co/FunAudioLLM/Fun-ASR-Nano-GGUF/resolve/main/funasr-encoder-f16.gguf',
          469331008),
      DownloadFile(
          'funasr-nano',
          'qwen3-0.6b-q4km.gguf',
          'https://huggingface.co/FunAudioLLM/Fun-ASR-Nano-GGUF/resolve/main/qwen3-0.6b-q4km.gguf',
          484219776),
    ],
  ),
  DedicatedModel(
    id: 'wenet-yue',
    language: 'yue',
    kind: 'wenet-ctc',
    label: 'WSYue Conformer',
    note: '最高準確・yue 專門訓練',
    files: [
      DownloadFile(
          'wenet-yue',
          'model.int8.onnx',
          '${_hfBase}csukuangfj/sherpa-onnx-wenetspeech-yue-u2pp-conformer-ctc-zh-en-cantonese-int8-2025-09-10/resolve/main/model.int8.onnx',
          134698500),
      DownloadFile(
          'wenet-yue',
          'tokens.txt',
          '${_hfBase}csukuangfj/sherpa-onnx-wenetspeech-yue-u2pp-conformer-ctc-zh-en-cantonese-int8-2025-09-10/resolve/main/tokens.txt',
          85361),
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
    note: '推薦・輕量・自帶標點',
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
/// mark suggestions. Null when the language has no downloadable dedicated
/// model.
DedicatedModel? modelFor(String language,
    {List<DedicatedModel> models = dedicatedModels}) {
  final String want;
  switch (language) {
    case 'zh':
      want = 'funasr-nano';
    case 'yue':
      want = 'wenet-yue'; // test_audio 實測 CER 5.4%（內建 SenseVoice 5.7%）
    case 'en':
      want = 'moonshine-v2-en';
    default:
      return null;
  }
  for (final m in models) {
    if (m.id == want) return m;
  }
  return null;
}

/// Pass 1 (draft) downloadable upgrades — per-language streaming models that
/// beat the bundled bilingual zipformer (build/draft-eval, test_audio 實測:
/// zh CER 10.7→8.6, en WER 9.5→3.1, yue CER 89.6→29.8). Auto-downloaded in
/// the background like punctuation (no settings section); the bundled
/// bilingual stays the fallback.
const DedicatedModel draftZh2025 = DedicatedModel(
  id: 'draft-zh-2025',
  language: 'zh',
  kind: 'online',
  label: '草稿 zipformer 2025',
  note: '',
  files: [
    DownloadFile(
        'draft-zh-2025',
        'encoder.int8.onnx',
        '${_hfBase}csukuangfj/sherpa-onnx-streaming-zipformer-zh-int8-2025-06-30/resolve/main/encoder.int8.onnx',
        161141793),
    DownloadFile(
        'draft-zh-2025',
        'decoder.onnx',
        '${_hfBase}csukuangfj/sherpa-onnx-streaming-zipformer-zh-int8-2025-06-30/resolve/main/decoder.onnx',
        5165083),
    DownloadFile(
        'draft-zh-2025',
        'joiner.int8.onnx',
        '${_hfBase}csukuangfj/sherpa-onnx-streaming-zipformer-zh-int8-2025-06-30/resolve/main/joiner.int8.onnx',
        1033416),
    DownloadFile(
        'draft-zh-2025',
        'tokens.txt',
        '${_hfBase}csukuangfj/sherpa-onnx-streaming-zipformer-zh-int8-2025-06-30/resolve/main/tokens.txt',
        20628),
  ],
);

const DedicatedModel draftEnXasr = DedicatedModel(
  id: 'draft-en-xasr',
  language: 'en',
  kind: 'online',
  label: '草稿 X-ASR',
  note: '',
  blankPenalty: 1.5,
  files: [
    DownloadFile(
        'draft-en-xasr',
        'encoder.int8.onnx',
        '${_hfBase}Luigi/x-asr-zh-en-streaming-base-onnx-demo/resolve/main/encoder.int8.onnx',
        154891398),
    DownloadFile(
        'draft-en-xasr',
        'decoder.onnx',
        '${_hfBase}Luigi/x-asr-zh-en-streaming-base-onnx-demo/resolve/main/decoder.onnx',
        11309085),
    DownloadFile(
        'draft-en-xasr',
        'joiner.int8.onnx',
        '${_hfBase}Luigi/x-asr-zh-en-streaming-base-onnx-demo/resolve/main/joiner.int8.onnx',
        2581422),
    DownloadFile(
        'draft-en-xasr',
        'tokens.txt',
        '${_hfBase}Luigi/x-asr-zh-en-streaming-base-onnx-demo/resolve/main/tokens.txt',
        59240),
  ],
);

const DedicatedModel draftYuePara = DedicatedModel(
  id: 'draft-yue-para',
  language: 'yue',
  kind: 'online-paraformer',
  label: '草稿 Paraformer 粵語',
  note: '',
  files: [
    DownloadFile(
        'draft-yue-para',
        'encoder.int8.onnx',
        '${_hfBase}csukuangfj/sherpa-onnx-streaming-paraformer-trilingual-zh-cantonese-en/resolve/main/encoder.int8.onnx',
        166362800),
    DownloadFile(
        'draft-yue-para',
        'decoder.int8.onnx',
        '${_hfBase}csukuangfj/sherpa-onnx-streaming-paraformer-trilingual-zh-cantonese-en/resolve/main/decoder.int8.onnx',
        72062549),
    DownloadFile(
        'draft-yue-para',
        'tokens.txt',
        '${_hfBase}csukuangfj/sherpa-onnx-streaming-paraformer-trilingual-zh-cantonese-en/resolve/main/tokens.txt',
        81289),
  ],
);

const List<DedicatedModel> draftModels = [
  draftZh2025,
  draftEnXasr,
  draftYuePara
];

/// The draft upgrade for [language] — null when none exists.
DedicatedModel? draftModelFor(String language,
    {List<DedicatedModel> models = draftModels}) {
  for (final m in models) {
    if (m.language == language) return m;
  }
  return null;
}

/// Human readable model size for listings.
String modelSizeLabel(int bytes) {
  final gb = bytes / (1024 * 1024 * 1024);
  if (gb >= 1) return '${gb.toStringAsFixed(1)} GB';
  return '${(bytes / (1024 * 1024)).round()} MB';
}

/// Languages where the bundled SenseVoice is offered as a user choice —
/// hidden for en, where its accuracy (WER 31.9%) is far below every
/// downloadable option. The engine still uses it as an invisible last-resort
/// filler when nothing is downloaded (the recognizer must always init).
bool bundledUsable(String language) => language != 'en';

/// Pass 2 (final): the per-language user-chosen model when downloaded, else
/// the bundled SenseVoice. [modelId] is 'bundled' or a DedicatedModel id; a
/// missing or incomplete download falls through to the bundled model.
/// [funasr] marks the Fun-ASR-Nano GGUF model — it runs on the llama.cpp
/// FFI path (FunasrAsr) and its sherpa [config] is never built.
/// [models] is injectable for tests.
({sherpa_onnx.OfflineRecognizerConfig config, bool selfPunctuating, bool funasr})
    resolveFinalConfig(String dir, String language, String modelId,
        {List<DedicatedModel> models = dedicatedModels}) {
  if (modelId != 'bundled') {
    for (final m in models) {
      if (m.id == modelId && m.isDownloaded(dir)) {
        return _choiceFor(dir, m, language);
      }
    }
  }
  // Language-aware fallback: the bundled SenseVoice is never offered for en,
  // so fall to the recommended model, then any downloaded same-language model.
  // SenseVoice stays as the engine-level filler of last resort (it keeps the
  // recognizer initializable before any download exists).
  if (!bundledUsable(language)) {
    final rec = modelFor(language, models: models);
    if (rec != null && rec.isDownloaded(dir)) {
      return _choiceFor(dir, rec, language);
    }
    for (final m in models) {
      if (m.supports(language) && m.isDownloaded(dir)) {
        return _choiceFor(dir, m, language);
      }
    }
  }
  return (
    config: senseVoiceConfig(dir, language),
    selfPunctuating: false,
    funasr: false
  );
}

({sherpa_onnx.OfflineRecognizerConfig config, bool selfPunctuating, bool funasr})
    _choiceFor(String dir, DedicatedModel m, String language) {
  if (m.kind == 'funasr-llm') {
    // [config] is a placeholder — never instantiated when [funasr].
    return (
      config: senseVoiceConfig(dir, language),
      selfPunctuating: true,
      funasr: true
    );
  }
  return (
    config: m.buildConfig(dir),
    selfPunctuating: m.selfPunctuating,
    funasr: false
  );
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
