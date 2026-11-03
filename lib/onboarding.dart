import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'asr_models.dart';
import 'asr_service.dart';
import 'app_settings.dart';
import 'conversation_setup.dart'
    show languageValues, transcriptLanguageLabel;
import 'l10n/app_localizations.dart';
import 'ui_common.dart';

/// First-run wizard, multi-level like the settings page: pick the UI language
/// (applies at once), pick the languages you'll use, then per language pick a
/// model on a sub-page (recommendation preselected). Pressing download moves
/// to a progress step; the app is entered only when the downloads finish —
/// there is no bundled fallback, so the download is mandatory. Everything can
/// be changed later in the settings page.
class OnboardingPage extends StatefulWidget {
  final AsrService asr;
  const OnboardingPage({super.key, required this.asr});

  static const donePref = 'asr.onboarding.done';

  @override
  State<OnboardingPage> createState() => _OnboardingPageState();
}

class _OnboardingPageState extends State<OnboardingPage> {
  final Set<String> _langs = {};
  final Map<String, String> _choice = {
    for (final v in languageValues) v: modelFor(v)?.id ?? 'bundled',
  };

  /// Download step: the wizard body is replaced by per-model progress until
  /// every chosen model is on disk (mandatory — no skip).
  bool _downloading = false;
  String? _error;
  List<DedicatedModel> _targets = const [];

  AsrService get _asr => widget.asr;

  DedicatedModel? _modelById(String id) {
    for (final m in dedicatedModels) {
      if (m.id == id) return m;
    }
    return null;
  }

  int get _totalBytes {
    var total = 0;
    for (final lang in _langs) {
      final id = _choice[lang];
      if (id == null || id == 'bundled') continue;
      total += _modelById(id)?.totalBytes ?? 0;
    }
    return total;
  }

  String _summaryText(AppLocalizations l10n) {
    final parts = <String>[];
    for (final lang in _langs) {
      final id = _choice[lang];
      if (id == null || id == 'bundled') continue;
      final m = _modelById(id);
      if (m != null) parts.add(m.label);
    }
    return parts.isEmpty ? l10n.none : parts.join('、');
  }

  String _modelLabel(String lang, AppLocalizations l10n) {
    final m = _modelById(_choice[lang] ?? 'bundled');
    return m?.label ?? l10n.bundledModel;
  }

  /// The UI-language sheet: the value is applied after the sheet closes, so
  /// the language never flips while the sheet is open.
  Future<void> _pickLocale() async {
    final l10n = AppLocalizations.of(context)!;
    final v = await showModalBottomSheet<String>(
      context: context,
      builder: (_) => _RadioSheet(
        title: l10n.uiLanguage,
        current: kSettings.localeCode,
        options: [
          _RadioSheetOption('system', l10n.localeSystem),
          _RadioSheetOption('zhHant', l10n.localeZhHant),
          _RadioSheetOption('zhHans', l10n.localeZhHans),
          _RadioSheetOption('en', l10n.localeEn),
        ],
      ),
    );
    if (v != null) await kSettings.setLocaleCode(v);
  }

  Future<void> _pickModel(String lang) async {
    final l10n = AppLocalizations.of(context)!;
    final rec = modelFor(lang)?.id;
    final v = await showModalBottomSheet<String>(
      context: context,
      builder: (_) => _RadioSheet(
        title: l10n.langModelsSection(transcriptLanguageLabel(l10n, lang)),
        current: _choice[lang] ?? 'bundled',
        options: [
          for (final m in dedicatedModels)
            if (m.supports(lang))
              _RadioSheetOption(
                  m.id, '${m.label}（${modelSizeLabel(m.totalBytes)}）',
                  m.id == rec ? l10n.recommendedShort : null),
        ],
      ),
    );
    if (v != null) setState(() => _choice[lang] = v);
  }

