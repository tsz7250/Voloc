import 'package:flutter/material.dart';

import 'app_settings.dart';
import 'asr_models.dart';
import 'asr_service.dart';
import 'conversation_setup.dart'
    show languageValues, transcriptLanguageLabel;
import 'l10n/app_localizations.dart';
import 'remote_asr.dart';
import 'translation_service.dart' show SubtitleMode;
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
                ListenableBuilder(
                  listenable: kSettings,
                  builder: (context, _) => ListTile(
                    leading: const Icon(Icons.text_fields),
                    title: Text(l10n.chineseScriptTitle),
                    trailing: valueTrailing(
                      context,
                      kSettings.chineseScript == 'traditional'
                          ? l10n.subtitleScriptTraditional
                          : l10n.subtitleScriptSimplified,
                    ),
                    onTap: () => _open((_) => const _ChineseScriptPage()),
                  ),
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
              sectionHeader(l10n.subtitleSection),
              _card([
                // The two-value summary lives in the subtitle (full row
                // width) — long English labels would squeeze the title
                // into vertical wrapping if stuffed into the trailing.
                ListenableBuilder(
                  listenable: kSettings,
                  builder: (context, _) {
                    final color =
                        Theme.of(context).colorScheme.onSurfaceVariant;
                    return ListTile(
                      leading: const Icon(Icons.translate),
                      title: Text(l10n.subtitleSection),
                      subtitle: Text(
                        [
                          subtitleModeLabel(kSettings.subtitleMode, l10n),
                          subtitleModeLabel(kSettings.readingMode, l10n),
                        ].join('・'),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: color, fontSize: 13),
                      ),
                      trailing: Icon(Icons.chevron_right,
                          size: 20, color: color),
                      onTap: () => _open((_) => const _TranslationPage()),
                    );
                  },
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
              sectionHeader(l10n.remoteSection),
              const _RemotePcCard(),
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

/// Sub-page: unified Chinese script (transcript, subtitle translation, export).
class _ChineseScriptPage extends StatelessWidget {
  const _ChineseScriptPage();

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return Scaffold(
      appBar: AppBar(title: Text(l10n.chineseScriptTitle)),
      body: ListenableBuilder(
        listenable: kSettings,
        builder: (context, _) => RadioGroup<String>(
          groupValue: kSettings.chineseScript,
          onChanged: (v) => kSettings.setChineseScript(v!),
          child: ListView(children: [
            RadioListTile<String>(
                value: 'simplified', title: Text(l10n.scriptSimplified)),
            RadioListTile<String>(
                value: 'traditional', title: Text(l10n.scriptTraditional)),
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

/// Sub-page: translation display modes — live and reading.
class _TranslationPage extends StatelessWidget {
  const _TranslationPage();

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    Widget modeGroup(
      String title,
      SubtitleMode current,
      ValueChanged<SubtitleMode> onSelect,
    ) =>
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            sectionHeader(title),
            RadioGroup<SubtitleMode>(
              groupValue: current,
              onChanged: (v) => onSelect(v!),
              child: Column(
                children: [
                  for (final mode in SubtitleMode.values)
                    RadioListTile<SubtitleMode>(
                      value: mode,
                      title: Text(subtitleModeLabel(mode, l10n)),
                    ),
                ],
              ),
            ),
          ],
        );

    return Scaffold(
      appBar: AppBar(title: Text(l10n.subtitleSection)),
      body: ListenableBuilder(
        listenable: kSettings,
        builder: (context, _) => ListView(children: [
          modeGroup(l10n.subtitleLiveTitle, kSettings.subtitleMode,
              kSettings.setSubtitleMode),
          modeGroup(l10n.subtitleReadingTitle, kSettings.readingMode,
              kSettings.setReadingMode),
        ]),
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
                groupValue: () {
                  final id = _asr.modelChoice[widget.language] ?? bundledId;
                  return id == bundledId ? modelFor(widget.language)?.id : id;
                }(),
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

/// 區網電腦設定卡 — IP/埠/配對碼與按鍵連線測試。
class _RemotePcCard extends StatefulWidget {
  const _RemotePcCard();

  @override
  State<_RemotePcCard> createState() => _RemotePcCardState();
}

class _RemotePcCardState extends State<_RemotePcCard> {
  late final TextEditingController _host;
  late final TextEditingController _port;
  late final TextEditingController _token;
  bool _testing = false;
  bool? _connected;
  RemoteClient? _probe;

  @override
  void initState() {
    super.initState();
    _host = TextEditingController(text: kSettings.remoteHost);
    _port = TextEditingController(text: '${kSettings.remotePort}');
    _token = TextEditingController(text: kSettings.remoteToken);
  }

  @override
  void dispose() {
    _probe?.dispose();
    _host.dispose();
    _port.dispose();
    _token.dispose();
    super.dispose();
  }

  RemoteConfig get _cfg {
    final host = _host.text.trim();
    final port = int.tryParse(_port.text.trim()) ?? 8766;
    final token = _token.text.trim();
    final configured = host.isNotEmpty && token.isNotEmpty;
    // 首次配對預設啟用；已配對時保留新增對話頁選好的偏好。
    final enabled = configured &&
        (!kSettings.remoteConfig.isConfigured || kSettings.remoteEnabled);
    return RemoteConfig(
      enabled: enabled,
      host: host,
      port: port,
      token: token,
    );
  }

  /// 儲存並以短生命週期 client 實測握手，即時顯示成敗。
  Future<void> _save() async {
    final cfg = _cfg;
    await kSettings.setRemoteConfig(cfg);
    _probe?.dispose();
    _probe = null;
    if (!cfg.isConfigured) {
      if (mounted) setState(() => (_testing = false, _connected = null));
      return;
    }
    if (mounted) setState(() => (_testing = true, _connected = null));
    // 探測一律用 enabled: true，即使目前偏好選手機模型也能測試電腦連線。
    final probeCfg = RemoteConfig(
        enabled: true, host: cfg.host, port: cfg.port, token: cfg.token);
    final client = RemoteClient(config: probeCfg);
    _probe = client;
    final ok = await client.connect();
    client.dispose();
    if (_probe == client) _probe = null;
    if (mounted) {
      setState(() {
        _testing = false;
        _connected = ok;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return Padding(
      padding: const EdgeInsets.all(12),
      child: Column(children: [
        if (_testing || _connected != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Row(children: [
              if (_testing)
                const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              else
                Icon(
                  _connected! ? Icons.computer_outlined : Icons.smartphone,
                  size: 18,
                  color: _connected!
                      ? Theme.of(context).colorScheme.primary
                      : Theme.of(context).colorScheme.outline,
                ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  _testing
                      ? l10n.remoteTesting
                      : (_connected! ? l10n.remoteTestOk : l10n.remoteTestFail),
                  style: TextStyle(
                    fontSize: 13,
                    color: _testing
                        ? Theme.of(context).colorScheme.onSurfaceVariant
                        : (_connected!
                            ? Theme.of(context).colorScheme.primary
                            : Theme.of(context).colorScheme.error),
                  ),
                ),
              ),
            ]),
          ),
        Text(l10n.remoteHint, style: const TextStyle(fontSize: 12)),
        const SizedBox(height: 8),
        TextField(
          controller: _host,
          decoration: InputDecoration(labelText: l10n.remoteHostLabel),
          keyboardType: TextInputType.url,
          onSubmitted: (_) => _save(),
        ),
        const SizedBox(height: 8),
        Row(children: [
          Expanded(
            child: TextField(
              controller: _port,
              decoration: InputDecoration(labelText: l10n.remotePortLabel),
              keyboardType: TextInputType.number,
              onSubmitted: (_) => _save(),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: TextField(
              controller: _token,
              decoration: InputDecoration(labelText: l10n.remoteTokenLabel),
              keyboardType: TextInputType.number,
              onSubmitted: (_) => _save(),
            ),
          ),
        ]),
        const SizedBox(height: 8),
        FilledButton.tonal(
          onPressed: _testing ? null : _save,
          child: Text(l10n.remoteConnectAction),
        ),
      ]),
    );
  }
}
