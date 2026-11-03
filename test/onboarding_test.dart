import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:voloc/app_settings.dart';
import 'package:voloc/asr_service.dart';
import 'package:voloc/main.dart';
import 'package:voloc/onboarding.dart';

import 'helpers.dart';
import 'path_provider_mock.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<AsrService> pumpPage(WidgetTester tester) async {
    tester.view.physicalSize = const Size(800, 1700);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final asr = AsrService();
    await tester.pumpWidget(localizedApp(OnboardingPage(asr: asr)));
    await tester.pumpAndSettle();
    return asr;
  }

  testWidgets('picking the UI language switches the whole app at once',
      (tester) async {
    mockPathProvider();
    SharedPreferences.setMockInitialValues({});
    kSettings.localeCode = 'zhHant';
    addTearDown(() => kSettings.localeCode = 'system');
    tester.view.physicalSize = const Size(800, 1700);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const VolocApp());
    await tester.pumpAndSettle();

    // First launch opens the wizard on top of the history page.
    expect(find.text('歡迎使用 Voloc'), findsOneWidget);
    await tester.tap(find.text('介面語言'));
    await tester.pumpAndSettle();
    // .last: the sheet builds after the wizard, whose language checkbox is
    // also titled English.
    await tester.tap(find.text('English').last);
    await tester.pumpAndSettle();

    expect(kSettings.localeCode, 'en');
    // The sheet applies the choice and closes; the wizard re-renders in
    // English right away.
    expect(find.text('Languages & models'), findsOneWidget);
  });

  testWidgets('model pick updates the tile; no bundled escape hatch',
      (tester) async {
    await pumpPage(tester);

    // Select Chinese; the recommended model appears on the same row.
    await tester.tap(find.text('中文（普通話）'));
    await tester.pumpAndSettle();
    expect(find.text('Fun-ASR-Nano'), findsOneWidget); // trailing value

    // Open the model sheet from the row and pick Paraformer.
    await tester.tap(find.text('Fun-ASR-Nano'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Paraformer 中文（'), findsOneWidget);
    expect(find.text('內建模型（不下載）'), findsNothing); // bundled is gone
    await tester.tap(find.textContaining('Paraformer 中文（'));
    await tester.pumpAndSettle();
    expect(find.text('Paraformer 中文'), findsOneWidget); // trailing updated

    // No skip button — the download is mandatory.
    expect(find.text('略過，先用內建模型'), findsNothing);
  });
}
