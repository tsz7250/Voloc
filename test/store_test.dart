import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:voloc/transcript_store.dart';
import 'package:voloc/translation_service.dart' show SubtitleMode;

import 'path_provider_mock.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('append creates file lazily, then appends paragraphs', () async {
    mockPathProvider();
    final store = TranscriptStore();

    final path = await store.append(null, '第一段');
    expect(path.endsWith('.txt'), isTrue);
    expect(await store.read(path), '第一段');

    await store.append(path, '第二段');
    expect(await store.read(path), '第一段\n第二段');
  });

  test('list returns newest-first entries with content and parsed date',
      () async {
    mockPathProvider();
    final store = TranscriptStore();

    final p1 = await store.append(null, 'a');
    final p2 = await store.append(null, 'b');
    final entries = await store.list();

    expect(entries, hasLength(2));
    for (final e in entries) {
      expect(e.path == p1 || e.path == p2, isTrue);
      expect(e.title, matches(RegExp(r'\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}')));
      expect(e.content == 'a' || e.content == 'b', isTrue);
      // Date parsed from the filename, not the (equal) mtime.
      expect(e.modified, isNot(equals(DateTime(1970))));
    }
    // Newest first.
    expect(entries.first.path, p2);
  });

  test('rename sanitizes illegal characters and renames the file', () async {
    mockPathProvider();
    final store = TranscriptStore();

    final path = await store.append(null, 'x');
    store.rename(path, '我的/名稱:測試 ');

    final entries = await store.list();
    expect(entries, hasLength(1));
    expect(entries.single.title, '我的名稱測試');
    expect(entries.single.content, 'x');
  });

  test('saveLines rewrites the whole file, creating it when needed', () async {
    mockPathProvider();
    final store = TranscriptStore();

    final path = await store.saveLines(null, ['a', 'b']);
    expect(await store.read(path), 'a\nb');

    await store.saveLines(path, ['c']);
    expect(await store.read(path), 'c');
  });

  group('export sidecar', () {
    test('audioPath and metaPath swap the extension', () {
      expect(TranscriptStore.audioPath('/x/對話_1.txt'), '/x/對話_1.aac');
      expect(TranscriptStore.metaPath('/x/對話_1.txt'), '/x/對話_1.times');
    });

    test('raw PCM follows conversation rename and deletion', () async {
      mockPathProvider();
      final store = TranscriptStore();
      final path = await store.saveLines(null, ['text']);
      final pcm = File(TranscriptStore.pcmPath(path))..writeAsBytesSync([1, 2]);
      store.rename(path, 'raw audio');
      final renamed = (await store.list()).single.path;
      expect(pcm.existsSync(), isFalse);
      expect(File(TranscriptStore.pcmPath(renamed)).readAsBytesSync(), [1, 2]);
      store.delete(renamed);
      expect(File(TranscriptStore.pcmPath(renamed)).existsSync(), isFalse);
    });

    test('readMeta returns empty for missing and corrupt files', () async {
      mockPathProvider();
      final store = TranscriptStore();
      final path = await store.append(null, 'x');

      final meta = store.readMeta(path);
      expect(meta.audioSeconds, 0.0);
      expect(meta.starts, isEmpty);

      File(TranscriptStore.metaPath(path)).writeAsStringSync('not json');
      final bad = store.readMeta(path);
      expect(bad.audioSeconds, 0.0);
      expect(bad.starts, isEmpty);
    });

    test('writeMeta keeps starts aligned with txt lines', () async {
      mockPathProvider();
      final store = TranscriptStore();
      final path = await store.append(null, 'a');
      await store.append(path, 'b');
      store.writeMeta(path, audioSeconds: 0.0, starts: [0.0, 12.5, null]);

      final meta = store.readMeta(path);
      expect(meta.starts, [0.0, 12.5, null]);
    });

    test('setAudioSeconds updates the duration only', () async {
      mockPathProvider();
      final store = TranscriptStore();
      final path = await store.append(null, 'a');
      store.writeMeta(path, audioSeconds: 0.0, starts: [3.0]);

      store.setAudioSeconds(path, 45.5);
      final meta = store.readMeta(path);
      expect(meta.audioSeconds, 45.5);
      expect(meta.starts, [3.0]);
    });

    test('delete removes audio and meta sidecars', () async {
      mockPathProvider();
      final store = TranscriptStore();
      final path = await store.append(null, 'x');
      final aac = File(TranscriptStore.audioPath(path))
        ..writeAsStringSync('a');
      final times = File(TranscriptStore.metaPath(path))
        ..writeAsStringSync('{}');

      store.delete(path);
      expect(aac.existsSync(), isFalse);
      expect(times.existsSync(), isFalse);
    });

    test('rename moves audio and meta sidecars', () async {
      mockPathProvider();
      final store = TranscriptStore();
      final path = await store.append(null, 'x');
      File(TranscriptStore.audioPath(path)).writeAsStringSync('a');
      File(TranscriptStore.metaPath(path)).writeAsStringSync('{}');

      store.rename(path, '新名稱');
      expect(File(TranscriptStore.audioPath(path)).existsSync(), isFalse);
      final renamedAac =
          File(p.setExtension(p.join(p.dirname(path), '新名稱.txt'), '.aac'));
      expect(renamedAac.existsSync(), isTrue);
    });

    test('translation sidecar round-trips with nulls and language', () async {
      mockPathProvider();
      final store = TranscriptStore();
      final path = await store.append(null, 'a');

      store.writeTrans(path,
          language: 'en', translations: ['Hello', null, '']);
      final trans = store.readTrans(path);
      expect(trans.language, 'en');
      expect(trans.translations, ['Hello', null, '']);
    });

    test('readTrans returns empty for missing and corrupt files', () async {
      mockPathProvider();
      final store = TranscriptStore();
      final path = await store.append(null, 'x');

      final empty = store.readTrans(path);
      expect(empty.language, isNull);
      expect(empty.translations, isEmpty);

      File(TranscriptStore.transPath(path)).writeAsStringSync('not json');
      final bad = store.readTrans(path);
      expect(bad.language, isNull);
      expect(bad.translations, isEmpty);
    });

    test('translation sidecar follows rename and deletion', () async {
      mockPathProvider();
      final store = TranscriptStore();
      final path = await store.append(null, 'x');
      store.writeTrans(path, language: 'en', translations: ['hi']);

      store.rename(path, '雙語');
      expect(File(TranscriptStore.transPath(path)).existsSync(), isFalse);
      final renamed = (await store.list()).single.path;
      expect(store.readTrans(renamed).translations, ['hi']);

      store.delete(renamed);
      expect(File(TranscriptStore.transPath(renamed)).existsSync(), isFalse);
    });

    test('readExportLines formats source, translation (with fallback) and bilingual',
        () async {
      mockPathProvider();
      final store = TranscriptStore();
      final path = await store.append(null, '你好');
      await store.append(path, '再見');
      store.writeTrans(path, language: 'zh', translations: ['Hello', null]);

      final (srcLines, srcExtra) =
          await store.readExportLines(path, SubtitleMode.source);
      expect(srcLines, ['你好', '再見']);
      expect(srcExtra, isEmpty);

      final (trLines, trExtra) =
          await store.readExportLines(path, SubtitleMode.translation);
      expect(trLines, ['Hello', '再見']);
      expect(trExtra, isEmpty);

      final (biLines, biExtra) =
          await store.readExportLines(path, SubtitleMode.bilingual);
      expect(biLines, ['你好', '再見']);
      expect(biExtra, ['Hello', null]);
    });
  });

  test('list picks up file changes despite the content cache', () async {
    mockPathProvider();
    final store = TranscriptStore();

    final path = await store.append(null, '第一段');
    expect((await store.list()).first.content, '第一段');

    // Append grows the file; saveLines rewrites it. Both must invalidate.
    await store.append(path, '第二段');
    expect((await store.list()).first.content, '第一段\n第二段');
    await store.saveLines(path, ['全新內容']);
    expect((await store.list()).first.content, '全新內容');

    store.delete(path);
    expect(await store.list(), isEmpty);
  });

  group('timed text', () {
    test('formatTimestamp pads mm:ss and rolls to hours', () {
      expect(formatTimestamp(0), '00:00');
      expect(formatTimestamp(83.4), '01:23');
      expect(formatTimestamp(3600), '1:00:00');
      expect(formatTimestamp(3723.9), '1:02:03');
    });

    test('buildTimedText tags lines with known times only', () {
      final out = buildTimedText(
        ['你好', '世界', '無時間'],
        [0.0, 65.0, null],
      );
      expect(out, '[00:00] 你好\n[01:05] 世界\n無時間');
    });

    test('buildTimedText indents bilingual continuations under the text',
        () {
      final out = buildTimedText(
        ['你好', '無時間'],
        [0.0, null],
        extra: ['Hello', null],
      );
      expect(out, '[00:00] 你好\n        Hello\n無時間');
    });
  });
}
