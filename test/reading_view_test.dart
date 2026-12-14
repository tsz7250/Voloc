import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:voloc/app_settings.dart';
import 'package:voloc/asr_service.dart';
import 'package:voloc/conversation_tasks.dart';
import 'package:voloc/recording_page.dart';
import 'package:voloc/transcript_store.dart';
import 'package:voloc/translation_service.dart';

import 'fake_asr.dart';
import 'helpers.dart';
import 'path_provider_mock.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Widget page(AsrService asr, {String? initialPath}) =>
      localizedApp(TranscriptScreen(asr: asr, initialPath: initialPath));

  testWidgets('reading view honours the three display modes', (tester) async {
    mockPathProvider();
    SharedPreferences.setMockInitialValues({});
    kSettings.chineseScript = 'simplified';
    addTearDown(() {
      kSettings.chineseScript = 'traditional';
      kSettings.readingMode = SubtitleMode.source;
    });
    final store = TranscriptStore();
    final path = await tester.runAsync(() => store.append(null, '原文內容'));
    store.writeTrans(path!, language: 'en', translations: ['translated']);
    final asr = AsrService();

    // Source mode: the stored translation stays hidden.
    kSettings.readingMode = SubtitleMode.source;
    await tester.pumpWidget(page(asr, initialPath: path));
    await tester.pumpAndSettle();
    expect(find.text('原文內容'), findsOneWidget);
    expect(find.text('translated'), findsNothing);

    // Bilingual: source line with the translation underneath.
    kSettings.readingMode = SubtitleMode.bilingual;
    await tester.pumpWidget(page(asr, initialPath: path));
    await tester.pumpAndSettle();
    expect(find.text('原文內容'), findsOneWidget);
    expect(find.text('translated'), findsOneWidget);

    // Translation only: the translation replaces the source line.
    kSettings.readingMode = SubtitleMode.translation;
    await tester.pumpWidget(page(asr, initialPath: path));
    await tester.pumpAndSettle();
    expect(find.text('translated'), findsOneWidget);
    expect(find.text('原文內容'), findsNothing);
  });

  testWidgets('reopening restores sidecar language and reacts to kSettings',
      (tester) async {
    mockPathProvider();
    SharedPreferences.setMockInitialValues({});
    kSettings.chineseScript = 'simplified';
    addTearDown(() {
      kSettings.chineseScript = 'traditional';
      kSettings.readingMode = SubtitleMode.source;
    });
    final store = TranscriptStore();
    final path = await tester.runAsync(() => store.append(null, 'Hello'));
    store.writeTrans(path!, language: 'en', translations: ['你好']);

    final asr = AsrService()..language = 'zh';
    final tasks = ConversationTasks.forService(asr);
    addTearDown(() {
      tasks.dispose();
      asr.dispose();
    });

    kSettings.readingMode = SubtitleMode.source;
    await tester.pumpWidget(page(asr, initialPath: path));
    await tester.pumpAndSettle();
    expect(tasks.taskFor(path)!.engine.language, 'en');
    expect(find.text('你好'), findsNothing);

    // Changing kSettings externally (e.g. from SettingsPage) rebuilds live.
    await tester.runAsync(() => kSettings.setReadingMode(SubtitleMode.bilingual));
    await tester.pumpAndSettle();
    expect(find.text('你好'), findsOneWidget);
  });

  testWidgets('entering edit mode mirrors latest segments into the TextField',
      (tester) async {
    mockPathProvider();
    SharedPreferences.setMockInitialValues({});
    kSettings.readingMode = SubtitleMode.source;
    addTearDown(() => kSettings.readingMode = SubtitleMode.source);

    final settings = AsrService();
    final engine = FakeAsr();
    final tasks = ConversationTasks(settings, createEngine: () => engine);
    addTearDown(() {
      tasks.dispose();
      settings.dispose();
    });

    await tester.pumpWidget(page(settings));
    await tester.pumpAndSettle();

    // Emit text while idle in reading view, then enter edit mode.
    engine.emit('剛剛錄好的句子');
    await tester.pumpAndSettle();
    expect(find.text('剛剛錄好的句子'), findsOneWidget);

    await tester.tap(find.byTooltip('編輯'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(TextField, '剛剛錄好的句子'), findsOneWidget);
  });
}
