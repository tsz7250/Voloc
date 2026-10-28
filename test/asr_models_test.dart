import 'dart:io';

import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:transcript_app/asr_models.dart';
import 'package:transcript_app/asr_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tmp;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('asr_models_test');
  });

  tearDown(() {
    tmp.deleteSync(recursive: true);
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
    expect(modelFor('en', models: models)!.id, 'moonshine-v2-en');
    expect(modelFor('fr', models: models), isNull);
  });

  test('supports() matches the single language and rejects others', () {
    expect(para.supports('zh'), isTrue);
    expect(para.supports('en'), isFalse);
    expect(punctModel.supports('zh'), isFalse); // punct 永遠不匹配語言
  });

  test('yue: wenet-yue resolves to the wenet CTC config; fallback is bundled',
      () {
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
    var cfg = resolveFinalConfig(tmp.path, 'yue', 'wenet-yue',
        models: [wenet]);
    expect(cfg.config.model.senseVoice.model, contains('sensevoice'));
    expect(cfg.selfPunctuating, isFalse);

    download(wenet);
    cfg = resolveFinalConfig(tmp.path, 'yue', 'wenet-yue', models: [wenet]);
    expect(cfg.config.model.wenetCtc.model, contains('wenet-yue'));
    expect(cfg.selfPunctuating, isFalse);
  });

  test('missing download falls back to SenseVoice; download switches it', () {
    var cfg =
        resolveFinalConfig(tmp.path, 'zh', 'paraformer-zh', models: models);
    expect(cfg.config.model.senseVoice.model, contains('sensevoice'));
    expect(cfg.config.model.senseVoice.language, 'zh');
    expect(cfg.selfPunctuating, isFalse);

    download(para);
    cfg = resolveFinalConfig(tmp.path, 'zh', 'paraformer-zh', models: models);
    expect(cfg.config.model.paraformer.model, contains('paraformer-zh'));
    expect(cfg.selfPunctuating, isFalse);
  });

  test('explicit bundled choice ignores downloaded models', () {
    download(para);
    final cfg = resolveFinalConfig(tmp.path, 'zh', 'bundled', models: models);
    expect(cfg.config.model.senseVoice.model, contains('sensevoice'));
  });

  test('zh: funasr-nano resolves to the FFI path; missing download falls back',
      () {
    var cfg = resolveFinalConfig(tmp.path, 'zh', 'funasr-nano', models: models);
    expect(cfg.funasr, isFalse); // not downloaded yet
    expect(cfg.config.model.senseVoice.model, contains('sensevoice'));

    download(yue); // yue fixture now is the funasr-nano model
    cfg = resolveFinalConfig(tmp.path, 'zh', 'funasr-nano', models: models);
    expect(cfg.funasr, isTrue);
    expect(cfg.selfPunctuating, isTrue);
  });

  test('en: moonshine choice self-punctuates; parakeet ignored unless chosen',
      () {
    download(parakeet);
    download(moonshine);
    var cfg = resolveFinalConfig(
        tmp.path, 'en', 'moonshine-v2-en', models: models);
    expect(cfg.config.model.moonshine.mergedDecoder,
        contains('moonshine-v2-en'));
    expect(cfg.selfPunctuating, isTrue); // Moonshine needs no punct model

    cfg = resolveFinalConfig(tmp.path, 'en', 'parakeet-v2', models: models);
    expect(cfg.config.model.transducer.encoder, contains('parakeet-v2'));
    expect(cfg.selfPunctuating, isFalse);
  });

  test('missing moonshine download falls back to SenseVoice(en)', () {
    final cfg = resolveFinalConfig(
        tmp.path, 'en', 'moonshine-v2-en', models: models);
    expect(cfg.config.model.senseVoice.model, contains('sensevoice'));
  });

  test('en: chosen-but-missing model falls back to another downloaded en model',
      () {
    download(moonshine);
    final cfg = resolveFinalConfig(
        tmp.path, 'en', 'parakeet-v2', models: models);
    expect(cfg.config.model.moonshine.mergedDecoder,
        contains('moonshine-v2-en'));
    expect(cfg.funasr, isFalse);
  });

  test('en: persisted bundled choice resolves to the recommended model', () {
    download(moonshine);
    final cfg = resolveFinalConfig(tmp.path, 'en', 'bundled', models: models);
    expect(cfg.config.model.moonshine.mergedDecoder,
        contains('moonshine-v2-en'));
  });

  test('incomplete download (wrong size) is ignored', () {
    touch('paraformer-zh/model.int8.onnx', 10);
    touch('paraformer-zh/tokens.txt', 4); // wrong size
    final cfg =
        resolveFinalConfig(tmp.path, 'zh', 'paraformer-zh', models: models);
    expect(cfg.config.model.senseVoice.model, contains('sensevoice'));
  });

  test('self-punctuating models are exempt from the punct model', () {
    // No punct file on disk -> null either way (no native call needed).
    final sense =
        resolveFinalConfig(tmp.path, 'zh', 'paraformer-zh', models: models);
    expect(sense.selfPunctuating, isFalse);
    expect(createPunctuation(tmp.path), isNull); // punct not downloaded

    download(yue);
    final nanoCfg =
        resolveFinalConfig(tmp.path, 'zh', 'funasr-nano', models: models);
    expect(nanoCfg.selfPunctuating, isTrue);
  });

  test('punctModel is downloadable as a standalone unit and not an ASR model',
      () {
    expect(punctModel.language, isEmpty); // never matches a language filter
    expect(punctModel.isDownloaded(tmp.path), isFalse);
    touch('punct/model.onnx', punctFile.sizeBytes);
    expect(punctModel.isDownloaded(tmp.path), isTrue);
    // Downloading punct alone must not change ASR model resolution.
    final cfg = resolveFinalConfig(tmp.path, 'zh', 'high', models: models);
    expect(cfg.config.model.senseVoice.model, contains('sensevoice'));
  });

  test('draftModelFor picks per-language upgrades; every app language covered',
      () {
    expect(draftModelFor('zh')!.id, 'draft-zh-2025');
    expect(draftModelFor('en')!.id, 'draft-en-xasr');
    expect(draftModelFor('yue')!.id, 'draft-yue-para');
  });

  test('draftConfig: bundled fallback until the upgrade is downloaded', () {
    var cfg = draftConfig(tmp.path, language: 'zh');
    expect(cfg.model.transducer.encoder, contains('zipformer'));
    expect(cfg.model.modelType, 'zipformer');
    expect(cfg.blankPenalty, 0.0);

    download(draftZh2025);
    cfg = draftConfig(tmp.path, language: 'zh');
    expect(cfg.model.transducer.encoder, contains('draft-zh-2025'));
    expect(cfg.model.modelType, 'zipformer2');
    expect(cfg.blankPenalty, 0.0);
  });

  test('draftConfig: X-ASR en carries the blank penalty', () {
    download(draftEnXasr);
    final cfg = draftConfig(tmp.path, language: 'en');
    expect(cfg.model.transducer.encoder, contains('draft-en-xasr'));
    expect(cfg.blankPenalty, 1.5);
  });

  test('draftConfig: yue uses the streaming paraformer', () {
    final yueDraft = draftModels.firstWhere((m) => m.id == 'draft-yue-para');
    var cfg = draftConfig(tmp.path, language: 'yue');
    expect(cfg.model.paraformer.encoder, ''); // bundled until downloaded

    download(yueDraft);
    cfg = draftConfig(tmp.path, language: 'yue');
    expect(cfg.model.paraformer.encoder, contains('draft-yue-para'));
    expect(cfg.model.paraformer.decoder, contains('draft-yue-para'));
  });

  test('incomplete draft download falls back to the bundled model', () {
    touch('draft-zh-2025/encoder.int8.onnx', 10);
    touch('draft-zh-2025/tokens.txt', 4); // wrong size
    final cfg = draftConfig(tmp.path, language: 'zh');
    expect(cfg.model.transducer.encoder, contains('zipformer/'));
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
}
