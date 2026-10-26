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
    id: 'sensevoice-yue',
    language: 'yue',
    kind: 'sensevoice',
    label: '',
    note: '',
    files: [
      DownloadFile('sensevoice-yue', 'model.int8.onnx', 'http://x/c', 10),
      DownloadFile('sensevoice-yue', 'tokens.txt', 'http://x/d', 5),
    ],
  );
  final parakeet = const DedicatedModel(
    id: 'parakeet-v3',
    language: 'en',
    kind: 'transducer',
    label: '',
    note: '',
    files: [
      DownloadFile('parakeet-v3', 'encoder.int8.onnx', 'http://x/e', 10),
      DownloadFile('parakeet-v3', 'decoder.int8.onnx', 'http://x/f', 5),
      DownloadFile('parakeet-v3', 'joiner.int8.onnx', 'http://x/g', 1),
      DownloadFile('parakeet-v3', 'tokens.txt', 'http://x/h', 1),
    ],
  );
  final whisper = const DedicatedModel(
    id: 'whisper-base-en',
    language: 'en',
    kind: 'whisper',
    label: '',
    note: '',
    selfPunctuating: true,
    files: [
      DownloadFile('whisper-base-en', 'base.en-encoder.int8.onnx', 'http://x/i', 10),
      DownloadFile('whisper-base-en', 'base.en-decoder.int8.onnx', 'http://x/j', 10),
      DownloadFile('whisper-base-en', 'base.en-tokens.txt', 'http://x/k', 1),
    ],
  );
  final models = [para, yue, parakeet, whisper];

  test('modelFor maps language + tier to the recommended model', () {
    expect(modelFor('zh', 'high', models: models)!.id, 'paraformer-zh');
    expect(modelFor('zh', 'low', models: models), isNull);
    expect(modelFor('yue', 'high', models: models)!.id, 'sensevoice-yue');
    expect(modelFor('yue', 'low', models: models), isNull);
    expect(modelFor('en', 'high', models: models)!.id, 'parakeet-v3');
    expect(modelFor('en', 'low', models: models)!.id, 'whisper-base-en');
  });

  test('zh high -> Paraformer; missing download -> SenseVoice(zh)', () {
    var cfg = resolveFinalConfig(tmp.path, 'zh', 'high', models: models);
    expect(cfg.config.model.senseVoice.model, contains('sensevoice'));
    expect(cfg.config.model.senseVoice.language, 'zh');
    expect(cfg.selfPunctuating, isFalse);

    download(para);
    cfg = resolveFinalConfig(tmp.path, 'zh', 'high', models: models);
    expect(cfg.config.model.paraformer.model, contains('paraformer-zh'));
    expect(cfg.selfPunctuating, isFalse);
  });

  test('zh low -> SenseVoice even when Paraformer is downloaded', () {
    download(para);
    final cfg = resolveFinalConfig(tmp.path, 'zh', 'low', models: models);
    expect(cfg.config.model.senseVoice.model, contains('sensevoice'));
  });

  test('yue high -> dedicated Cantonese model; low -> SenseVoice(yue)', () {
    var cfg = resolveFinalConfig(tmp.path, 'yue', 'high', models: models);
    expect(cfg.config.model.senseVoice.model, contains('sensevoice'));
    expect(cfg.config.model.senseVoice.language, 'yue');

    download(yue);
    cfg = resolveFinalConfig(tmp.path, 'yue', 'high', models: models);
    expect(cfg.config.model.senseVoice.model, contains('sensevoice-yue'));
    expect(cfg.selfPunctuating, isFalse); // needs the shared punct model
  });

  test('en high prefers Parakeet, falls back to Whisper, then SenseVoice', () {
    download(whisper);
    var cfg = resolveFinalConfig(tmp.path, 'en', 'high', models: models);
    expect(cfg.config.model.whisper.encoder, contains('whisper-base-en'));
    expect(cfg.selfPunctuating, isTrue); // Whisper needs no punct model

    download(parakeet);
    cfg = resolveFinalConfig(tmp.path, 'en', 'high', models: models);
    expect(cfg.config.model.transducer.encoder, contains('parakeet-v3'));
    expect(cfg.selfPunctuating, isFalse);
  });

  test('en low -> Whisper only; Parakeet ignored even when downloaded', () {
    download(parakeet);
    download(whisper);
    final cfg = resolveFinalConfig(tmp.path, 'en', 'low', models: models);
    expect(cfg.config.model.whisper.encoder, contains('whisper-base-en'));
  });

  test('incomplete download (wrong size) is ignored', () {
    touch('paraformer-zh/model.int8.onnx', 10);
    touch('paraformer-zh/tokens.txt', 4); // wrong size
    final cfg = resolveFinalConfig(tmp.path, 'zh', 'high', models: models);
    expect(cfg.config.model.senseVoice.model, contains('sensevoice'));
  });

  test('only Whisper is exempt from the external punctuation model', () {
    // No punct file on disk -> null either way (no native call needed).
    final sense = resolveFinalConfig(tmp.path, 'zh', 'high', models: models);
    expect(sense.selfPunctuating, isFalse);
    expect(createPunctuation(tmp.path), isNull); // punct not downloaded

    download(yue);
    final yueCfg = resolveFinalConfig(tmp.path, 'yue', 'high', models: models);
    expect(yueCfg.selfPunctuating, isFalse);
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
