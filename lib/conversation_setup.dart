import 'package:flutter/material.dart';

import 'asr_models.dart';
import 'asr_service.dart';
import 'l10n/app_localizations.dart';
import 'recording_page.dart';
import 'ui_common.dart';

/// Transcript languages shown everywhere (setup page, quick picker, settings,
/// wizard). Labels come from AppLocalizations — no helper copy, the labels
/// are self-explanatory.
const List<String> languageValues = ['zh', 'yue', 'en'];

String transcriptLanguageLabel(AppLocalizations l10n, String value) {
  switch (value) {
    case 'zh':
      return l10n.langZh;
    case 'yue':
      return l10n.langYue;
    case 'en':
      return l10n.langEn;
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

  Widget? _modelHint() {
    final asr = widget.asr;
    final l10n = AppLocalizations.of(context)!;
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
          child: Text(l10n.modelHint(m.label),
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
    final l10n = AppLocalizations.of(context)!;
    final en = _language == 'en';
    return Scaffold(
      appBar: AppBar(title: Text(l10n.newConversationTitle)),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 600),
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              sectionHeader(l10n.transcriptLanguage),
              RadioGroup<String>(
                groupValue: _language,
                onChanged: (v) => setState(() => _language = v!),
                child: Column(
                  children: [
                    for (final value in languageValues)
                      RadioListTile<String>(
                          value: value,
                          title: Text(transcriptLanguageLabel(l10n, value))),
                  ],
                ),
              ),
              sectionHeader(l10n.outputScript),
              if (en)
                ListTile(
                  leading: const Icon(Icons.lock_outline),
                  title: Text(l10n.scriptEnglishTitle),
                  subtitle: Text(l10n.scriptEnglishSubtitle),
                  enabled: false,
                )
              else
                RadioGroup<String>(
                  groupValue: _script,
                  onChanged: (v) => setState(() => _script = v!),
                  child: Column(
                    children: [
                      RadioListTile<String>(
                          value: 'simplified', title: Text(l10n.scriptSimplified)),
                      RadioListTile<String>(
                          value: 'traditional',
                          title: Text(l10n.scriptTraditional)),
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
            child: Text(l10n.startRecording, style: const TextStyle(fontSize: 16)),
          ),
        ),
      ),
    );
  }
}
