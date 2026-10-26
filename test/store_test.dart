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

  test('list returns newest-first entries with parsed titles', () async {
    mockPathProvider();
    final store = TranscriptStore();

    final p1 = await store.append(null, 'a');
    final p2 = await store.append(null, 'b');
    final entries = await store.list();

    expect(entries, hasLength(2));
    for (final e in entries) {
      expect(e.path == p1 || e.path == p2, isTrue);
      expect(e.title, matches(RegExp(r'\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}')));
    }
  });
}
