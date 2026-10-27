import 'package:flutter/material.dart';

import 'asr_service.dart';
import 'history_page.dart';

/// App-lifetime engine instance shared by every page. Never disposed — the
/// isolates are reclaimed when the process exits.
final AsrService kAsr = AsrService();

void main() => runApp(const TranscriptApp());

class TranscriptApp extends StatelessWidget {
  const TranscriptApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: '即時轉錄',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        brightness: Brightness.dark,
        colorScheme: ColorScheme.fromSeed(
          seedColor: Colors.teal,
          brightness: Brightness.dark,
        ),
      ),
      // Home is the conversation list; a new conversation starts from the FAB.
      home: HistoryPage(asr: kAsr),
    );
  }
}
