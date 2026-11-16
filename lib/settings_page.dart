import 'package:flutter/material.dart';

import 'app_settings.dart';
import 'asr_models.dart';
import 'asr_service.dart';
import 'conversation_setup.dart'
    show languageValues, transcriptLanguageLabel;
import 'l10n/app_localizations.dart';
import 'ui_common.dart';

/// Full-page settings, iOS-style: the main page shows grouped cards with the
/// current value per row; tapping a row opens a sub-page to change it. The
/// theme is the exception — three short options render as an inline
/// SegmentedButton. Model management (choose a dedicated model, download,
/// uninstall) lives one level down per language. Punctuation needs
/// no entry — it downloads itself in the background.
class SettingsPage extends StatefulWidget {
  final AsrService asr;
  const SettingsPage({super.key, required this.asr});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  AsrService get _asr => widget.asr;

  @override
  void initState() {
    super.initState();
    _asr.addListener(_onAsrChanged);
    // Download-state checks need the models directory; tolerate failure.
    _asr.ensureModelsDir().then((_) => mounted ? setState(() {}) : null);
  }

  @override
  void dispose() {
    _asr.removeListener(_onAsrChanged);
    super.dispose();
  }

  void _onAsrChanged() {
    if (mounted) setState(() {});
  }

  /// Grouped card holding one section's rows.
  Widget _card(List<Widget> children) =>
      Card(margin: EdgeInsets.zero, child: Column(children: children));

  void _open(WidgetBuilder builder) {
    Navigator.of(context).push(MaterialPageRoute<void>(builder: builder));
  }

  /// The model the user picked for [language]; the legacy 'bundled' value
  /// shows the recommended model's label.
  String _modelLabel(String language, AppLocalizations l10n) {
    final id = _asr.modelChoice[language] ?? bundledId;
    final effective = id == bundledId ? modelFor(language)?.id : id;
    final m = modelById(effective ?? '');
    return m == null ? l10n.bundledModel : modelLabel(m, l10n);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return Scaffold(
      appBar: AppBar(title: Text(l10n.settings)),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 600),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
            children: [
              sectionHeader(l10n.appearance),
              _card([
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: ListenableBuilder(
                    listenable: kSettings,
                    builder: (context, _) => SegmentedButton<ThemeMode>(
                      segments: [
                        ButtonSegment(
                            value: ThemeMode.system,
                            label: Text(l10n.themeSystem)),
                        ButtonSegment(
                            value: ThemeMode.light,
                            label: Text(l10n.themeLight)),
                        ButtonSegment(
                            value: ThemeMode.dark, label: Text(l10n.themeDark)),
                      ],
                      selected: {kSettings.themeMode},
                      onSelectionChanged: (s) => kSettings.setThemeMode(s.first),
                    ),
                  ),
                ),
              ]),
              sectionHeader(l10n.language),
              _card([
                ListTile(
                  leading: const Icon(Icons.translate),
                  title: Text(l10n.uiLanguage),
                  trailing:
                      valueTrailing(context, localeLabel(l10n)),
                  onTap: () => _open((_) => const LanguageSettingsPage()),
                ),
                ListTile(
                  leading: const Icon(Icons.graphic_eq),
                  title: Text(l10n.defaultTranscriptLanguage),
                  trailing: valueTrailing(context, 
                      transcriptLanguageLabel(l10n, _asr.defaultLanguage)),
                  onTap: () => _open(
                      (_) => _DefaultLanguagePage(asr: _asr)),
                ),
              ]),
              sectionHeader(l10n.modelsSection),
              _card([
                for (final lang in languageValues)
                  ListTile(
                    leading: const Icon(Icons.memory),
                    title: Text(transcriptLanguageLabel(l10n, lang)),
                    trailing: valueTrailing(context, _modelLabel(lang, l10n)),
                    onTap: () => _open(
                        (_) => _ModelSettingsPage(asr: _asr, language: lang)),
                  ),
              ]),
            ],
          ),
        ),
      ),
    );
  }
}

/// Sub-page: UI language. Tapping an option applies it immediately. Shared
/// by the settings page and the onboarding wizard.
class LanguageSettingsPage extends StatelessWidget {
  const LanguageSettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return Scaffold(
      appBar: AppBar(title: Text(l10n.uiLanguage)),
      body: ListenableBuilder(
        listenable: kSettings,
        builder: (context, _) => RadioGroup<String>(
          groupValue: kSettings.localeCode,
          onChanged: (v) => kSettings.setLocaleCode(v!),
          child: ListView(children: [
            RadioListTile<String>(
                value: 'system', title: Text(l10n.localeSystem)),
            RadioListTile<String>(
                value: 'zhHant', title: Text(l10n.localeZhHant)),
            RadioListTile<String>(
                value: 'zhHans', title: Text(l10n.localeZhHans)),
            RadioListTile<String>(value: 'en', title: Text(l10n.localeEn)),
          ]),
        ),
      ),
    );
  }
}

