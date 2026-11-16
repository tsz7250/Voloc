import 'package:flutter/material.dart';

import 'app_settings.dart';
import 'asr_service.dart';
import 'history_page.dart';
import 'l10n/app_localizations.dart';

/// App-lifetime settings and model downloads shared by every page.
/// ConversationTasks owns and releases the per-conversation workers.
final AsrService kAsr = AsrService();

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await kSettings.load();
  await kAsr.loadPreferences();
  runApp(const VolocApp());
}

class VolocApp extends StatelessWidget {
  const VolocApp({super.key});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: kSettings,
      builder: (context, _) => MaterialApp(
        onGenerateTitle: (context) =>
            AppLocalizations.of(context)!.appTitle,
        debugShowCheckedModeBanner: false,
        theme: ThemeData(
          useMaterial3: true,
          colorScheme: ColorScheme.fromSeed(seedColor: Colors.teal),
        ),
        darkTheme: ThemeData(
          useMaterial3: true,
          colorScheme: ColorScheme.fromSeed(
            seedColor: Colors.teal,
            brightness: Brightness.dark,
          ),
        ),
        themeMode: kSettings.themeMode,
        locale: kSettings.locale,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        // Home is the conversation list; a new conversation starts from the FAB.
        home: HistoryPage(asr: kAsr),
      ),
    );
  }
}
