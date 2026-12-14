import 'dart:io';

import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:voloc/asr_models.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tmp;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('asr_models_test');
  });

  tearDown(() {
    tmp.deleteSync(recursive: true);
  });

  test('DPDFNet uses conservative offline configuration', () {
    final cfg = dpdfnetConfig(tmp.path);
    expect(kDenoiseMode, 'dpdfnet');
    expect(cfg.model.dpdfnet.model, p.join(tmp.path, kDpdfnetModelFile));
    expect(cfg.model.dpdfnet.attenuationLimitDb, 12);
    expect(cfg.model.numThreads, 1);
    expect(cfg.model.debug, isFalse);
  });

  void touch(String rel, int size) {
    final f = File(p.join(tmp.path, rel));
    f.createSync(recursive: true);
    f.writeAsBytesSync(List.filled(size, 1));
  }

  void download(DedicatedModel m) {
    for (final f in m.files) {
      touch('${m.id}/${f.name}', f.sizeBytes);
    }
  }

  final para = const DedicatedModel(
    id: 'paraformer-zh',
    language: 'zh',
    kind: 'paraformer',
    label: '',
    note: '',
    files: [
      DownloadFile('paraformer-zh', 'model.int8.onnx', 'http://x/a', 10),
      DownloadFile('paraformer-zh', 'tokens.txt', 'http://x/b', 5),
    ],
  );
  final yue = const DedicatedModel(
    id: 'funasr-nano',
    language: 'zh',
    kind: 'funasr-llm',
    label: '',
    note: '',
    selfPunctuating: true,
    files: [
      DownloadFile('funasr-nano', 'funasr-encoder-f16.gguf', 'http://x/n1', 10),
      DownloadFile('funasr-nano', 'qwen3-0.6b-q4km.gguf', 'http://x/n2', 5),
    ],
  );
  final parakeet = const DedicatedModel(
    id: 'parakeet-v2',
    language: 'en',
    kind: 'transducer',
    label: '',
    note: '',
    files: [
      DownloadFile('parakeet-v2', 'encoder.int8.onnx', 'http://x/e', 10),
      DownloadFile('parakeet-v2', 'decoder.int8.onnx', 'http://x/f', 5),
      DownloadFile('parakeet-v2', 'joiner.int8.onnx', 'http://x/g', 1),
      DownloadFile('parakeet-v2', 'tokens.txt', 'http://x/h', 1),
    ],
  );
  final moonshine = const DedicatedModel(
    id: 'moonshine-v2-en',
    language: 'en',
    kind: 'moonshine2',
    label: '',
    note: '',
    selfPunctuating: true,
    files: [
      DownloadFile('moonshine-v2-en', 'encoder_model.ort', 'http://x/m1', 10),
      DownloadFile('moonshine-v2-en', 'decoder_model_merged.ort', 'http://x/m2', 10),
      DownloadFile('moonshine-v2-en', 'tokens.txt', 'http://x/m3', 1),
    ],
  );
  final models = [para, yue, parakeet, moonshine];

  // The draft upgrade fixtures mirror the real DownloadFile names/sizes.
  final draftZh2025 = draftModels.firstWhere((m) => m.id == 'draft-zh-2025');
  final draftEnXasr = draftModels.firstWhere((m) => m.id == 'draft-en-xasr');

  test('modelFor returns the per-language recommendation', () {
    expect(modelFor('zh', models: models)!.id, 'funasr-nano');
    expect(modelFor('yue', models: models), isNull); // fixture has no yue model
    expect(modelFor('yue')!.id, 'wenet-yue'); // real registry
    expect(modelFor('en', models: models)!.id, 'parakeet-v2');
    expect(modelFor('fr', models: models), isNull);
  });

  test('supports() matches the single language and rejects others', () {
    expect(para.supports('zh'), isTrue);
    expect(para.supports('en'), isFalse);
    expect(punctModel.supports('zh'), isFalse); // punct 永遠不匹配語言
  });

  test('yue: wenet-yue resolves to the wenet CTC config; null before it', () {
    final wenet = const DedicatedModel(
      id: 'wenet-yue',
      language: 'yue',
      kind: 'wenet-ctc',
      label: '',
      note: '',
      files: [
        DownloadFile('wenet-yue', 'model.int8.onnx', 'http://x/w1', 10),
        DownloadFile('wenet-yue', 'tokens.txt', 'http://x/w2', 5),
      ],
    );
    expect(resolveFinalConfig(tmp.path, 'yue', 'wenet-yue', models: [wenet]),
        isNull);

    download(wenet);
    final cfg =
        resolveFinalConfig(tmp.path, 'yue', 'wenet-yue', models: [wenet])!;
    expect(cfg.config!.model.wenetCtc.model, contains('wenet-yue'));
    expect(cfg.selfPunctuating, isFalse);
  });

  test('missing download yields null; download switches it', () {
    expect(resolveFinalConfig(tmp.path, 'zh', 'paraformer-zh', models: models),
        isNull);

    download(para);
    final cfg =
        resolveFinalConfig(tmp.path, 'zh', 'paraformer-zh', models: models)!;
    expect(cfg.config!.model.paraformer.model, contains('paraformer-zh'));
    expect(cfg.selfPunctuating, isFalse);
    expect(cfg.id, 'paraformer-zh'); // purge target when load fails
  });

  test("legacy 'bundled' choice falls to a downloaded same-language model", () {
    download(para);
    final cfg = resolveFinalConfig(tmp.path, 'zh', 'bundled', models: models)!;
    expect(cfg.config!.model.paraformer.model, contains('paraformer-zh'));
  });

  test('zh: funasr-nano resolves to the FFI path; missing download is null',
      () {
    expect(resolveFinalConfig(tmp.path, 'zh', 'funasr-nano', models: models),
        isNull);

    download(yue); // yue fixture now is the funasr-nano model
    final cfg =
        resolveFinalConfig(tmp.path, 'zh', 'funasr-nano', models: models)!;
    expect(cfg.funasr, isTrue);
    expect(cfg.selfPunctuating, isTrue);
    expect(cfg.id, 'funasr-nano');
  });

  test('en: moonshine choice self-punctuates; parakeet ignored unless chosen',
      () {
    download(parakeet);
    download(moonshine);
    var cfg = resolveFinalConfig(
        tmp.path, 'en', 'moonshine-v2-en', models: models)!;
    expect(cfg.config!.model.moonshine.mergedDecoder,
        contains('moonshine-v2-en'));
    expect(cfg.selfPunctuating, isTrue); // Moonshine needs no punct model

    cfg = resolveFinalConfig(tmp.path, 'en', 'parakeet-v2', models: models)!;
    expect(cfg.config!.model.transducer.encoder, contains('parakeet-v2'));
    expect(cfg.selfPunctuating, isFalse);
  });

  test('missing moonshine download yields null (en)', () {
    expect(
        resolveFinalConfig(
            tmp.path, 'en', 'moonshine-v2-en', models: models),
        isNull);
  });

  test('en: chosen-but-missing model falls back to another downloaded en model',
      () {
    download(moonshine);
    final cfg = resolveFinalConfig(
        tmp.path, 'en', 'parakeet-v2', models: models)!;
    expect(cfg.config!.model.moonshine.mergedDecoder,
        contains('moonshine-v2-en'));
    expect(cfg.funasr, isFalse);
  });

  test('en: persisted bundled choice resolves to the recommended model', () {
    download(moonshine);
    final cfg =
        resolveFinalConfig(tmp.path, 'en', 'bundled', models: models)!;
    expect(cfg.config!.model.moonshine.mergedDecoder,
        contains('moonshine-v2-en'));
  });

  test('incomplete download (wrong size) is ignored', () {
    touch('paraformer-zh/model.int8.onnx', 10);
    touch('paraformer-zh/tokens.txt', 4); // wrong size
    expect(resolveFinalConfig(tmp.path, 'zh', 'paraformer-zh', models: models),
        isNull);
  });

  test('self-punctuating models are exempt from the punct model', () {
    // No punct file on disk -> null either way (no native call needed).
    download(para);
    final paraCfg =
        resolveFinalConfig(tmp.path, 'zh', 'paraformer-zh', models: models)!;
    expect(paraCfg.selfPunctuating, isFalse);
    expect(createPunctuation(tmp.path), isNull); // punct not downloaded

    download(yue);
    final nanoCfg =
        resolveFinalConfig(tmp.path, 'zh', 'funasr-nano', models: models)!;
    expect(nanoCfg.selfPunctuating, isTrue);
  });

  test('punctModel is downloadable as a standalone unit and not an ASR model',
      () {
    expect(punctModel.language, isEmpty); // never matches a language filter
    expect(punctModel.isDownloaded(tmp.path), isFalse);
    touch('punct/model.onnx', punctFile.sizeBytes);
    expect(punctModel.isDownloaded(tmp.path), isTrue);
    // Downloading punct alone must not change ASR model resolution.
    expect(resolveFinalConfig(tmp.path, 'zh', 'high', models: models), isNull);
  });

  test('purgeModelDir deletes the model directory and tolerates absence', () {
    download(para);
    expect(Directory(p.join(tmp.path, 'paraformer-zh')).existsSync(), isTrue);
    purgeModelDir(tmp.path, 'paraformer-zh');
    expect(Directory(p.join(tmp.path, 'paraformer-zh')).existsSync(), isFalse);
    // Missing dir — no throw.
    purgeModelDir(tmp.path, 'paraformer-zh');
  });

  test('draftModelFor picks per-language upgrades; every app language covered',
      () {
    expect(draftModelFor('zh')!.id, 'draft-zh-2025');
    expect(draftModelFor('en')!.id, 'draft-en-xasr');
    // yue re-decodes the final WSYue model — same id, no separate download.
    expect(draftModelFor('yue')!.id, 'wenet-yue');
    expect(draftModelFor('yue')!.kind, 'wenet-ctc-redecode');
    expect(draftModelFor('yue')!.files, wenetYue.files);
  });

  test('onboardingTargets: chosen models + drafts; punct only when needed',
      () {
    // All chosen models self-punctuate — no punct model, one draft per
    // selected language.
    var t = onboardingTargets({'zh', 'en'},
        const {'zh': 'funasr-nano', 'en': 'moonshine-v2-en'},
        models: models, drafts: [draftZh2025, draftEnXasr]);
    expect(t.map((m) => m.id),
        ['funasr-nano', 'moonshine-v2-en', 'draft-zh-2025', 'draft-en-xasr']);

    // A model without its own punctuation pulls in the shared punct model.
    t = onboardingTargets(const {'zh'}, const {'zh': 'paraformer-zh'},
        models: models, drafts: [draftZh2025]);
    expect(
        t.map((m) => m.id), ['paraformer-zh', 'punct', 'draft-zh-2025']);

    // Punct already on disk (modelsDir given) — not listed again.
    touch('punct/model.onnx', punctFile.sizeBytes);
    t = onboardingTargets(const {'zh'}, const {'zh': 'paraformer-zh'},
        models: models, drafts: [draftZh2025], modelsDir: tmp.path);
    expect(t.map((m) => m.id), ['paraformer-zh', 'draft-zh-2025']);
  });

  test('onboardingTargets: empty selection and real-registry shapes', () {
    expect(onboardingTargets(const {}, const {}, models: models), isEmpty);
    // Registry models without their own punctuation must not bundle the
    // shared punct file (it is a separate download unit with its own card).
    for (final m in dedicatedModels) {
      if (!m.selfPunctuating) {
        expect(m.files.where((f) => f.dir == 'punct'), isEmpty,
            reason: '${m.id} must not bundle the punct file');
      }
    }
  });

  test('draftConfig: null until the upgrade is downloaded', () {
    expect(draftConfig(tmp.path, language: 'zh'), (online: null, offline: null));

    download(draftZh2025);
    final cfg = draftConfig(tmp.path, language: 'zh').online!;
    expect(cfg.model.transducer.encoder, contains('draft-zh-2025'));
    expect(cfg.model.modelType, 'zipformer2');
    // Power: the streaming draft runs on one core (see draftConfigFor).
    expect(cfg.model.numThreads, 1);
    expect(cfg.blankPenalty, 0.0);
  });

  test('draftConfig: X-ASR en carries the blank penalty', () {
    download(draftEnXasr);
    final cfg = draftConfig(tmp.path, language: 'en').online!;
    expect(cfg.model.transducer.encoder, contains('draft-en-xasr'));
    expect(cfg.blankPenalty, 1.5);
  });

  test('draftConfig: yue re-decodes the final WSYue model (offline shape)',
      () {
    final yueDraft = draftModelFor('yue')!;
    expect(draftConfig(tmp.path, language: 'yue'), (online: null, offline: null));

    download(yueDraft);
    final cfg = draftConfig(tmp.path, language: 'yue');
    expect(cfg.online, isNull);
    final offline = cfg.offline!;
    expect(offline.model.wenetCtc.model, contains('wenet-yue'));
    expect(offline.model.tokens, contains('wenet-yue'));
  });

  test('draftRedecodeDue: instant start, paces on decode wall, skips tail',
      () {
    // First update fires after 1s of fresh audio.
    expect(draftRedecodeDue(1.0, 0, 5), isTrue);
    expect(draftRedecodeDue(0.9, 0, 5), isFalse);
    // A slow decode stretches the next gap (1.2 × wall).
    expect(draftRedecodeDue(2.4, 2.0, 10), isTrue);
    expect(draftRedecodeDue(2.3, 2.0, 10), isFalse);
    // Near the segment tail pass 2 takes over — stop re-decoding.
    expect(draftRedecodeDue(10, 0, 28), isFalse);
    expect(draftRedecodeDue(10, 0, 27.9), isTrue);
  });

  test('draftFeedDue: feeds speech, the flip chunk, and a 1s tail only', () {
    expect(draftFeedDue(true, 0, 2600), isTrue);
    // The VAD flip chunk can still carry the final words — it feeds.
    expect(draftFeedDue(false, 0, 2600), isTrue);
    expect(draftFeedDue(false, 13000, 2600), isTrue);
    // Past 1s of silence the gate closes — silence decodes nothing.
    expect(draftFeedDue(false, 15600, 2600), isFalse);
    expect(draftFeedDue(false, 40000, 2600), isFalse);
  });

  test('incomplete draft download yields no draft', () {
    touch('draft-zh-2025/encoder.int8.onnx', 10);
    touch('draft-zh-2025/tokens.txt', 4); // wrong size
    expect(draftConfig(tmp.path, language: 'zh'), (online: null, offline: null));
  });

  test('normalizeDraftCase: all-caps English to sentence case, keeps mixed',
      () {
    expect(normalizeDraftCase(''), '');
    expect(normalizeDraftCase('你好世界'), '你好世界');
    expect(normalizeDraftCase('HELLO WORLD'), 'Hello world');
    expect(normalizeDraftCase('  HELLO WORLD'), '  Hello world');
    expect(normalizeDraftCase("I THINK I'M GOING TO DO IT"),
        "I think I'm going to do it");
    expect(normalizeDraftCase("I'VE SEEN IT. I'LL GO! I'D LIKE THAT?"),
        "I've seen it. I'll go! I'd like that?");
    expect(normalizeDraftCase('THIS IS IN IT AND HI'), 'This is in it and hi');
    expect(normalizeDraftCase('今天討論 API 設計'), '今天討論 api 設計');
    // Already has lowercase letters — pass through untouched.
    expect(normalizeDraftCase('Hello World from Google'),
        'Hello World from Google');
  });

  mainSplitTests();
}

