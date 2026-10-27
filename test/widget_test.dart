import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:transcript_app/main.dart';

import 'path_provider_mock.dart';

void main() {
  testWidgets('home is the conversation list; FAB starts a new conversation',
      (tester) async {
    mockPathProvider();
    SharedPreferences.setMockInitialValues({'asr.onboarding.done': '1'});

    await tester.pumpWidget(const TranscriptApp());
    await tester.pumpAndSettle();

    // Home is the conversation list (empty at first).
    expect(find.text('對話記錄'), findsOneWidget);
    expect(find.text('還沒有對話紀錄'), findsOneWidget);

    // The FAB opens the new-conversation setup page.
    await tester.tap(find.text('新增對話'));
    await tester.pumpAndSettle();
    expect(find.text('轉錄語言'), findsOneWidget);
    expect(find.text('輸出文字'), findsOneWidget);
    expect(find.text('開始錄音'), findsOneWidget);

    // Confirming lands on the recording page (not yet recording): the whole
    // transcript is a document editor.
    await tester.tap(find.text('開始錄音'));
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsOneWidget);
    expect(find.byIcon(Icons.mic_rounded), findsOneWidget);

    // Settings is a full page now.
    await tester.tap(find.byIcon(Icons.settings_outlined));
    await tester.pumpAndSettle();
    expect(find.text('預設轉錄語言'), findsOneWidget);
    expect(find.text('模型'), findsOneWidget);
  });

  testWidgets('first launch shows the onboarding wizard; skipping lands home',
      (tester) async {
    mockPathProvider();
    SharedPreferences.setMockInitialValues({});

    await tester.pumpWidget(const TranscriptApp());
    await tester.pumpAndSettle();

    expect(find.text('歡迎使用即時轉錄'), findsOneWidget);
    await tester.tap(find.text('略過，先用內建模型'));
    await tester.pumpAndSettle();
    expect(find.text('歡迎使用即時轉錄'), findsNothing);
    expect(find.text('對話記錄'), findsOneWidget);
  });

  testWidgets('small screens do not overflow the quick picker',
      (tester) async {
    mockPathProvider();
    SharedPreferences.setMockInitialValues({'asr.onboarding.done': '1'});

    tester.view.physicalSize = const Size(320, 690);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(const TranscriptApp());
    await tester.pumpAndSettle();

    await tester.tap(find.text('新增對話'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('開始錄音'));
    await tester.pumpAndSettle();

    // No exception so far means the setup page fits. The quick picker sheet
    // is exercised in the widget tree via the appbar chip.
    await tester.tap(find.byType(ActionChip));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
