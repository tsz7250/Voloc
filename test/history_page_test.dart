import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:voloc/asr_service.dart';
import 'package:voloc/history_page.dart';
import 'package:voloc/transcript_store.dart';

import 'helpers.dart';
import 'path_provider_mock.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // Real dart:io futures (file writes) never complete in the testWidgets
  // fake-async zone — seed the store inside tester.runAsync.
  Future<void> seed(WidgetTester tester, TranscriptStore store, String text) {
    return tester.runAsync(() => store.append(null, text));
  }

  Widget page(AsrService asr) => localizedApp(HistoryPage(asr: asr));

  AsrService bareAsr() {
    SharedPreferences.setMockInitialValues({'asr.onboarding.done': '1'});
    return AsrService();
  }

  testWidgets('lists conversations grouped by date with preview and count',
      (tester) async {
    mockPathProvider();
    final store = TranscriptStore();
    await seed(tester, store, '第一段對話內容');

    await tester.pumpWidget(page(bareAsr()));
    await tester.pumpAndSettle();

    expect(find.text('今天'), findsOneWidget);
    expect(find.textContaining('7 字'), findsOneWidget);
    expect(find.textContaining('第一段對話內容'), findsWidgets);

    // Tap opens the reading view; the edit button loads the document.
    await tester.tap(find.textContaining('第一段對話內容').first);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('編輯'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(TextField, '第一段對話內容'), findsOneWidget);
  });

  testWidgets('search filters by content and restores on close',
      (tester) async {
    mockPathProvider();
    final store = TranscriptStore();
    await seed(tester, store, '蘋果的內容');
    await seed(tester, store, '香蕉的內容');

    await tester.pumpWidget(page(bareAsr()));
    await tester.pumpAndSettle();
    expect(find.byType(Dismissible), findsNWidgets(2));

    await tester.tap(find.byIcon(Icons.search_outlined));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '蘋果');
    await tester.pumpAndSettle();

    expect(find.textContaining('蘋果'), findsWidgets);
    expect(find.textContaining('香蕉'), findsNothing);

    await tester.tap(find.byIcon(Icons.close));
    await tester.pumpAndSettle();
    expect(find.byType(Dismissible), findsNWidgets(2));
  });

  testWidgets('rename via the menu updates the title', (tester) async {
    mockPathProvider();
    final store = TranscriptStore();
    await seed(tester, store, '內容');

    await tester.pumpWidget(page(bareAsr()));
    await tester.pumpAndSettle();

    await tester.tap(find.byIcon(Icons.more_vert));
    await tester.pumpAndSettle();
    await tester.tap(find.text('重新命名'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '我的名稱');
    await tester.tap(find.text('儲存'));
    await tester.pumpAndSettle();

    expect(find.text('我的名稱'), findsOneWidget);
    expect(find.textContaining(RegExp(r'^\d{4}-\d{2}-\d{2} ')), findsNothing);
  });

  testWidgets('batch mode: select, select all, delete with confirm',
      (tester) async {
    mockPathProvider();
    final store = TranscriptStore();
    await seed(tester, store, '第一篇');
    await seed(tester, store, '第二篇');
    await seed(tester, store, '第三篇');

    await tester.pumpWidget(page(bareAsr()));
    await tester.pumpAndSettle();
    expect(find.byType(Dismissible), findsNWidgets(3));

    // Enter batch mode: FAB hides, cards become selectable.
    await tester.tap(find.byIcon(Icons.checklist));
    await tester.pumpAndSettle();
    expect(find.text('已選 0'), findsOneWidget);
    expect(find.byIcon(Icons.mic_rounded), findsNothing);

    // Tapping a card toggles selection instead of opening it.
    await tester.tap(find.text('第一篇'));
    await tester.pumpAndSettle();
    expect(find.text('已選 1'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.select_all));
    await tester.pumpAndSettle();
    expect(find.text('已選 3'), findsOneWidget);

    await tester.tap(find.text('刪除'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, '刪除'));
    await tester.pumpAndSettle();

    expect(find.text('還沒有對話紀錄'), findsOneWidget);
    // Batch mode exited → FAB back.
    expect(find.byIcon(Icons.mic_rounded), findsOneWidget);
  });

  testWidgets('batch mode close restores normal mode', (tester) async {
    mockPathProvider();
    final store = TranscriptStore();
    await seed(tester, store, '內容');

    await tester.pumpWidget(page(bareAsr()));
    await tester.pumpAndSettle();

    await tester.tap(find.byIcon(Icons.checklist));
    await tester.pumpAndSettle();
    await tester.tap(find.text('內容'));
    await tester.pumpAndSettle();
    expect(find.byType(Checkbox), findsOneWidget);

    await tester.tap(find.byIcon(Icons.close));
    await tester.pumpAndSettle();
    expect(find.text('對話記錄'), findsOneWidget);
    expect(find.byType(Checkbox), findsNothing);
    expect(find.byIcon(Icons.mic_rounded), findsOneWidget);
  });

  testWidgets('swipe left with confirm deletes the entry', (tester) async {
    mockPathProvider();
    final store = TranscriptStore();
    await seed(tester, store, '要刪掉的對話');

    await tester.pumpWidget(page(bareAsr()));
    await tester.pumpAndSettle();

    // Auto-named file → the card shows the parsed timestamp title.
    expect(find.byType(Dismissible), findsOneWidget);
    expect(find.textContaining(RegExp(r'^\d{4}-\d{2}-\d{2} ')), findsOneWidget);

    await tester.drag(find.byType(Dismissible), const Offset(-500, 0));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, '刪除'));
    await tester.pumpAndSettle();

    expect(find.byType(Dismissible), findsNothing);
    expect(find.text('還沒有對話紀錄'), findsOneWidget);
  });

  testWidgets('batch share passes non-empty sharePositionOrigin for iPad',
      (tester) async {
    mockPathProvider();
    final store = TranscriptStore();
    await seed(tester, store, '待分享內容');

    Map<Object?, Object?>? shareArgs;
    const shareChannel = MethodChannel('dev.fluttercommunity.plus/share');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(shareChannel, (call) async {
      shareArgs = call.arguments as Map<Object?, Object?>?;
      return 'success';
    });
    addTearDown(() => TestDefaultBinaryMessengerBinding
        .instance.defaultBinaryMessenger
        .setMockMethodCallHandler(shareChannel, null));

    await tester.pumpWidget(page(bareAsr()));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.checklist));
    await tester.pumpAndSettle();
    await tester.tap(find.text('待分享內容'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('分享'));
    await tester.pumpAndSettle();

    expect(shareArgs, isNotNull);
    expect((shareArgs!['originWidth'] as num?) ?? 0, greaterThan(0));
    expect((shareArgs!['originHeight'] as num?) ?? 0, greaterThan(0));
  });
}
