import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:voloc/app_settings.dart';
import 'package:voloc/asr_service.dart';
import 'package:voloc/remote_asr.dart';
import 'package:voloc/settings_page.dart';
import 'package:voloc/translation_service.dart';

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

  testWidgets('unified Chinese script changes from the language section',
      (tester) async {
    kSettings.chineseScript = 'simplified';
    addTearDown(() => kSettings.chineseScript = 'simplified');
    final asr = await pumpPage(tester);

    await tester.tap(find.text('中文繁簡'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('繁體（OpenCC 轉換）'));
    await tester.pumpAndSettle();

    expect(kSettings.chineseScript, 'traditional');
    expect(asr.script, 'traditional');
  });

  testWidgets('default language sub-page only shows language choices',
      (tester) async {
    await pumpPage(tester);

    await tester.tap(find.text('預設轉錄語言'));
    await tester.pumpAndSettle();
    expect(find.text('預設輸出文字'), findsNothing);
    expect(find.text('中文（普通話）'), findsOneWidget);
    expect(find.text('粵語'), findsOneWidget);
    expect(find.text('English'), findsOneWidget);
  });

  testWidgets('translations summary renders in the subtitle under English',
      (tester) async {
    kSettings.subtitleMode = SubtitleMode.bilingual;
    kSettings.readingMode = SubtitleMode.bilingual;
    tester.view.physicalSize = const Size(800, 1700);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(
      localizedApp(
        SettingsPage(asr: AsrService()),
        locale: const Locale('en'),
      ),
    );
    await tester.pumpAndSettle();

    // Title stays horizontal; the summary lives in the subtitle, not the
    // trailing — it must appear exactly once. The label appears twice on
    // the page: section header + row title.
    expect(find.text('Translations'), findsNWidgets(2));
    expect(find.text('Bilingual・Bilingual'), findsOneWidget);
  });

  testWidgets('subtitle modes change from the translation page without script',
      (tester) async {
    kSettings.subtitleMode = SubtitleMode.bilingual;
    kSettings.readingMode = SubtitleMode.bilingual;
    await pumpPage(tester);

    // .last: the section header shares the row's label.
    await tester.tap(find.text('翻譯').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('只要譯文').first);
    await tester.pumpAndSettle();
    expect(kSettings.subtitleMode, SubtitleMode.translation);

    await tester.tap(find.text('只要原文').last);
    await tester.pumpAndSettle();
    expect(kSettings.readingMode, SubtitleMode.source);
    expect(find.text('繁簡'), findsNothing);
  });

  testWidgets('main page shows current values; model sub-pages list options',
      (tester) async {
    await pumpPage(tester);

    // Removed sections stay removed.
    expect(find.text('標點'), findsNothing);
    expect(find.text('裝置等級'), findsNothing);

    // Per-language model tiles; the legacy bundled choice shows the
    // recommended model's label.
    expect(find.text('內建模型'), findsNothing);
    expect(find.text('Fun-ASR-Nano'), findsOneWidget);
    expect(find.text('WSYue Conformer'), findsOneWidget);
    expect(find.text('Parakeet TDT Ultra'), findsOneWidget);

    // Chinese sub-page: dedicated phone models only (no bundled, no PC model).
    await openModels(tester, '中文（普通話）');
    expect(find.textContaining('Paraformer'), findsOneWidget);
    expect(find.textContaining('Fun-ASR-Nano'), findsOneWidget);
    expect(find.text('內建模型'), findsNothing);
    expect(find.text('電腦模型'), findsNothing);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();

    // LAN PC card has no switch (selection lives on new-conversation setup).
    expect(find.byType(SwitchListTile), findsNothing);

    // English sub-page: two dedicated models.
    await openModels(tester, 'English');
    expect(find.textContaining('Moonshine'), findsOneWidget);
    expect(find.textContaining('Parakeet'), findsOneWidget);
    expect(find.text('內建模型'), findsNothing);
    expect(find.text('電腦模型'), findsNothing);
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

  testWidgets('bundled default selects the recommended model radio',
      (tester) async {
    await pumpPage(tester);
    await openModels(tester, 'English');
    final group = tester.widget<RadioGroup<String>>(
        find.byType(RadioGroup<String>));
    expect(group.groupValue, 'parakeet-v2');
  });

  testWidgets(
      'saving LAN PC test preserves phone-model preference when already paired',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    await kSettings.setRemoteConfig(const RemoteConfig(
        enabled: false, host: '127.0.0.1', port: 1, token: '123456'));
    addTearDown(() => kSettings.setRemoteConfig(const RemoteConfig()));
    await pumpPage(tester);

    await tester.dragUntilVisible(
        find.text('儲存並連線'), find.byType(ListView), const Offset(0, -150));
    await tester.tap(find.text('儲存並連線'));
    await tester.pump(const Duration(seconds: 4));
    expect(kSettings.remoteEnabled, isFalse);
  });
}
