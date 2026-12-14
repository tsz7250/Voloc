// Pure-Dart ASR pipeline pieces shared by the app (lib/) and the eval
// scripts (scripts/). No Flutter imports: `dart run` cannot load
// Flutter-bound libraries, and both sides must stay config-identical —
// every parameter here was measured and mirrored once (see README 重測).

import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:sherpa_onnx/sherpa_onnx.dart' as sherpa_onnx;

/// Default denoising. DPDFNet (12 dB cap, pass-2 segments only) measured
/// zh/en CER gains and no regression across zh/yue/en; `off` and `system`
/// remain as escape hatches (`--dart-define=VOLOC_DENOISE=off`).
const String kDenoiseMode =
    String.fromEnvironment('VOLOC_DENOISE', defaultValue: 'dpdfnet');

const String kDpdfnetModelFile = 'dpdfnet_baseline.onnx';

sherpa_onnx.OfflineSpeechDenoiserConfig dpdfnetConfig(String modelsDir) =>
    sherpa_onnx.OfflineSpeechDenoiserConfig(
      model: sherpa_onnx.OfflineSpeechDenoiserModelConfig(
        dpdfnet: sherpa_onnx.OfflineSpeechDenoiserDpdfNetModelConfig(
          model: p.join(modelsDir, kDpdfnetModelFile),
          attenuationLimitDb: 12,
        ),
        numThreads: 1,
        debug: false,
        provider: 'cpu',
      ),
    );

/// Reject invalid native output rather than losing a segment or its timing.
Float32List enhanceFinalSegment(Float32List samples, int sampleRate,
    sherpa_onnx.DenoisedAudio Function(Float32List) run, void Function(Object) onError) {
  try {
    if (sampleRate != 16000 || samples.isEmpty) {
      throw ArgumentError('DPDFNet baseline requires nonempty 16 kHz samples');
    }
    // Baseline: 160-sample hop, native shift of two 320-sample windows.
    // Flush the model delay before trimming; never replace real tail speech with zeros.
    final padded = Float32List(((samples.length + 159) ~/ 160) * 160 + 640)
      ..setAll(0, samples);
    final output = run(padded);
    if (output.sampleRate != sampleRate ||
        output.samples.length < samples.length ||
        output.samples.length > padded.length ||
        output.samples.any((sample) => !sample.isFinite)) {
      throw StateError('Invalid denoised rate, length, or samples');
    }
    return output.samples.length == samples.length ? output.samples :
        Float32List.sublistView(output.samples, 0, samples.length);
  } catch (e) {
    onError(e);
    return samples;
  }
}

// ── Long-segment splitting ──

/// Maximum audio seconds sent to pass 2 in one decode. Longer VAD segments
/// are split so phone decode latency stays bounded — sherpa's VAD lets
/// segments grow unbounded (maxSpeechDuration only raises the threshold, it
/// does not hard-cut; measured up to 194s on continuous speech).
const int kMaxSegmentSeconds = 30;

/// Split [samples] longer than [maxSeconds] into pieces. Each cut lands at
/// the end of the quietest [windowMs] window within [searchSeconds] before
/// the deadline — silero's official strategy of cutting at the most recent
/// breath pause. A tail shorter than 1s folds into the previous piece.
/// Returns cut positions in samples; empty when no split is needed.
List<int> splitLongSegment(
  Float32List samples, {
  int sampleRate = 16000,
  int maxSeconds = kMaxSegmentSeconds,
  int searchSeconds = 2,
  int windowMs = 150,
}) {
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
    var bestCut = deadline; // fallback: hard cut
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
  // A tail under 1s decodes to nothing useful — fold it into the last piece.
  if (cuts.isNotEmpty && samples.length - cuts.last < sampleRate) {
    cuts.removeLast();
  }
  return cuts;
}

// ── VAD / punctuation configs ──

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

