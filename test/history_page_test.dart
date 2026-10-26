import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:transcript_app/history_page.dart';
import 'package:transcript_app/transcript_store.dart';

import 'path_provider_mock.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // Real dart:io futures (file writes) never complete in the testWidgets
  // fake-async zone — seed the store inside tester.runAsync.
  Future<void> seed(WidgetTester tester, TranscriptStore store, String text) {
    return tester.runAsync(() => store.append(null, text));
  }

  testWidgets('lists conversations newest first and opens the viewer',
      (tester) async {
    mockPathProvider();
    final store = TranscriptStore();
    await seed(tester, store, '第一段對話');
    await seed(tester, store, '第二段對話');

    await tester.pumpWidget(const MaterialApp(home: HistoryPage()));
    await tester.pumpAndSettle();

    expect(find.byType(ListTile), findsNWidgets(2));

    // First tile is the newest conversation (第二段對話). Tap + first pump
    // inside runAsync so the viewer's real-async file read can complete.
    await tester.runAsync(() async {
      await tester.tap(find.byType(ListTile).first);
      await tester.pump();
      await Future<void>.delayed(const Duration(milliseconds: 200));
    });
    await tester.pumpAndSettle();

    expect(find.text('第二段對話'), findsOneWidget);
    expect(find.text('第一段對話'), findsNothing);
  });

  testWidgets('swipe left with confirm deletes the entry', (tester) async {
    mockPathProvider();
    final store = TranscriptStore();
    await seed(tester, store, '要刪掉的對話');

    await tester.pumpWidget(const MaterialApp(home: HistoryPage()));
    await tester.pumpAndSettle();

    // Auto-named file → the tile shows the parsed timestamp title.
    expect(find.byType(ListTile), findsOneWidget);
    expect(find.textContaining(RegExp(r'^\d{4}-\d{2}-\d{2} ')), findsOneWidget);

    await tester.drag(find.byType(Dismissible), const Offset(-500, 0));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, '刪除'));
    await tester.pumpAndSettle();

    expect(find.byType(ListTile), findsNothing);
    expect(find.text('還沒有對話紀錄'), findsOneWidget);
  });
}
