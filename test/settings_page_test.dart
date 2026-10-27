import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:transcript_app/asr_service.dart';
import 'package:transcript_app/settings_page.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // Bare AsrService: no init() → no isolates, no model prep.
  Future<AsrService> pumpPage(WidgetTester tester) async {
    tester.view.physicalSize = const Size(800, 1700);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final asr = AsrService();
    await tester.pumpWidget(
      MaterialApp(home: SettingsPage(asr: asr)),
    );
    await tester.pumpAndSettle();
    return asr;
  }

  testWidgets('tapping a language updates the default radio immediately',
      (tester) async {
    final asr = await pumpPage(tester);

    // .first: the radio title, not the model-group header of the same name.
    await tester.tap(find.text('粵語').first);
    await tester.pumpAndSettle();

    // Defaults change; the current conversation keeps its own settings.
    expect(asr.defaultLanguage, 'yue');
    expect(asr.language, 'zh');
  });

  testWidgets('model section lists every language with a bundled option',
      (tester) async {
    await pumpPage(tester);

    expect(find.textContaining('Paraformer'), findsOneWidget);
    expect(find.textContaining('Fun-ASR-Nano'), findsOneWidget);
    expect(find.textContaining('Moonshine'), findsOneWidget);
    expect(find.textContaining('Parakeet'), findsOneWidget);
    expect(find.text('內建模型'), findsNWidgets(2)); // en has no bundled option

    // Removed sections stay removed.
    expect(find.text('預設輸出文字'), findsNothing);
    expect(find.text('標點'), findsNothing);
    expect(find.text('裝置等級'), findsNothing);
  });

  testWidgets('choosing a model persists the per-language choice',
      (tester) async {
    final asr = await pumpPage(tester);

    await tester.tap(find.textContaining('Moonshine'));
    await tester.pumpAndSettle();

    expect(asr.modelChoice['en'], 'moonshine-v2-en');
    expect(asr.modelChoice['zh'], 'bundled');
  });
}