  /// Persists choices and marks onboarding done.
  Future<void> _persistChoices() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(OnboardingPage.donePref, '1');
    for (final lang in languageValues) {
      await _asr.setModelChoice(lang, _choice[lang] ?? 'bundled');
    }
    final langs = [
      for (final v in languageValues)
        if (_langs.contains(v)) v,
    ];
    await _asr.setDefaultLanguage(langs.isEmpty ? 'zh' : langs.first);
  }

  /// The download button: persist, then switch to the progress step. Without
  /// models to fetch, enter the app right away (punctuation still downloads
  /// in the background).
  Future<void> _start() async {
    _targets = [
      for (final lang in languageValues)
        if (_langs.contains(lang))
          for (final m in dedicatedModels)
            if (m.id == _choice[lang]) m,
    ];
    await _persistChoices();
    if (!mounted) return;
    if (_targets.isEmpty) {
      _fetchPunctInBackground();
      Navigator.of(context).pop();
      return;
    }
    setState(() {
      _downloading = true;
      _error = null;
    });
    await _runDownloads();
    if (!mounted) return;
    if (_error == null) {
      _fetchPunctInBackground();
      Navigator.of(context).pop();
    } else {
      setState(() {}); // stay on the progress step with retry
    }
  }

  Future<void> _retry() async {
    setState(() => _error = null);
    await _runDownloads();
    if (!mounted) return;
    if (_error == null) {
      _fetchPunctInBackground();
      Navigator.of(context).pop();
    } else {
      setState(() {});
    }
  }

  /// Downloads run one at a time; the downloader skips files already on disk,
  /// so a retry resumes from the first missing file.
  Future<void> _runDownloads() async {
    await _asr.ensureModelsDir();
    for (final m in _targets) {
      try {
        await _asr.downloadDedicated(m);
      } catch (e) {
        if (mounted) setState(() => _error = '$e');
        return;
      }
    }
  }

  /// Punctuation alone is fetched in the background — never blocks the
  /// wizard; every dedicated model already carries it in its file list.
  void _fetchPunctInBackground() {
    unawaited(() async {
      await _asr.ensureModelsDir();
      final dir = _asr.modelsDir;
      if (dir == null || punctModel.isDownloaded(dir)) return;
      try {
        await _asr.downloadDedicated(punctModel);
      } catch (_) {}
    }());
  }

  bool _downloaded(DedicatedModel m) =>
      _asr.modelsDir != null && m.isDownloaded(_asr.modelsDir!);

  /// Progress step: a download hero, one card per target model, and the
  /// error/retry card when a download fails.
  List<Widget> _progressChildren(AppLocalizations l10n) => [
        const SizedBox(height: 16),
        Center(
          child: Container(
            width: 72,
            height: 72,
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.primaryContainer,
              borderRadius: BorderRadius.circular(24),
            ),
            child: Icon(Icons.download_rounded,
                size: 32, color: Theme.of(context).colorScheme.primary),
          ),
        ),
        const SizedBox(height: 16),
        Center(
          child: Text(
            l10n.willDownload(_summaryText(l10n), modelSizeLabel(_totalBytes)),
            textAlign: TextAlign.center,
            style: TextStyle(
                color: Theme.of(context).colorScheme.onSurfaceVariant),
          ),
        ),
        const SizedBox(height: 16),
        ListenableBuilder(
          listenable: _asr,
          builder: (context, _) => Column(
            children: [
              for (final m in _targets)
                _ModelProgressCard(
                    model: m, asr: _asr, downloaded: _downloaded(m)),
            ],
          ),
        ),
        if (_error != null) ...[
          const SizedBox(height: 8),
          Card(
            color: Theme.of(context).colorScheme.errorContainer,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(children: [
                    Icon(Icons.error_outline,
                        size: 20,
                        color: Theme.of(context).colorScheme.onErrorContainer),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(l10n.downloadFailed(_error!),
                          style: TextStyle(
                              color: Theme.of(context)
                                  .colorScheme
                                  .onErrorContainer)),
                    ),
                  ]),
                  const SizedBox(height: 8),
                  Align(
                    alignment: Alignment.centerRight,
                    child: FilledButton.tonal(
                      onPressed: _retry,
                      child: Text(l10n.retry),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
          child: Text(l10n.punctHint,
              style: TextStyle(
                  fontSize: 12,
                  color: Theme.of(context).colorScheme.onSurfaceVariant)),
        ),
      ];

  List<Widget> _pickingChildren(AppLocalizations l10n) => [
        const SizedBox(height: 16),
        Icon(Icons.graphic_eq_rounded, size: 56,
            color: Theme.of(context).colorScheme.primary),
        const SizedBox(height: 16),
        Center(
          child: Text(l10n.welcomeTitle,
              style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w600)),
        ),
        const SizedBox(height: 8),
        Center(
          child: Text(
            l10n.welcomeBody,
            textAlign: TextAlign.center,
            style: TextStyle(
                fontSize: 14,
                color: Theme.of(context).colorScheme.onSurfaceVariant),
          ),
        ),
        const SizedBox(height: 16),
        Card(
          margin: EdgeInsets.zero,
          child: ListTile(
            leading: const Icon(Icons.translate),
            title: Text(l10n.uiLanguage),
            trailing: valueTrailing(context, localeLabel(l10n)),
            onTap: _pickLocale,
          ),
        ),
        sectionHeader(l10n.languagesAndModels),
        Card(
          margin: EdgeInsets.zero,
          child: Column(
            children: [
              for (final value in languageValues)
                CheckboxListTile(
                  controlAffinity: ListTileControlAffinity.leading,
                  value: _langs.contains(value),
                  onChanged: (on) => setState(() {
                    on == true ? _langs.add(value) : _langs.remove(value);
                  }),
                  title: Text(transcriptLanguageLabel(l10n, value)),
                  subtitle: () {
                    final m = modelFor(value);
                    return m == null
                        ? null
                        : Text(l10n.recommended(
                            m.label, modelSizeLabel(m.totalBytes)));
                  }(),
                  // secondary sits opposite the checkbox (trailing side) and
                  // opens the model sheet without toggling; shown only while
                  // the language is selected.
                  secondary: _langs.contains(value)
                      ? GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () => _pickModel(value),
                          child: valueTrailing(
                              context, _modelLabel(value, l10n)),
                        )
                      : null,
                ),
            ],
          ),
        ),
        if (_langs.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 16, 4, 0),
            child: Text(
                l10n.willDownload(
                    _summaryText(l10n), modelSizeLabel(_totalBytes)),
                style: const TextStyle(fontSize: 14)),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
          child: Text(l10n.punctHint,
              style: TextStyle(
                  fontSize: 12,
                  color: Theme.of(context).colorScheme.onSurfaceVariant)),
        ),
      ];

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 600),
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: _downloading
                  ? _progressChildren(l10n)
                  : _pickingChildren(l10n),
            ),
          ),
        ),
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (!_downloading)
                FilledButton(
                  onPressed: _start,
                  style: FilledButton.styleFrom(minimumSize: const Size(0, 48)),
                  child: Text(
                    _langs.isEmpty
                        ? l10n.getStarted
                        : l10n.downloadAndStart(modelSizeLabel(_totalBytes)),
                    style: const TextStyle(fontSize: 16),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// One model's download card: status icon, name, percent, thick rounded
/// progress bar and status text. Presentational only — rebuilds come from
/// the ListenableBuilder that hosts it.
class _ModelProgressCard extends StatelessWidget {
  final DedicatedModel model;
  final AsrService asr;
  final bool downloaded;
  const _ModelProgressCard(
      {required this.model, required this.asr, required this.downloaded});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final scheme = Theme.of(context).colorScheme;
    final prog = asr.downloads[model.id];
    final downloading = prog != null;
    final percent =
        downloading && prog.fraction > 0 ? '${(prog.fraction * 100).round()}%' : null;
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            downloaded
                ? Icon(Icons.check_circle_rounded, color: scheme.primary)
                : downloading
                    ? Icon(Icons.downloading_rounded, color: scheme.primary)
                    : Icon(Icons.cloud_download_outlined,
                        color: scheme.onSurfaceVariant),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(children: [
                    Expanded(
                      child: Text(model.label,
                          style: const TextStyle(
                              fontSize: 16, fontWeight: FontWeight.w600)),
                    ),
                    if (percent != null)
                      Text(percent,
                          style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w500,
                              color: scheme.onSurfaceVariant)),
                  ]),
                  const SizedBox(height: 10),
                  RoundedProgress(
                    value: downloading
                        ? (prog.fraction <= 0 ? null : prog.fraction)
                        : (downloaded ? 1 : 0),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    downloading
                        ? l10n.downloading(modelSizeLabel(prog.downloadedBytes),
                            modelSizeLabel(prog.totalBytes))
                        : downloaded
                            ? l10n.downloaded
                            : l10n.notDownloaded,
                    style:
                        TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Selection sheet: tap a tile, options slide up, tapping one returns it and
/// closes — collapse and selection in one step, same idiom as the quick
/// picker sheet on the recording page.
class _RadioSheetOption {
  final String value;
  final String label;
  final String? subtitle;
  const _RadioSheetOption(this.value, this.label, [this.subtitle]);
}

class _RadioSheet extends StatelessWidget {
  final String title;
  final String current;
  final List<_RadioSheetOption> options;
  const _RadioSheet(
      {required this.title, required this.current, required this.options});

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
            maxHeight: MediaQuery.of(context).size.height * 0.75),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
                child: Text(title,
                    style: const TextStyle(
                        fontSize: 16, fontWeight: FontWeight.w600)),
              ),
              RadioGroup<String>(
                groupValue: current,
                onChanged: (v) => Navigator.pop(context, v),
                child: Column(
                  children: [
                    for (final o in options)
                      RadioListTile<String>(
                        value: o.value,
                        title: Text(o.label),
                        subtitle:
                            o.subtitle == null ? null : Text(o.subtitle!),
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