/// Sub-page: default transcript language for new conversations.
class _DefaultLanguagePage extends StatelessWidget {
  final AsrService asr;
  const _DefaultLanguagePage({required this.asr});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return Scaffold(
      appBar: AppBar(title: Text(l10n.defaultTranscriptLanguage)),
      body: ListenableBuilder(
        listenable: asr,
        builder: (context, _) => RadioGroup<String>(
          groupValue: asr.defaultLanguage,
          onChanged: (v) => asr.setDefaultLanguage(v!),
          child: ListView(children: [
            for (final lang in languageValues)
              RadioListTile<String>(
                  value: lang,
                  title: Text(transcriptLanguageLabel(l10n, lang))),
          ]),
        ),
      ),
    );
  }
}

/// Sub-page: model management for one language — choose bundled or a
/// dedicated model, download, uninstall.
class _ModelSettingsPage extends StatefulWidget {
  final AsrService asr;
  final String language;
  const _ModelSettingsPage({required this.asr, required this.language});

  @override
  State<_ModelSettingsPage> createState() => _ModelSettingsPageState();
}

class _ModelSettingsPageState extends State<_ModelSettingsPage> {
  String? _error;

  AsrService get _asr => widget.asr;

  @override
  void initState() {
    super.initState();
    _asr.addListener(_onAsrChanged);
    // Download-state checks need the models directory; tolerate failure.
    _asr.ensureModelsDir().then((_) => mounted ? setState(() {}) : null);
  }

  @override
  void dispose() {
    _asr.removeListener(_onAsrChanged);
    super.dispose();
  }

  void _onAsrChanged() {
    if (mounted) setState(() {});
  }

  bool _downloaded(DedicatedModel m) =>
      _asr.modelsDir != null && m.isDownloaded(_asr.modelsDir!);

  String _stateText(DedicatedModel m, AppLocalizations l10n) {
    final prog = _asr.downloads[m.id];
    if (prog != null) {
      return l10n.downloading(
          modelSizeLabel(prog.downloadedBytes), modelSizeLabel(prog.totalBytes));
    }
    return _downloaded(m) ? l10n.downloaded : l10n.notDownloaded;
  }

  Widget _trailing(DedicatedModel m, AppLocalizations l10n) {
    final prog = _asr.downloads[m.id];
    if (prog != null) {
      return SizedBox(
        width: 72,
        child: RoundedProgress(
            value: prog.fraction <= 0 ? null : prog.fraction),
      );
    }
    if (_downloaded(m)) {
      return IconButton(
        icon: const Icon(Icons.delete_outline),
        tooltip: (_asr.modelInUse?.call(m.id) ?? false)
            ? l10n.modelInUse
            : l10n.deleteModelTooltip,
        onPressed: (_asr.modelInUse?.call(m.id) ?? false)
            ? null
            : () => _confirmDelete(m),
      );
    }
    return IconButton(
      icon: const Icon(Icons.download_outlined),
      tooltip: l10n.downloadModelTooltip,
      onPressed: () => _download(m),
    );
  }

  Future<void> _download(DedicatedModel m) async {
    setState(() => _error = null);
    try {
      await _asr.downloadDedicated(m);
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
  }

  Future<void> _confirmDelete(DedicatedModel m) async {
    final l10n = AppLocalizations.of(context)!;
    final ok = await showConfirmDialog(
      context: context,
      title: l10n.deleteModelTitle(modelLabel(m, l10n)),
      body: l10n.deleteModelBody(modelSizeLabel(m.totalBytes)),
      confirmLabel: l10n.delete,
      cancelLabel: l10n.cancel,
      destructive: true,
    );
    if (!ok) return;
    try {
      await _asr.deleteDedicated(m);
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return Scaffold(
      appBar: AppBar(
          title: Text(
              l10n.langModelsSection(transcriptLanguageLabel(l10n, widget.language)))),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 600),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
            children: [
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
                  child: Text(_error!,
                      style: TextStyle(color: Theme.of(context).colorScheme.error)),
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 0, 4, 0),
                child: Text(l10n.modelsHint,
                    style: const TextStyle(fontSize: 12)),
              ),
              RadioGroup<String>(
                groupValue: _asr.modelChoice[widget.language] ?? bundledId,
                onChanged: (v) => _asr.setModelChoice(widget.language, v!),
                child: Column(
                  children: [
                    for (final m in dedicatedModels)
                      if (m.supports(widget.language))
                        RadioListTile<String>(
                          value: m.id,
                          title: Text(
                              '${modelLabel(m, l10n)}（${modelSizeLabelPlus(m, l10n)}）'),
                          subtitle: Text(_stateText(m, l10n)),
                          secondary: _trailing(m, l10n),
                        ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
