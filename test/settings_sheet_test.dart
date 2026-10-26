import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:transcript_app/asr_service.dart';
import 'package:transcript_app/main.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // Bare AsrService: no init() → no isolates, no model prep.
  Future<AsrService> pumpSheet(WidgetTester tester) async {
    // Tall surface so the whole sheet is on-screen for taps.
    tester.view.physicalSize = const Size(800, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final asr = AsrService();
    await tester.pumpWidget(
      MaterialApp(home: Scaffold(body: SettingsSheet(asr: asr))),
    );
    await tester.pumpAndSettle();
    return asr;
  }

  // Sheet builds one RadioGroup per section (language → model → script).
  String? groupOf(WidgetTester tester, {bool last = false}) {
    final groups = tester
        .widgetList<RadioGroup<String>>(find.byType(RadioGroup<String>))
        .toList();
    return (last ? groups.last : groups.first).groupValue;
  }

  testWidgets('tapping a language updates the default radio immediately',
      (tester) async {
    final asr = await pumpSheet(tester);

    await tester.tap(find.text('粵語'));
    await tester.pumpAndSettle();

    // Defaults change; the current conversation keeps its own settings.
    expect(asr.defaultLanguage, 'yue');
    expect(asr.language, 'zh');
    expect(groupOf(tester), 'yue');
  });

  testWidgets('model section follows the default language', (tester) async {
    await pumpSheet(tester);
    const heading = '語言模型';
    // Default zh -> Paraformer row.
    expect(find.text(heading), findsOneWidget);
    expect(find.textContaining('Paraformer'), findsOneWidget);

    await tester.tap(find.text('粵語'));
    await tester.pumpAndSettle();
    expect(find.textContaining('粵語強化'), findsOneWidget);

    await tester.tap(find.text('English'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Parakeet'), findsOneWidget);
  });

  testWidgets('script switch updates the radio immediately', (tester) async {
    final asr = await pumpSheet(tester);

    await tester.tap(find.text('繁體（OpenCC 轉換）'));
    await tester.pumpAndSettle();

    expect(asr.defaultScript, 'traditional');
    expect(groupOf(tester, last: true), 'traditional');
  });
}
