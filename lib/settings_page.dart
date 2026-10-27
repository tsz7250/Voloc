import 'package:flutter/material.dart';

import 'asr_models.dart';
import 'asr_service.dart';
import 'conversation_setup.dart' show languageLabel, languageOptions;

/// Full-page settings: default transcript language plus per-language model
/// management (choose bundled / a dedicated model, download, uninstall).
/// Punctuation needs no section — it downloads itself in the background.
class SettingsPage extends StatefulWidget {
  final AsrService asr;
  const SettingsPage({super.key, required this.asr});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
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

  Widget _section(String title) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 24, 4, 4),
        child: Text(title,
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
      );

  Widget _groupHeader(String title) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
        child: Text(title,
            style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.bold,
                letterSpacing: 1,
                color: Theme.of(context).colorScheme.onSurfaceVariant)),
      );

  String _stateText(DedicatedModel m) {
    final prog = _asr.downloads[m.id];
    if (prog != null) {
      return '下載中 ${modelSizeLabel(prog.downloadedBytes)} / '
          '${modelSizeLabel(prog.totalBytes)}';
    }
    return _downloaded(m) ? '已下載' : '未下載';
  }

  Widget _trailing(DedicatedModel m) {
    final prog = _asr.downloads[m.id];
    if (prog != null) {
      return SizedBox(
        width: 72,
        child: LinearProgressIndicator(
            value: prog.fraction <= 0 ? null : prog.fraction),
      );
    }
    if (_downloaded(m)) {
      return IconButton(
        icon: const Icon(Icons.delete_outline),
        tooltip: '刪除模型',
        onPressed: () => _confirmDelete(m),
      );
    }
    return IconButton(
      icon: const Icon(Icons.download_outlined),
      tooltip: '下載模型',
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
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('刪除${m.label}？'),
        content:
            Text('將釋放 ${modelSizeLabel(m.totalBytes)} 儲存空間，之後會自動改用內建模型。'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('取消')),
          TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('刪除')),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await _asr.deleteDedicated(m);
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final asr = _asr;
    return Scaffold(
      appBar: AppBar(title: const Text('設定')),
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
              _section('預設轉錄語言'),
              RadioGroup<String>(
                groupValue: asr.defaultLanguage,
                onChanged: (v) => asr.setDefaultLanguage(v!),
                child: Column(
                  children: [
                    for (final (value, title) in languageOptions)
                      RadioListTile<String>(
                          value: value, title: Text(title)),
                  ],
                ),
              ),
              _section('模型'),
              const Padding(
                padding: EdgeInsets.fromLTRB(4, 0, 4, 0),
                child: Text('每種語言選一個模型；未下載時自動改用其他可用模型。',
                    style: TextStyle(fontSize: 12)),
              ),
              for (final lang in const ['zh', 'yue', 'en']) ...[
                _groupHeader(languageLabel(lang)),
                RadioGroup<String>(
                  groupValue: asr.modelChoice[lang] ?? 'bundled',
                  onChanged: (v) => asr.setModelChoice(lang, v!),
                  child: Column(
                    children: [
                      if (bundledUsable(lang))
                        const RadioListTile<String>(
                          value: 'bundled',
                          title: Text('內建模型'),
                          subtitle: Text('無需下載'),
                        ),
                      for (final m in dedicatedModels)
                        if (m.supports(lang))
                          RadioListTile<String>(
                            value: m.id,
                            title: Text(
                                '${m.label}（${modelSizeLabel(m.totalBytes)}）'),
                            subtitle: Text(_stateText(m)),
                            secondary: _trailing(m),
                          ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
