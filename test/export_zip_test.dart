import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:voloc/ui_common.dart';

void main() {
  test('exportEntryName prefixes date-time and sanitizes the title', () {
    expect(
      exportEntryName('a/b:c', DateTime(2026, 12, 12, 14, 30), '.txt'),
      '2026-12-12_1430_a_b_c.txt',
    );
  });

  test('uniqueZipName appends _2, _3… on collision', () {
    final used = <String>{};
    expect(uniqueZipName(used, 'x.txt'), 'x.txt');
    expect(uniqueZipName(used, 'x.txt'), 'x_2.txt');
    expect(uniqueZipName(used, 'x.txt'), 'x_3.txt');
  });

  test('buildExportZip packs entries into a readable zip', () async {
    final f = await buildExportZip({
      'a.txt': [1, 2],
      'b.txt': [3],
    }, dir: Directory.systemTemp);
    final archive = ZipDecoder().decodeBytes(f.readAsBytesSync());
    expect(archive.map((e) => e.name), containsAll(['a.txt', 'b.txt']));
    expect(archive.first.content, [1, 2]);
    f.deleteSync();
  });
}
