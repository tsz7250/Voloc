import 'package:flutter_test/flutter_test.dart';

import 'package:transcript_app/transcript_store.dart';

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

  test('rewriteLine replaces and deletes lines', () async {
    mockPathProvider();
    final store = TranscriptStore();

    final path = await store.append(null, 'a\nb\nc');
    store.rewriteLine(path, 1, 'B');
    expect(await store.read(path), 'a\nB\nc');

    store.rewriteLine(path, 0, null);
    expect(await store.read(path), 'B\nc');
  });

  test('saveLines rewrites the whole file, creating it when needed', () async {
    mockPathProvider();
    final store = TranscriptStore();

    final path = await store.saveLines(null, ['a', 'b']);
    expect(await store.read(path), 'a\nb');

    await store.saveLines(path, ['c']);
    expect(await store.read(path), 'c');
  });
}
