import 'package:flutter/material.dart';

import 'asr_models.dart';
import 'asr_service.dart';
import 'recording_page.dart';

/// Transcript languages shown everywhere (setup page, quick picker, settings,
/// wizard). No helper copy — the labels are self-explanatory.
const List<(String, String)> languageOptions = [
  ('zh', '中文（普通話）'),
  ('yue', '粵語'),
  ('en', 'English'),
];

String languageLabel(String value) {
  for (final (v, title) in languageOptions) {
    if (v == value) return title;
  }
  return value;
}

/// Pre-flight page for a new conversation: confirm transcript language and
/// output script, then enter the recording page (recording starts on the
/// mic button).
class ConversationSetupPage extends StatefulWidget {
  final AsrService asr;
  const ConversationSetupPage({super.key, required this.asr});

  @override
  State<ConversationSetupPage> createState() => _ConversationSetupPageState();
}

class _ConversationSetupPageState extends State<ConversationSetupPage> {
  late String _language = widget.asr.defaultLanguage;
  String _script = 'simplified';

  @override
  void initState() {
    super.initState();
    // For the "model not downloaded yet" hint; harmless if it fails.
    widget.asr
        .ensureModelsDir()
        .then((_) => mounted ? setState(() {}) : null);
  }

  Widget _section(String title) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 8, 4, 4),
        child: Text(title,
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
      );

  Widget? _modelHint() {
    final asr = widget.asr;
    final choice = asr.modelChoice[_language];
    if (choice == null || choice == 'bundled') return null;
    DedicatedModel? m;
    for (final x in dedicatedModels) {
      if (x.id == choice) {
        m = x;
        break;
      }
    }
    final dir = asr.modelsDir;
    if (m == null || (dir != null && m.isDownloaded(dir))) return null;
    final color = Theme.of(context).colorScheme.onSurfaceVariant;
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 4, 4, 0),
      child: Row(children: [
        Icon(Icons.info_outline, size: 16, color: color),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
              '此語言目前使用內建模型，可於設定下載「${m.label}」更準確',
              style: TextStyle(fontSize: 12, color: color)),
        ),
      ]),
    );
  }

  Future<void> _start() async {
    await widget.asr.setSessionLanguage(_language);
    if (_language != 'en') {
      await widget.asr.setSessionScript(_script);
    }
    if (!mounted) return;
    await Navigator.of(context).pushReplacement(MaterialPageRoute(
      builder: (_) => TranscriptScreen(asr: widget.asr),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final en = _language == 'en';
    return Scaffold(
      appBar: AppBar(title: const Text('新對話')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 600),
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              _section('轉錄語言'),
              RadioGroup<String>(
                groupValue: _language,
                onChanged: (v) => setState(() => _language = v!),
                child: Column(
                  children: [
                    for (final (value, title) in languageOptions)
                      RadioListTile<String>(
                          value: value, title: Text(title)),
                  ],
                ),
              ),
              _section('輸出文字'),
              if (en)
                const ListTile(
                  leading: Icon(Icons.lock_outline),
                  title: Text('英文'),
                  subtitle: Text('English 模型輸出，無需轉換'),
                  enabled: false,
                )
              else
                RadioGroup<String>(
                  groupValue: _script,
                  onChanged: (v) => setState(() => _script = v!),
                  child: const Column(
                    children: [
                      RadioListTile<String>(
                          value: 'simplified', title: Text('簡體（模型原文）')),
                      RadioListTile<String>(
                          value: 'traditional',
                          title: Text('繁體（OpenCC 轉換）')),
                    ],
                  ),
                ),
              if (!en) _modelHint() ?? const SizedBox.shrink(),
            ],
          ),
        ),
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
          child: FilledButton(
            onPressed: _start,
            style: FilledButton.styleFrom(minimumSize: const Size(0, 48)),
            child: const Text('開始錄音', style: TextStyle(fontSize: 16)),
          ),
        ),
      ),
    );
  }
}
