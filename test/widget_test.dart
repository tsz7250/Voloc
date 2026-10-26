import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:transcript_app/main.dart';

import 'path_provider_mock.dart';

void main() {
  testWidgets('home is the recorder; history icon opens the list',
      (tester) async {
    mockPathProvider();

    await tester.pumpWidget(const TranscriptApp());
    await tester.pumpAndSettle();

    // Home is the live transcription screen.
    expect(find.text('即時轉錄'), findsOneWidget);
    expect(find.text('按下方麥克風開始即時轉錄'), findsOneWidget);

    // History icon opens the conversation list (empty at first).
    await tester.tap(find.byIcon(Icons.history));
    await tester.pumpAndSettle();
    expect(find.text('歷史對話'), findsOneWidget);
    expect(find.text('還沒有對話紀錄'), findsOneWidget);
  });
}
