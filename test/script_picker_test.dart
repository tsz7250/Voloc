import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:voloc/l10n/app_localizations.dart';
import 'package:voloc/ui_common.dart';

void main() {
  Future<void> pumpPicker(WidgetTester tester, ScriptPicker picker) async {
    await tester.pumpWidget(MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(body: picker),
    ));
    await tester.pumpAndSettle();
  }

  testWidgets('value == null renders the locked English row, no radios',
      (tester) async {
    await pumpPicker(tester, const ScriptPicker(value: null));
    expect(find.byType(RadioListTile<String>), findsNothing);
    expect(find.byIcon(Icons.lock_outline), findsOneWidget);
  });

  testWidgets('radio branch reports the newly selected script', (tester) async {
    String? picked;
    await pumpPicker(tester, ScriptPicker(
      value: 'simplified',
      onChanged: (v) => picked = v,
    ));
    expect(find.byType(RadioListTile<String>), findsNWidgets(2));
    await tester.tap(find.byType(RadioListTile<String>).last);
    expect(picked, 'traditional');
  });
}