/// Tone (amp > 0) / silence (amp == 0) segments, concatenated.
Float32List buildSignal(List<(double, double)> parts, {int rate = 16000}) {
  final out = <double>[];
  for (final (secs, amp) in parts) {
    final n = (secs * rate).round();
    for (var i = 0; i < n; i++) {
      out.add(amp == 0 ? 0 : amp * sin(2 * pi * 220 * i / rate));
    }
  }
  return Float32List.fromList(out);
}

void mainSplitTests() {
  test('splitLongSegment: cut lands inside the energy valley', () {
    // 40s speech with a 1.2s silence at 29.0-30.2s (inside the 2s search
    // zone before the 30s deadline). No directory needed — pure function.
    final s = buildSignal([(29, 0.5), (1.2, 0), (9.8, 0.5)]);
    final cuts = splitLongSegment(s);
    expect(cuts, hasLength(1));
    final cutSecs = cuts.first / 16000;
    expect(cutSecs, greaterThanOrEqualTo(29.0));
    expect(cutSecs, lessThanOrEqualTo(30.2));
    var prev = 0;
    for (final c in [...cuts, s.length]) {
      expect((c - prev) / 16000, lessThanOrEqualTo(31.0));
      prev = c;
    }
  });

  test('splitLongSegment: constant tone still keeps pieces within bounds',
      () {
    final s = buildSignal([(100, 0.5)]);
    final cuts = splitLongSegment(s);
    expect(cuts, hasLength(3));
    var prev = 0;
    for (final c in [...cuts, s.length]) {
      expect((c - prev) / 16000, lessThanOrEqualTo(31.0));
      prev = c;
    }
  });

  test('splitLongSegment: tail under 1s folds back (no split)', () {
    // 30.6s with silence from 29.6s — cut would leave a 0.85s tail.
    final s = buildSignal([(29.6, 0.5), (1.0, 0)]);
    expect(splitLongSegment(s), isEmpty);
  });

  test('splitLongSegment: segments within the limit are untouched', () {
    expect(splitLongSegment(buildSignal([(20, 0.5)])), isEmpty);
    expect(splitLongSegment(buildSignal([(30, 0.5)])), isEmpty);
  });

  // ── pcmWindows ──

  /// int16-LE samples → PCM16 bytes (little-endian).
  Uint8List pcm(List<int> samples) {
    final out = Uint8List(samples.length * 2);
    final data = ByteData.sublistView(out);
    for (var i = 0; i < samples.length; i++) {
      data.setInt16(i * 2, samples[i], Endian.little);
    }
    return out;
  }

  test('pcmWindows: empty chunk yields no windows and no pending', () {
    final pending = <double>[];
    expect(pcmWindows(Uint8List(0), pending), isEmpty);
    expect(pending, isEmpty);
  });

  test('pcmWindows: a full window is extracted', () {
    final pending = <double>[];
    final windows = pcmWindows(pcm(List.filled(512, 100)), pending);
    expect(windows.length, 1);
    expect(windows.first.length, 512);
    expect(windows.first.first, closeTo(100 / 32768, 1e-6));
    expect(pending, isEmpty);
  });

  test('pcmWindows: partial window stays pending for the next chunk', () {
    final pending = <double>[];
    expect(pcmWindows(pcm(List.filled(1000, 0)), pending).length, 1);
    expect(pending.length, 488);
    // 488 + 24 completes exactly one window; the next 24 only accumulate.
    expect(pcmWindows(pcm(List.filled(24, 0)), pending).length, 1);
    expect(pending, isEmpty);
    expect(pcmWindows(pcm(List.filled(24, 0)), pending).length, 0);
    expect(pending.length, 24);
  });

  test('pcmWindows: trailing odd byte is dropped', () {
    final pending = <double>[];
    final bytes = Uint8List(3); // 1 sample + 1 stray byte
    ByteData.sublistView(bytes).setInt16(0, 1000, Endian.little);
    final windows = pcmWindows(bytes, pending);
    expect(windows, isEmpty);
    expect(pending.length, 1);
    expect(pending.first, closeTo(1000 / 32768, 1e-6));
  });

  test('pcmWindows: chunks smaller than a window accumulate', () {
    final pending = <double>[];
    expect(pcmWindows(pcm(List.filled(300, 0)), pending), isEmpty);
    expect(pcmWindows(pcm(List.filled(300, 0)), pending).length, 1);
    expect(pending.length, 88);
  });
}