/// Appends int16-LE PCM to [pending] and extracts whole 512-sample windows
/// (the VAD window size) for the VAD. A trailing odd byte is dropped; the
/// partial window stays in [pending] for the next chunk.
List<Float32List> pcmWindows(Uint8List pcm, List<double> pending) {
  final data = ByteData.sublistView(pcm);
  for (var i = 0; i + 1 < pcm.length; i += 2) {
    pending.add(data.getInt16(i, Endian.little) / 32768.0);
  }
  const window = 512;
  final windows = <Float32List>[];
  var consumed = 0;
  while (pending.length - consumed >= window) {
    windows.add(
      Float32List.fromList(pending.sublist(consumed, consumed + window)),
    );
    consumed += window;
  }
  if (consumed > 0) pending.removeRange(0, consumed);
  return windows;
}

/// Offline punctuation recognizer over a CT-Transformer model [modelFile];
/// null when the file is missing.
sherpa_onnx.OfflinePunctuation? punctuationAt(String modelFile) {
  if (!File(modelFile).existsSync()) return null;
  return sherpa_onnx.OfflinePunctuation(
    config: sherpa_onnx.OfflinePunctuationConfig(
      model: sherpa_onnx.OfflinePunctuationModelConfig(
        ctTransformer: modelFile,
        numThreads: 1,
        debug: false,
      ),
    ),
  );
}

/// Punctuation recognizer built from the shared CT-Transformer model;
/// null when it has not been downloaded. Callers skip this for
/// self-punctuating models (Whisper).
sherpa_onnx.OfflinePunctuation? createPunctuation(String dir) =>
    punctuationAt(p.join(dir, 'punct', 'model.onnx'));

// ── Downloadable dedicated (per-language) models ──
//
// Models are fetched as individual files from the official sherpa-onnx
// HuggingFace mirrors — no archives to unpack.

/// Legacy stored value meaning "use the recommended model for the language".
const String bundledId = 'bundled';

/// One downloadable file of a [DedicatedModel]: [dir] is the subdirectory
/// under the models dir, [name] the on-disk filename, fetched from [url]
/// and verified against [sizeBytes].
class DownloadFile {
  final String dir;
  final String name;
  final String url;
  final int sizeBytes;
  const DownloadFile(this.dir, this.name, this.url, this.sizeBytes);
}

/// A downloadable dedicated model. [id] is also the on-disk directory name;
/// [language] is a comma-separated list of target languages (e.g. 'zh,yue,en').
class DedicatedModel {
  final String id;
  final String language;
  /// Recognizer family — 'paraformer' | 'sensevoice' | 'transducer' |
  /// 'moonshine2' | 'funasr-llm'. Contract shared with scripts/transcribe.dart.
  final String kind;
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

