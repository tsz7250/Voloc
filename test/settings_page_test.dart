import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:voloc/asr_service.dart';
import 'package:voloc/settings_page.dart';

import 'helpers.dart';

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
      localizedApp(SettingsPage(asr: asr)),
    );
    await tester.pumpAndSettle();
    return asr;
  }

  /// Pushes the per-language model sub-page from the main page.
  /// .last: the models card builds after the language card, whose
  /// default-language row may show the same label as its current value.
  Future<void> openModels(WidgetTester tester, String tileTitle) async {
    await tester.tap(find.text(tileTitle).last);
    await tester.pumpAndSettle();
  }

  testWidgets('default transcript language changes from its sub-page',
      (tester) async {
    final asr = await pumpPage(tester);

    await tester.tap(find.text('預設轉錄語言'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('粵語'));
    await tester.pumpAndSettle();

    // Defaults change; the current conversation keeps its own settings.
    expect(asr.defaultLanguage, 'yue');
    expect(asr.language, 'zh');
  });

  testWidgets('main page shows current values; model sub-pages list options',
      (tester) async {
    await pumpPage(tester);

    // Removed sections stay removed.
    expect(find.text('預設輸出文字'), findsNothing);
    expect(find.text('標點'), findsNothing);
    expect(find.text('裝置等級'), findsNothing);

    // Per-language model tiles; the legacy bundled choice shows the
    // recommended model's label.
    expect(find.text('內建模型'), findsNothing);
    expect(find.text('Fun-ASR-Nano'), findsOneWidget);
    expect(find.text('WSYue Conformer'), findsOneWidget);
    expect(find.text('Moonshine v2 英文'), findsOneWidget);

    // Chinese sub-page: dedicated models only, no bundled option.
    await openModels(tester, '中文（普通話）');
    expect(find.textContaining('Paraformer'), findsOneWidget);
    expect(find.textContaining('Fun-ASR-Nano'), findsOneWidget);
    expect(find.text('內建模型'), findsNothing);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();

    // English sub-page: two dedicated models.
    await openModels(tester, 'English');
    expect(find.textContaining('Moonshine'), findsOneWidget);
    expect(find.textContaining('Parakeet'), findsOneWidget);
    expect(find.text('內建模型'), findsNothing);
  });

  testWidgets('choosing a model persists the per-language choice',
      (tester) async {
    final asr = await pumpPage(tester);

    await openModels(tester, 'English');
    await tester.tap(find.textContaining('Moonshine'));
    await tester.pumpAndSettle();

    expect(asr.modelChoice['en'], 'moonshine-v2-en');
    expect(asr.modelChoice['zh'], 'bundled');
  });
}
