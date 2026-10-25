import 'package:flutter_test/flutter_test.dart';

import 'package:transcript_app/main.dart';

void main() {
  testWidgets('app renders transcript home screen', (tester) async {
    await tester.pumpWidget(const TranscriptApp());
    expect(find.text('即時轉錄'), findsOneWidget);
    expect(find.text('按下方麥克風開始即時轉錄'), findsOneWidget);
  });
}
