import 'package:flutter/material.dart';

import 'app_settings.dart';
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
  late bool _useRemote = kSettings.remoteEnabled;

  bool get _hasRemote => kSettings.remoteConfig.isConfigured;

  @override
  void initState() {
    super.initState();
    // For the "model not downloaded yet" hint; harmless if it fails.
    widget.asr
        .ensureModelsDir()
        .then((_) => mounted ? setState(() {}) : null);
  }

  Widget? _modelHint() {
    if (_hasRemote && _useRemote) return null;
    final asr = widget.asr;
    final l10n = AppLocalizations.of(context)!;
    final choice = asr.modelChoice[_language];
    if (choice == null || choice == bundledId) return null;
    final m = modelById(choice);
    final dir = asr.modelsDir;
    if (m == null || (dir != null && m.isDownloaded(dir))) return null;
    final color = Theme.of(context).colorScheme.onSurfaceVariant;
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 4, 4, 0),
      child: Row(children: [
        Icon(Icons.info_outline, size: 16, color: color),
        const SizedBox(width: 6),
        Expanded(
          child: Text(l10n.modelHint(modelLabel(m, l10n)),
              style: TextStyle(fontSize: 12, color: color)),
        ),
      ]),
    );
  }

  Future<void> _start() async {
    if (_hasRemote) {
      await kSettings.setRemoteEnabled(_useRemote);
    }
    await widget.asr.setSessionLanguage(_language);
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => TranscriptScreen(asr: widget.asr),
      ),
    );
    if (mounted) Navigator.of(context).pop();
  }

  Widget _languageRadios(AppLocalizations l10n) => RadioGroup<String>(
        groupValue: _language,
        onChanged: (v) => setState(() => _language = v!),
        child: Column(
          children: [
            for (final value in languageValues)
              RadioListTile<String>(
                value: value,
                title: Text(transcriptLanguageLabel(l10n, value)),
              ),
          ],
        ),
      );

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final usingRemote = _hasRemote && _useRemote;
    return Scaffold(
      appBar: AppBar(title: Text(l10n.newConversationTitle)),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 600),
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              if (_hasRemote) ...[
                sectionHeader(l10n.modelsSection),
                SegmentedButton<bool>(
                  segments: [
                    ButtonSegment(
                      value: true,
                      icon: const Icon(Icons.computer_outlined),
                      label: Text(l10n.remoteModelName),
                    ),
                    ButtonSegment(
                      value: false,
                      icon: const Icon(Icons.smartphone),
                      label: Text(l10n.localModelName),
                    ),
                  ],
                  selected: {_useRemote},
                  onSelectionChanged: (s) =>
                      setState(() => _useRemote = s.first),
                ),
                const SizedBox(height: 12),
              ],
              if (usingRemote)
                ExpansionTile(
                  tilePadding: const EdgeInsets.symmetric(horizontal: 4),
                  shape: const Border(),
                  collapsedShape: const Border(),
                  title: Text(l10n.fallbackLanguageTitle),
                  subtitle: Text(
                    '${transcriptLanguageLabel(l10n, _language)} · '
                    '${l10n.fallbackLanguageHint}',
                    style: TextStyle(
                      fontSize: 12,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                  children: [_languageRadios(l10n)],
                )
              else ...[
                sectionHeader(l10n.transcriptLanguage),
                _languageRadios(l10n),
                if (_language != 'en') _modelHint() ?? const SizedBox.shrink(),
              ],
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
