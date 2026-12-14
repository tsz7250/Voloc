import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:voloc/app_settings.dart';
import 'package:voloc/asr_service.dart';
import 'package:voloc/conversation_setup.dart';
import 'package:voloc/conversation_tasks.dart';
import 'package:voloc/history_page.dart';
import 'package:voloc/recording_page.dart';
import 'package:voloc/remote_asr.dart';
import 'package:voloc/ui_common.dart';

import 'fake_asr.dart';
import 'helpers.dart';
import 'path_provider_mock.dart';

void main() {
  testWidgets(
      'home shows processing immediately, reopening is read-only, and completion refreshes',
      (tester) async {
    mockPathProvider();
    SharedPreferences.setMockInitialValues({'asr.onboarding.done': '1'});
    final settings = AsrService();
    final engine = FakeAsr();
    final tasks = ConversationTasks(settings, createEngine: () => engine);
    addTearDown(() {
      tasks.dispose();
      settings.dispose();
    });
    await tester.pumpWidget(localizedApp(HistoryPage(asr: settings)));
    await tester.pumpAndSettle();
    final task = tasks.open();
    await tester.runAsync(() => task.start());
    task.stop();
    task.detach();
    await tester.runAsync(() => waitFor(() => engine.flushes == 1));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('處理中'), findsOneWidget);
    expect(find.byType(Card), findsOneWidget);
    expect(find.text('還沒有對話紀錄'), findsNothing);
    expect(tester.widget<Dismissible>(find.byType(Dismissible)).direction,
        DismissDirection.none);
    await tester.tap(find.byType(Card));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    // Idle opens the reading view — enter the editor to see the document.
    await tester.tap(find.byTooltip('編輯'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(tester.widget<TextField>(find.byType(TextField)).readOnly, isTrue);
    await tester.runAsync(() async {
      engine.emit('退出後才完成的句子');
      await Future<void>.delayed(Duration.zero);
    });
    await tester.pump();
    expect(find.widgetWithText(TextField, '退出後才完成的句子'), findsOneWidget);
    await tester.runAsync(() async {
      engine.finish.complete();
      await waitFor(() => !task.busy);
    });
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(find.byType(TextField)).readOnly, isFalse);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.text('對話記錄'), findsOneWidget);
    expect(find.text('退出後才完成的句子'), findsOneWidget);
    expect(find.text('處理中'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'new-conversation navigation returns to refreshed home after editing',
      (tester) async {
    mockPathProvider();
    SharedPreferences.setMockInitialValues({'asr.onboarding.done': '1'});
    final settings = AsrService();
    final tasks = ConversationTasks(settings);
    addTearDown(() {
      tasks.dispose();
      settings.dispose();
    });
    await tester.pumpWidget(localizedApp(HistoryPage(asr: settings)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('新增對話'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('開始錄音'));
    await tester.pumpAndSettle();
    // Idle opens the reading view — the editor is one edit press away.
    await tester.tap(find.byTooltip('編輯'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '返回時必須立即顯示');
    expect(find.byType(TextField), findsOneWidget);
    final navigator =
        tester.state<NavigatorState>(find.byType(Navigator).first);
    navigator.maybePop();
    await tester.pumpAndSettle();
    expect(find.text('對話記錄'), findsOneWidget);
    expect(find.text('返回時必須立即顯示'), findsOneWidget);
    expect(find.text('開始錄音'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'setup page toggles PC/phone model and collapses fallback language',
      (tester) async {
    mockPathProvider();
    SharedPreferences.setMockInitialValues({});
    await kSettings.setRemoteConfig(const RemoteConfig(
        enabled: true, host: '192.168.1.10', port: 8766, token: '123456'));
    addTearDown(() => kSettings.setRemoteConfig(const RemoteConfig()));
    final settings = AsrService();
    addTearDown(settings.dispose);

    await tester.pumpWidget(localizedApp(ConversationSetupPage(asr: settings)));
    await tester.pumpAndSettle();

    // PC model selected by default: language collapses into fallback tile.
    expect(find.text('電腦模型'), findsOneWidget);
    expect(find.text('手機模型'), findsOneWidget);
    expect(find.text('離線備援語言'), findsOneWidget);
    expect(find.text('轉錄語言'), findsNothing);

    // Switching to phone model expands standard language selection.
    await tester.tap(find.text('手機模型'));
    await tester.pumpAndSettle();
    expect(find.text('轉錄語言'), findsOneWidget);
    expect(find.text('離線備援語言'), findsNothing);
  });

  testWidgets('mic button badge reflects PC/phone model and live connection',
      (tester) async {
    mockPathProvider();
    SharedPreferences.setMockInitialValues({});
    await kSettings.setRemoteConfig(const RemoteConfig());
    addTearDown(() => kSettings.setRemoteConfig(const RemoteConfig()));

    final settings = AsrService();
    final engine = FakeAsr();
    final tasks = ConversationTasks(settings, createEngine: () => engine);
    addTearDown(() {
      tasks.dispose();
      settings.dispose();
    });

    await tester.pumpWidget(localizedApp(TranscriptScreen(asr: settings)));
    await tester.pumpAndSettle();

    // 1. Unconfigured LAN PC -> no badge.
    expect(find.byIcon(Icons.computer_outlined), findsNothing);
    expect(find.byIcon(Icons.smartphone), findsNothing);

    // 2. Configured but disabled -> smartphone badge.
    await kSettings.setRemoteConfig(const RemoteConfig(
        enabled: false, host: '192.168.1.10', port: 8766, token: '123456'));
    await tester.pump();
    expect(find.byIcon(Icons.smartphone), findsOneWidget);
    expect(find.byIcon(Icons.computer_outlined), findsNothing);

    // 3. Enabled (idle preview) -> computer badge.
    await kSettings.setRemoteEnabled(true);
    await tester.pump();
    expect(find.byIcon(Icons.computer_outlined), findsOneWidget);
  });

  testWidgets('mic button badge reflects live remoteConnected while active',
      (tester) async {
    mockPathProvider();
    SharedPreferences.setMockInitialValues({});
    await kSettings.setRemoteConfig(const RemoteConfig(
        enabled: true, host: '192.168.1.10', port: 8766, token: '123456'));
    addTearDown(() => kSettings.setRemoteConfig(const RemoteConfig()));

    final activeEngine = FakeAsr();
    final activeSettings = AsrService();
    final activeTasks =
        ConversationTasks(activeSettings, createEngine: () => activeEngine);
    addTearDown(() {
      activeTasks.dispose();
      activeSettings.dispose();
    });
    final task = activeTasks.open();
    await tester.runAsync(() => task.start());
    task.stop();
    task.detach();
    await tester.runAsync(() => waitFor(() => activeEngine.flushes == 1));
    await tester.pumpWidget(localizedApp(
      TranscriptScreen(asr: activeSettings, initialPath: task.path),
    ));
    await tester.pump();
    // remoteConnected == null while connecting -> smartphone icon + connecting tooltip.
    expect(find.byIcon(Icons.smartphone), findsOneWidget);
    expect(find.byTooltip('連線中…'), findsOneWidget);

    activeEngine.remoteConnected = true;
    activeEngine.changed();
    await tester.pump();
    expect(find.byIcon(Icons.computer_outlined), findsOneWidget);
    expect(find.byTooltip('電腦模型'), findsOneWidget);

    activeEngine.remoteConnected = false;
    activeEngine.changed();
    await tester.pump();
    expect(find.byIcon(Icons.smartphone), findsOneWidget);
    expect(find.byTooltip('連不上 — 請確認 IP 與伺服器已啟動'), findsOneWidget);

    await tester.runAsync(() async {
      activeEngine.finish.complete();
    });
    await tester.pump();
    await tester.runAsync(() => waitFor(() => !task.busy));
    await tester.pumpAndSettle();
  });

  testWidgets('recording page shows loadingModel while engine initializes and shareOrigin is non-empty',
      (tester) async {
    mockPathProvider();
    SharedPreferences.setMockInitialValues({'asr.onboarding.done': '1'});
    final settings = AsrService();
    final engine = FakeAsr();
    final tasks = ConversationTasks(settings, createEngine: () => engine);
    addTearDown(() {
      tasks.dispose();
      settings.dispose();
    });

    Rect? capturedOrigin;
    await tester.pumpWidget(localizedApp(
      Builder(
        builder: (context) {
          capturedOrigin = shareOrigin(context);
          return TranscriptScreen(asr: settings);
        },
      ),
    ));
    await tester.pump();
    expect(capturedOrigin, isNotNull);
    expect(capturedOrigin!.isEmpty, isFalse);

    engine.state = EngineState.initializing;
    engine.changed();
    await tester.pump();
    expect(find.text('正在載入模型…'), findsOneWidget);

    engine.state = EngineState.ready;
    engine.changed();
    await tester.pump();
    expect(find.text('正在載入模型…'), findsNothing);
  });

  testWidgets(
      'new conversation preloads, old conversation does not, and draft failure blocks recording with retry',
      (tester) async {
    mockPathProvider();
    SharedPreferences.setMockInitialValues({'asr.onboarding.done': '1'});
    final tmp = Directory.systemTemp.createTempSync('voloc-ui-preload-');
    addTearDown(() => tmp.deleteSync(recursive: true));
    await kSettings.setRemoteConfig(const RemoteConfig(
        enabled: true, host: '192.168.1.10', port: 8766, token: 'tok'));
    addTearDown(() => kSettings.setRemoteConfig(const RemoteConfig()));

    // 1. Old conversation (initialPath != null) does NOT preload.
    final oldSettings = AsrService()..modelsDir = tmp.path;
    final oldEngine = FakeAsr();
    final oldTasks =
        ConversationTasks(oldSettings, createEngine: () => oldEngine);
    addTearDown(() {
      oldTasks.dispose();
      oldSettings.dispose();
    });
    final existingFile = File('${tmp.path}/old.txt')..writeAsStringSync('舊內容');
    await tester.pumpWidget(localizedApp(
      TranscriptScreen(
        key: const ValueKey('old'),
        asr: oldSettings,
        initialPath: existingFile.path,
      ),
    ));
    await tester.pumpAndSettle();
    expect(oldEngine.initializations, 0);

    // 2. New conversation (initialPath == null) preloads in background.
    final newSettings = AsrService()..modelsDir = tmp.path;
    final newEngine = FakeAsr();
    final newTasks =
        ConversationTasks(newSettings, createEngine: () => newEngine);
    addTearDown(() {
      newTasks.dispose();
      newSettings.dispose();
    });
    await tester.pumpWidget(localizedApp(
      TranscriptScreen(key: const ValueKey('new'), asr: newSettings),
    ));
    await tester.pumpAndSettle();
    expect(newEngine.initializations, 1);

    // 3. Draft failure on Record blocks recording and shows Retry action.
    const recordChannel = MethodChannel('com.llfbandit.record/messages');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(recordChannel, (call) async {
      if (call.method == 'hasPermission') return true;
      return null;
    });
    addTearDown(() => TestDefaultBinaryMessengerBinding
        .instance.defaultBinaryMessenger
        .setMockMethodCallHandler(recordChannel, null));

    final failSettings = _FailingDraftAsr();
    final failEngine = FakeAsr();
    final failTasks =
        ConversationTasks(failSettings, createEngine: () => failEngine);
    addTearDown(() {
      failTasks.dispose();
      failSettings.dispose();
    });
    await tester.pumpWidget(localizedApp(
      TranscriptScreen(key: const ValueKey('fail'), asr: failSettings),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.mic_rounded));
    await tester.pumpAndSettle();
    expect(find.text('草稿模型下載失敗，請檢查網路後重試'), findsOneWidget);
    expect(find.text('重試'), findsOneWidget);
    expect(failEngine.initializations, 0);
  });
}

class _FailingDraftAsr extends AsrService {
  @override
  Future<void> ensureModelsDir() async {}

  @override
  Future<void> ensureDraftDownloaded([String? lang]) =>
      Future.error(Exception('offline'));
}
