import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:voloc/asr_service.dart';
import 'package:voloc/l10n/app_localizations.dart';
import 'package:voloc/recording_page.dart';
import 'package:voloc/transcript_store.dart';

import 'helpers.dart';
import 'path_provider_mock.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Widget page(AsrService asr, {String? initialPath}) =>
      localizedApp(
        TranscriptScreen(asr: asr, initialPath: initialPath),
      );

  // Idle opens the reading view — press the edit button first.
  Future<void> enterEdit(WidgetTester tester) async {
    await tester.tap(find.byTooltip('編輯'));
    await tester.pumpAndSettle();
  }

  // Type into the document editor, then blur — the blur commits the whole
  // document (one line = one segment = one file line). [enterEdit] first.
  Future<void> typeDoc(WidgetTester tester, String text) async {
    await tester.enterText(find.byType(TextField), text);
    tester.binding.focusManager.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
  }

  Future<List<ConversationEntry>?> entries(
      WidgetTester tester, TranscriptStore store) {
    return tester.runAsync(() => store.list());
  }

  testWidgets('typing in the document saves lines on blur', (tester) async {
    mockPathProvider();
    SharedPreferences.setMockInitialValues({});
    final store = TranscriptStore();

    await tester.pumpWidget(page(AsrService()));
    await tester.pumpAndSettle();

    await enterEdit(tester);
    await typeDoc(tester, '第一行\n第二行');

    expect(find.text('第一行\n第二行'), findsOneWidget);
    final list = (await entries(tester, store))!;
    expect(list.single.content, '第一行\n第二行');
  });

  testWidgets('re-editing rewrites the whole file (edit and delete lines)',
      (tester) async {
    mockPathProvider();
    SharedPreferences.setMockInitialValues({});
    final store = TranscriptStore();

    await tester.pumpWidget(page(AsrService()));
    await tester.pumpAndSettle();

    await enterEdit(tester);
    await typeDoc(tester, '第一行\n第二行');
    await typeDoc(tester, '第一行改\n第二行');
    await typeDoc(tester, '第二行');

    expect(find.text('第二行'), findsOneWidget);
    final list = (await entries(tester, store))!;
    expect(list.single.content, '第二行');
  });

  testWidgets('opening an existing conversation loads it for editing',
      (tester) async {
    mockPathProvider();
    SharedPreferences.setMockInitialValues({});
    final store = TranscriptStore();
    final path = await tester.runAsync(() => store.append(null, '舊內容'));

    await tester.pumpWidget(page(AsrService(), initialPath: path));
    await tester.pumpAndSettle();

    // The reading view shows the stored text; editing rewrites the file.
    expect(find.text('舊內容'), findsOneWidget);
    await enterEdit(tester);
    expect(find.widgetWithText(TextField, '舊內容'), findsOneWidget);
    await typeDoc(tester, '舊內容\n新行');

    final list = (await entries(tester, store))!;
    expect(list.single.content, '舊內容\n新行');
  });

  testWidgets('non-recording back pops the page directly', (tester) async {
    mockPathProvider();
    SharedPreferences.setMockInitialValues({});
    final navKey = GlobalKey<NavigatorState>();

    await tester.pumpWidget(MaterialApp(
      navigatorKey: navKey,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      locale: const Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant'),
      home: const Scaffold(body: Center(child: Text('home'))),
    ));
    navKey.currentState!.push(MaterialPageRoute<void>(
      builder: (_) => TranscriptScreen(asr: AsrService()),
    ));
    await tester.pumpAndSettle();
    expect(find.text('新對話'), findsOneWidget);

    // Not recording → the back flow commits (no-op) and pops.
    await navKey.currentState!.maybePop();
    await tester.pumpAndSettle();
    expect(find.text('home'), findsOneWidget);
    expect(find.text('新對話'), findsNothing);
  });
}
