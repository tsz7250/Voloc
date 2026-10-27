import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'asr_models.dart';
import 'asr_service.dart';
import 'conversation_setup.dart' show languageOptions;

/// First-run wizard: pick the languages you'll use, optionally pick a model
/// per language (recommendation preselected, 'bundled' skips the download),
/// then download in the background. Everything can be changed later in the
/// settings page.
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
    for (final (v, _) in languageOptions) v: modelFor(v)?.id ?? 'bundled',
  };

  AsrService get _asr => widget.asr;

  int get _totalBytes {
    var total = 0;
    for (final lang in _langs) {
      final id = _choice[lang];
      if (id == null || id == 'bundled') continue;
      for (final m in dedicatedModels) {
        if (m.id == id) total += m.totalBytes;
      }
    }
    return total;
  }

  String _summaryText() {
    final parts = <String>[];
    for (final lang in _langs) {
      final id = _choice[lang];
      if (id == null || id == 'bundled') continue;
      for (final m in dedicatedModels) {
        if (m.id == id) parts.add(m.label);
      }
    }
    return parts.isEmpty ? '（無）' : parts.join('、');
  }

  Widget _section(String title) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 8, 4, 4),
        child: Text(title,
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
      );

  Future<void> _finish({required bool download}) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(OnboardingPage.donePref, '1');
    final langs = [
      for (final (v, _) in languageOptions)
        if (_langs.contains(v)) v,
    ];
    for (final lang in languageOptions.map((e) => e.$1)) {
      await _asr.setModelChoice(lang, _choice[lang] ?? 'bundled');
    }
    await _asr.setDefaultLanguage(langs.isEmpty ? 'zh' : langs.first);
    if (download && langs.isNotEmpty) {
      unawaited(_startDownloads(langs));
    }
    if (mounted) Navigator.of(context).pop();
  }

  /// Downloads run one at a time (each dedicated model's file list already
  /// includes the shared punctuation file); punctuation alone is fetched
  /// last when nothing else needed it.
  Future<void> _startDownloads(List<String> langs) async {
    await _asr.ensureModelsDir();
    for (final lang in langs) {
      final id = _choice[lang];
      if (id == null || id == 'bundled') continue;
      for (final m in dedicatedModels) {
        if (m.id == id) {
          try {
            await _asr.downloadDedicated(m);
          } catch (_) {}
          break;
        }
      }
    }
    final dir = _asr.modelsDir;
    if (dir != null && !punctModel.isDownloaded(dir)) {
      try {
        await _asr.downloadDedicated(punctModel);
      } catch (_) {}
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 600),
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                const SizedBox(height: 16),
                Icon(Icons.graphic_eq_rounded, size: 56, color: scheme.primary),
                const SizedBox(height: 16),
                const Center(
                  child: Text('歡迎使用即時轉錄',
                      style: TextStyle(fontSize: 24, fontWeight: FontWeight.w600)),
                ),
                const SizedBox(height: 8),
                Center(
                  child: Text(
                    '選擇會用的語言下載對應模型；也可以略過，直接用內建模型開始。',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                        fontSize: 14, color: scheme.onSurfaceVariant),
                  ),
                ),
                const SizedBox(height: 16),
                _section('我的語言'),
                for (final (value, title) in languageOptions)
                  CheckboxListTile(
                    value: _langs.contains(value),
                    onChanged: (on) => setState(() {
                      on == true ? _langs.add(value) : _langs.remove(value);
                    }),
                    title: Text(title),
                    subtitle: () {
                      final m = modelFor(value);
                      return m == null
                          ? null
                          : Text('建議：${m.label}（${modelSizeLabel(m.totalBytes)}）');
                    }(),
                  ),
                for (final (value, title) in languageOptions)
                  if (_langs.contains(value)) ...[
                    _section('$title模型'),
                    RadioGroup<String>(
                      groupValue: _choice[value] ?? 'bundled',
                      onChanged: (v) => setState(() => _choice[value] = v!),
                      child: Column(
                        children: [
                          if (bundledUsable(value))
                            const RadioListTile<String>(
                              value: 'bundled',
                              title: Text('內建模型（不下載）'),
                            ),
                          for (final m in dedicatedModels)
                            if (m.supports(value))
                              RadioListTile<String>(
                                value: m.id,
                                title: Text(
                                    '${m.label}（${modelSizeLabel(m.totalBytes)}）'),
                                subtitle: m.id == modelFor(value)?.id
                                    ? const Text('建議')
                                    : null,
                              ),
                        ],
                      ),
                    ),
                  ],
                if (_langs.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(4, 16, 4, 0),
                    child: Text(
                        '將下載：${_summaryText()}（${modelSizeLabel(_totalBytes)}）',
                        style: const TextStyle(fontSize: 14)),
                  ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
                  child: Text('標點模型會一併自動下載，用於自動加標點。',
                      style: TextStyle(
                          fontSize: 12, color: scheme.onSurfaceVariant)),
                ),
              ],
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
              FilledButton(
                onPressed: () => _finish(download: true),
                style:
                    FilledButton.styleFrom(minimumSize: const Size(0, 48)),
                child: Text(
                  _langs.isEmpty
                      ? '開始使用'
                      : '下載並開始（${modelSizeLabel(_totalBytes)}）',
                  style: const TextStyle(fontSize: 16),
                ),
              ),
              TextButton(
                onPressed: () => _finish(download: false),
                child: const Text('略過，先用內建模型'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
