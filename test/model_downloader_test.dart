import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:voloc/asr_models.dart';
import 'package:voloc/model_downloader.dart';

void main() {
  late Directory tmp;
  const fileA = DownloadFile('m', 'a.bin', 'https://example.com/a.bin', 100);
  const fileB = DownloadFile('m', 'b.bin', 'https://example.com/b.bin', 300);
  const model = DedicatedModel(
    id: 'm',
    language: 'zh',
    kind: 'paraformer',
    label: 'M',
    note: '',
    files: [fileA, fileB],
  );

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('dl_progress');
    addTearDown(() => tmp.deleteSync(recursive: true));
  });

  void writeFile(String name, int size) {
    final f = File(p.join(tmp.path, 'm', name));
    f.createSync(recursive: true);
    f.writeAsBytesSync(List.filled(size, 0));
  }

  test('nothing on disk → fraction follows the live fractions', () {
    final frac = aggregateDownloadFraction(model, tmp.path, {'m/a.bin': 0.5});
    expect(frac, closeTo(50 / 400, 1e-9));
  });

  test('completed files count fully regardless of live fractions', () {
    writeFile('a.bin', 100);
    final frac = aggregateDownloadFraction(model, tmp.path, {'m/a.bin': 0.1});
    expect(frac, closeTo(100 / 400, 1e-9));
  });

  test('wrong-size file on disk does not count as done', () {
    writeFile('a.bin', 42);
    final frac = aggregateDownloadFraction(model, tmp.path, const {});
    expect(frac, 0);
  });

  test('all files present → 1.0', () {
    writeFile('a.bin', 100);
    writeFile('b.bin', 300);
    expect(aggregateDownloadFraction(model, tmp.path, const {}), 1.0);
  });

  test('live fractions are clamped to 0..1', () {
    expect(
        aggregateDownloadFraction(model, tmp.path, {'m/b.bin': 1.5}),
        closeTo(300 / 400, 1e-9));
    expect(
        aggregateDownloadFraction(model, tmp.path, {'m/b.bin': -2.0}), 0);
  });

  test('foldProgress with no old entry always returns one', () {
    final prog = foldProgress(model, tmp.path, const {}, 'a.bin', null);
    expect(prog, isNotNull);
    expect(prog!.fraction, 0);
    expect(prog.downloadedBytes, 0);
    expect(prog.totalBytes, 400);
    expect(prog.modelId, 'm');
    expect(prog.currentFile, 'a.bin');
  });

  test('foldProgress returns null when nothing changed', () {
    writeFile('a.bin', 100);
    final first = foldProgress(model, tmp.path, const {}, 'a.bin', null);
    final again = foldProgress(model, tmp.path, const {}, 'a.bin', first);
    expect(again, isNull);
  });

  test('foldProgress returns a new entry when progress advances', () {
    final old = foldProgress(model, tmp.path, const {}, 'a.bin', null);
    final next = foldProgress(model, tmp.path, {'m/b.bin': 0.5}, 'b.bin', old);
    expect(next, isNotNull);
    expect(next!.fraction, closeTo(150 / 400, 1e-9));
    expect(next.downloadedBytes, 150);
    expect(next.currentFile, 'b.bin');
  });
}
