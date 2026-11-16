import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:voloc/asr_service.dart';
import 'package:voloc/conversation_tasks.dart';
import 'package:voloc/history_page.dart';

import 'fake_asr.dart';
import 'helpers.dart';
import 'path_provider_mock.dart';

void main() {
  testWidgets(
      'home shows processing immediately, reopening is read-only, and completion refreshes',
      (tester) async {
    mockPathProvider();
    SharedPreferences.setMockInitialValues({'asr.onboarding.done': '1'});
    final settings = AsrService();
    final engine = FakeAsr();
    final tasks = ConversationTasks(settings, createEngine: () => engine);
    addTearDown(() {
      tasks.dispose();
      settings.dispose();
    });
    await tester.pumpWidget(localizedApp(HistoryPage(asr: settings)));
    await tester.pumpAndSettle();
    final task = tasks.open();
    await tester.runAsync(() => task.start());
    task.stop();
    task.detach();
    await tester.runAsync(() => waitFor(() => engine.flushes == 1));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('處理中'), findsOneWidget);
    expect(find.byType(Card), findsOneWidget);
    expect(find.text('還沒有對話紀錄'), findsNothing);
    expect(tester.widget<Dismissible>(find.byType(Dismissible)).direction,
        DismissDirection.none);
    await tester.tap(find.byType(Card));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(tester.widget<TextField>(find.byType(TextField)).readOnly, isTrue);
    await tester.runAsync(() async {
      engine.emit('退出後才完成的句子');
      await Future<void>.delayed(Duration.zero);
    });
    await tester.pump();
    expect(find.widgetWithText(TextField, '退出後才完成的句子'), findsOneWidget);
    await tester.runAsync(() async {
      engine.finish.complete();
      await waitFor(() => !task.busy);
    });
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(find.byType(TextField)).readOnly, isFalse);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.text('對話記錄'), findsOneWidget);
    expect(find.text('退出後才完成的句子'), findsOneWidget);
    expect(find.text('處理中'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'new-conversation navigation returns to refreshed home after editing',
      (tester) async {
    mockPathProvider();
    SharedPreferences.setMockInitialValues({'asr.onboarding.done': '1'});
    final settings = AsrService();
    final tasks = ConversationTasks(settings);
    addTearDown(() {
      tasks.dispose();
      settings.dispose();
    });
    await tester.pumpWidget(localizedApp(HistoryPage(asr: settings)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('新增對話'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('開始錄音'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '返回時必須立即顯示');
    expect(find.byType(TextField), findsOneWidget);
    final navigator =
        tester.state<NavigatorState>(find.byType(Navigator).first);
    navigator.maybePop();
    await tester.pumpAndSettle();
    expect(find.text('對話記錄'), findsOneWidget);
    expect(find.text('返回時必須立即顯示'), findsOneWidget);
    expect(find.text('開始錄音'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