  sherpa_onnx.OfflineRecognizerConfig buildConfig(String modelsDir) =>
      offlineConfigFor(kind, p.join(modelsDir, id));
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

/// WSYue final model — shared by pass 2 (dedicated list) and the yue draft
/// (pass 1 re-decodes the open segment with it; see draftModels).
const wenetYueFiles = <DownloadFile>[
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
];

const DedicatedModel wenetYue = DedicatedModel(
  id: 'wenet-yue',
  language: 'yue',
  kind: 'wenet-ctc',
  label: 'WSYue Conformer',
  note: '最高準確・yue 專門訓練',
  files: wenetYueFiles,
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
  wenetYue,
  DedicatedModel(
    id: 'parakeet-v2',
    language: 'en',
    kind: 'transducer',
    label: 'Parakeet TDT Ultra',
    note: '推薦・最高準確・較大',
    files: [
      DownloadFile(
          'parakeet-v2',
          'encoder.int8.onnx',
          '${_hf}nemo-parakeet-tdt-0.6b-ultra-int8/resolve/main/encoder.int8.onnx',
          652282345),
      DownloadFile(
          'parakeet-v2',
          'decoder.int8.onnx',
          '${_hf}nemo-parakeet-tdt-0.6b-ultra-int8/resolve/main/decoder.int8.onnx',
          11845274),
      DownloadFile(
          'parakeet-v2',
          'joiner.int8.onnx',
          '${_hf}nemo-parakeet-tdt-0.6b-ultra-int8/resolve/main/joiner.int8.onnx',
          6355277),
      DownloadFile(
          'parakeet-v2',
          'tokens.txt',
          '${_hf}nemo-parakeet-tdt-0.6b-ultra-int8/resolve/main/tokens.txt',
          93939),
    ],
  ),
  DedicatedModel(
    id: 'moonshine-v2-en',
    language: 'en',
    kind: 'moonshine2',
    label: 'Moonshine v2 英文',
    note: '輕量・自帶標點',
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
      want = 'parakeet-v2';
    default:
      return null;
  }
  for (final m in models) {
    if (m.id == want) return m;
  }
  return null;
}

/// The model with [id] across dedicated and draft lists — null when unknown.
DedicatedModel? modelById(String id) {
  for (final list in const [dedicatedModels, draftModels]) {
    for (final m in list) {
      if (m.id == id) return m;
    }
  }
  return null;
}

/// Like [modelById] but also resolves the standalone punctuation model —
/// download tasks carry its id too. UI listings use [modelById] (punct is
/// listed separately); download tracking uses this.
DedicatedModel? anyModelById(String id) =>
    modelById(id) ?? (id == punctModel.id ? punctModel : null);

/// Human readable model size for listings.
String modelSizeLabel(int bytes) {
  final gb = bytes / (1024 * 1024 * 1024);
  if (gb >= 1) return '${gb.toStringAsFixed(1)} GB';
  return '${(bytes / (1024 * 1024)).round()} MB';
}

// ── Pass 1 (draft) downloadable upgrades ──
//
// Per-language streaming models (test_audio 實測: zh CER 8.6, en WER 3.1,
// yue CER 29.8; the retired bundled bilingual measured 10.7 / 9.5 / 89.6).
// Auto-downloaded in the background like punctuation (no settings section).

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

/// yue has no usable streaming model — the only Cantonese-capable sherpa
/// streaming model measured CER ~39% on our harness. Pass 1 re-decodes the
/// open segment with the final WSYue model instead: same id and files as the
/// pass-2 entry (no extra download; draftRedecodeDue paces the refresh).
const DedicatedModel draftYueWsyue = DedicatedModel(
  id: 'wenet-yue',
  language: 'yue',
  kind: 'wenet-ctc-redecode',
  label: 'WSYue Conformer',
  note: '',
  files: wenetYueFiles,
);

const List<DedicatedModel> draftModels = [
  draftZh2025,
  draftEnXasr,
  draftYueWsyue
];

/// The draft upgrade for [language] — null when none exists.
DedicatedModel? draftModelFor(String language,
    {List<DedicatedModel> models = draftModels}) {
  for (final m in models) {
    if (m.language == language) return m;
  }
  return null;
}

/// Onboarding download list for the wizard: the chosen model per selected
/// language, the shared punctuation model when any chosen model needs it
/// (and it is not already on disk), and each selected language's draft
/// upgrade. Deduped by id; order: chosen models, punctuation, drafts.
List<DedicatedModel> onboardingTargets(
  Set<String> langs,
  Map<String, String> choice, {
  String? modelsDir,
  List<DedicatedModel> models = dedicatedModels,
  List<DedicatedModel> drafts = draftModels,
}) {
  final out = <DedicatedModel>[];
  final seen = <String>{};
  void add(DedicatedModel m) {
    if (seen.add(m.id)) out.add(m);
  }

  var needsPunct = false;
  for (final lang in langs) {
    final id = choice[lang];
    if (id == null || id == bundledId) continue;
    for (final m in models) {
      if (m.id == id) {
        add(m);
        if (!m.selfPunctuating) needsPunct = true;
        break;
      }
    }
  }
  if (needsPunct &&
      (modelsDir == null || !punctModel.isDownloaded(modelsDir))) {
    add(punctModel);
  }
  for (final lang in langs) {
    final d = draftModelFor(lang, models: drafts);
    if (d != null) add(d);
  }
  return out;
}

/// Pass 1 (draft) configs — [online] for streaming models (zh/en), [offline]
/// for the yue re-decode (the final WSYue model re-decodes the open segment;
/// see draftRedecodeDue). Both null when the upgrade is not on disk — the
/// engine runs without live partials until the download lands (there is no
/// bundled streaming model).
typedef DraftPair = ({
  sherpa_onnx.OnlineRecognizerConfig? online,
  sherpa_onnx.OfflineRecognizerConfig? offline,
});

DraftPair draftConfig(String dir, {String language = 'zh'}) {
  final m = draftModelFor(language);
  if (m == null || !m.isDownloaded(dir)) {
    return (online: null, offline: null);
  }
  return draftConfigFor(m, dir);
}

/// Config for a downloaded draft [m] — streaming recognizers (zh/en) use the
/// online shape; the yue re-decode draft reuses the pass-2 WSYue files, so
/// its config shape is the offline one.
///
/// numThreads 1: the int8 streaming draft outruns realtime on a single core,
/// and the power gate confines its decoding to speech plus the tail window —
/// a second thread doubles that power draw for no preview gain.
/// shortcut: low-end phones may fall behind; if previews lag, revert to 2.
DraftPair draftConfigFor(DedicatedModel m, String dir) {
  if (m.kind == 'wenet-ctc-redecode') {
    return (
      online: null,
      offline: offlineConfigFor('wenet-ctc', p.join(dir, m.id)),
    );
  }
  final online = sherpa_onnx.OnlineRecognizerConfig(
    model: sherpa_onnx.OnlineModelConfig(
      transducer: sherpa_onnx.OnlineTransducerModelConfig(
        encoder: p.join(dir, m.id, 'encoder.int8.onnx'),
        decoder: p.join(dir, m.id, 'decoder.onnx'),
        joiner: p.join(dir, m.id, 'joiner.int8.onnx'),
      ),
      tokens: p.join(dir, m.id, 'tokens.txt'),
      modelType: 'zipformer2',
      numThreads: 1,
    ),
    blankPenalty: m.blankPenalty,
  );
  return (online: online, offline: null);
}

/// Self-pacing refresh rule for the offline re-decode draft (yue): wait for
/// [newSecs] of fresh audio — at least [kDraftRedecodeMinGapSecs] for
/// responsiveness, stretched by the previous decode's wall time (a slow
/// device gets sparser updates; [kDraftRedecodePacing] keeps decode duty
/// under ~45%) — and skip near the segment tail (the last
/// [kDraftRedecodeTailSkipSecs]) where pass 2 is about to re-decode the
/// whole segment anyway.
const double kDraftRedecodeMinGapSecs = 1.0;
const double kDraftRedecodePacing = 1.2;
const double kDraftRedecodeTailSkipSecs = 2.0;

bool draftRedecodeDue(
    double newSecs, double lastWallSecs, double prefixSecs) {
  if (prefixSecs >= kMaxSegmentSeconds - kDraftRedecodeTailSkipSecs) {
    return false;
  }
  return newSecs >= kDraftRedecodeMinGapSecs &&
      newSecs >= kDraftRedecodePacing * lastWallSecs;
}

/// Power: the streaming draft decodes only while speech is open, plus this
/// much silence after it closes — the VAD flip chunk can still carry the
/// final words, and the streaming model needs right-context to flush them.
/// Silence between sentences feeds and decodes nothing.
const int kDraftTailSamples = 16000; // 1 s

/// Whether the streaming draft should consume this chunk: [detected] is the
/// VAD state, [silenceBefore] the silence accumulated since it last saw
/// speech, [chunkSamples] the current chunk's length.
bool draftFeedDue(bool detected, int silenceBefore, int chunkSamples) {
  if (detected) return true;
  return silenceBefore + chunkSamples <= kDraftTailSamples;
}

/// Offline recognizer config for a downloaded model of [kind] in [dir].
/// The shape per kind must match the model's on-disk layout exactly
/// (file names, modelType) — see [DedicatedModel.files]. [tokens] overrides
/// the default tokens.txt (script-side custom exports); Whisper always uses
/// its own base.en-tokens.txt. [language] is only used by the cohere kind
/// (mandatory, one of its 14 codes; no auto-detect, no yue).
sherpa_onnx.OfflineRecognizerConfig offlineConfigFor(String kind, String dir,
    {String? tokens, String language = 'zh'}) {
  switch (kind) {
    case 'paraformer':
      return sherpa_onnx.OfflineRecognizerConfig(
        model: sherpa_onnx.OfflineModelConfig(
          paraformer: sherpa_onnx.OfflineParaformerModelConfig(
              model: p.join(dir, 'model.int8.onnx')),
          tokens: tokens ?? p.join(dir, 'tokens.txt'),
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
    case 'transducer': // NeMo Parakeet TDT
      return sherpa_onnx.OfflineRecognizerConfig(
        model: sherpa_onnx.OfflineModelConfig(
          transducer: sherpa_onnx.OfflineTransducerModelConfig(
            encoder: p.join(dir, 'encoder.int8.onnx'),
            decoder: p.join(dir, 'decoder.int8.onnx'),
            joiner: p.join(dir, 'joiner.int8.onnx'),
          ),
          tokens: tokens ?? p.join(dir, 'tokens.txt'),
          modelType: 'nemo_transducer',
          numThreads: 2,
        ),
      );
    case 'moonshine2': // Moonshine v2 — 輕量英文,自帶標點
      return sherpa_onnx.OfflineRecognizerConfig(
        model: sherpa_onnx.OfflineModelConfig(
          moonshine: sherpa_onnx.OfflineMoonshineModelConfig(
            encoder: p.join(dir, 'encoder_model.ort'),
            mergedDecoder: p.join(dir, 'decoder_model_merged.ort'),
          ),
          tokens: tokens ?? p.join(dir, 'tokens.txt'),
          numThreads: 2,
        ),
      );
    case 'wenet-ctc': // WSYue-ASR u2pp conformer CTC(粵語專門,離線)
      return sherpa_onnx.OfflineRecognizerConfig(
        model: sherpa_onnx.OfflineModelConfig(
          wenetCtc: sherpa_onnx.OfflineWenetCtcModelConfig(
              model: p.join(dir, 'model.int8.onnx')),
          tokens: tokens ?? p.join(dir, 'tokens.txt'),
          numThreads: 2,
        ),
      );
    case 'cohere': // Cohere Transcribe 2 Nano — 社群 int4 sherpa export
      // (Norixp/choppli-cohere-transcribe-2-nano-sherpa, 35s 上限由呼叫端切)
      return sherpa_onnx.OfflineRecognizerConfig(
        model: sherpa_onnx.OfflineModelConfig(
          cohereTranscribe: sherpa_onnx.OfflineCohereTranscribeModelConfig(
            encoder: p.join(dir, 'encoder.onnx'),
            decoder: p.join(dir, 'decoder.onnx'),
            language: language,
          ),
          tokens: tokens ?? p.join(dir, 'tokens.txt'),
          numThreads: 2,
        ),
      );
    case 'qwen3-asr': // Qwen3-ASR 0.6B int8(csukuangfj2 export)— LLM 解碼,
      // 自帶標點;30s 段的音訊+輸出 token 逼近 512,放寬上限防截尾。
      return sherpa_onnx.OfflineRecognizerConfig(
        model: sherpa_onnx.OfflineModelConfig(
          qwen3Asr: sherpa_onnx.OfflineQwen3AsrModelConfig(
            convFrontend: p.join(dir, 'conv_frontend.onnx'),
            encoder: p.join(dir, 'encoder.int8.onnx'),
            decoder: p.join(dir, 'decoder.int8.onnx'),
            tokenizer: p.join(dir, 'tokenizer'),
            maxTotalLen: 1024,
            maxNewTokens: 448,
          ),
          // 詞表在 tokenizer/ 目錄,ModelConfig.tokens 必填故給空字串。
          tokens: '',
          numThreads: 2,
        ),
      );
    // whisper-large-v3-turbo int8 實測（csukuangfj export）：zh CER 24.58%、
    // RTF 1.12 — 長音檔大量漏字（模型層面失敗，調參無解），不採用。
    // 重測需重加 case（128 mel featConfig + turbo 檔名），git 歷史可救回。
    default:
      throw UnsupportedError('Unknown model kind: $kind');
  }
}

/// Pass 2 (final): the chosen model when downloaded; 'bundled' (and missing
/// downloads) fall to the recommended model for [language], then any
/// downloaded same-language model. Null when nothing usable is on disk —
/// first launch downloads before entering, so this is a safety net.
/// [funasr] marks the Fun-ASR-Nano GGUF model — it runs on the llama.cpp
/// FFI path (FunasrAsr) and its sherpa [config] is never built.
/// [id] is the resolved on-disk model directory — lets the engine purge a
/// model whose files fail to load (corrupt download).
/// [models] is injectable for tests.
typedef FinalConfigChoice = ({
  sherpa_onnx.OfflineRecognizerConfig? config,
  bool selfPunctuating,
  bool funasr,
  String id,
});

FinalConfigChoice? resolveFinalConfig(
    String dir, String language, String modelId,
    {List<DedicatedModel> models = dedicatedModels}) {
  DedicatedModel? pick;
  if (modelId != bundledId) {
    for (final m in models) {
      if (m.id == modelId && m.isDownloaded(dir)) {
        pick = m;
        break;
      }
    }
  }
  pick ??= modelFor(language, models: models);
  if (pick == null || !pick.isDownloaded(dir)) {
    pick = null;
    for (final m in models) {
      if (m.supports(language) && m.isDownloaded(dir)) {
        pick = m;
        break;
      }
    }
  }
  if (pick == null) return null;
  if (pick.kind == 'funasr-llm') {
    // [config] is a placeholder — never instantiated when [funasr].
    return (config: null, selfPunctuating: true, funasr: true, id: pick.id);
  }
  return (
    config: pick.buildConfig(dir),
    selfPunctuating: pick.selfPunctuating,
    funasr: false,
    id: pick.id,
  );
}

/// Delete a model's directory after its files failed to load (corrupt or
/// truncated download): `isDownloaded` goes false again, so the background
/// punct/draft fetch re-downloads on the next launch and the settings page
/// offers the button for dedicated models. Build-time failures only — a
/// failure while decoding a segment never deletes data.
void purgeModelDir(String modelsDir, String id) {
  try {
    Directory(p.join(modelsDir, id)).deleteSync(recursive: true);
  } catch (_) {
    // Already gone / locked — leave it for the next attempt.
  }
}

final _upperAsciiRe = RegExp(r'[A-Z]');
final _lowerAsciiRe = RegExp(r'[a-z]');
final _sentenceStartRe = RegExp(r'(^\s*|[.!?]\s+)([a-z])');
final _pronounIRe = RegExp(r"\bi(?='(?:m|ve|ll|d)\b|\b)");

/// Convert all-caps streaming draft output (e.g. X-ASR English transducer) to
/// sentence case. Returns [text] unchanged when it already has lowercase ASCII
/// letters or contains no uppercase ASCII letters.
String normalizeDraftCase(String text) {
  if (!_upperAsciiRe.hasMatch(text) || _lowerAsciiRe.hasMatch(text)) {
    return text;
  }
  return text
      .toLowerCase()
      .replaceAllMapped(
          _sentenceStartRe, (m) => '${m[1]}${m[2]!.toUpperCase()}')
      .replaceAll(_pronounIRe, 'I');
}
