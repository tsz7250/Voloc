import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:voloc/app_settings.dart';
import 'package:voloc/asr_models.dart';
import 'package:voloc/asr_service.dart';
import 'package:voloc/main.dart';
import 'package:voloc/onboarding.dart';

import 'helpers.dart';
import 'path_provider_mock.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<AsrService> pumpPage(WidgetTester tester, {AsrService? asr}) async {
    tester.view.physicalSize = const Size(800, 1700);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final service = asr ?? AsrService();
    await tester.pumpWidget(localizedApp(OnboardingPage(asr: service)));
    await tester.pumpAndSettle();
    return service;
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

  testWidgets('failed download keeps the wizard; skip marks done and leaves',
      (tester) async {
    // Unmocked platform channels hang in widget tests — inject the failure.
    await pumpPage(tester, asr: _FailingAsr());
    await tester.tap(find.text('中文（普通話）'));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('下載並開始'));
    await tester.pump();
    for (var i = 0;
        i < 20 && find.textContaining('下載失敗').evaluate().isEmpty;
        i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.textContaining('下載失敗'), findsOneWidget);
    // Done is written only after downloads succeed.
    var prefs = await SharedPreferences.getInstance();
    expect(prefs.containsKey(OnboardingPage.donePref), isFalse);

    await tester.tap(find.text('先略過，稍後可於設定下載'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(OnboardingPage.donePref), '1');
    expect(find.text('歡迎使用 Voloc'), findsNothing);
  });

  testWidgets('completed downloads mark onboarding done', (tester) async {
    await pumpPage(tester, asr: _SkippingAsr());
    await tester.tap(find.text('中文（普通話）'));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('下載並開始'));
    await tester.pumpAndSettle();
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(OnboardingPage.donePref), '1');
    expect(find.text('歡迎使用 Voloc'), findsNothing);
  });

  testWidgets('ticking only translation packs updates summary and CTA button',
      (tester) async {
    await pumpPage(tester, asr: _SkippingAsr());
    expect(find.text('開始使用'), findsOneWidget);

    await tester.tap(find.text('中英翻譯（地端）'));
    await tester.pumpAndSettle();

    expect(find.textContaining('下載並開始'), findsOneWidget);
    expect(find.textContaining('將下載：'), findsOneWidget);
  });
}

/// Stubs that keep the wizard's download flow off the platform channels:
/// unmocked channels never answer in widget tests.
class _FailingAsr extends AsrService {
  @override
  Future<void> ensureModelsDir() async {}

  @override
  Future<void> downloadDedicated(DedicatedModel m) async =>
      throw Exception('測試：下載失敗');
}

class _SkippingAsr extends AsrService {
  @override
  Future<void> ensureModelsDir() async {}

  @override
  Future<void> downloadDedicated(DedicatedModel m) async {}
}
