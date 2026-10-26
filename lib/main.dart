import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:record/record.dart';

import 'asr_models.dart';
import 'asr_service.dart';
import 'history_page.dart';
import 'model_downloader.dart';
import 'transcript_store.dart';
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
      home: const TranscriptScreen(),
    );
  }
}

class TranscriptScreen extends StatefulWidget {
  const TranscriptScreen({super.key});

  @override
  State<TranscriptScreen> createState() => _TranscriptScreenState();
}

class _TranscriptScreenState extends State<TranscriptScreen> {
  final AsrService _asr = AsrService();
  final AudioRecorder _recorder = AudioRecorder();
  final ScrollController _scroll = ScrollController();
  final Stopwatch _watch = Stopwatch();
  Timer? _ticker;

  bool _recording = false;
  bool _wasAtBottom = true;
  // History file for this recording (null until the first segment is saved)
  // plus the segment indices already written — each segment is stored once.
  final TranscriptStore _store = TranscriptStore();
  String? _savePath;
  final Set<int> _saved = {};
  // VAD wants exact 512-sample windows (silero window size).
  final List<double> _sampleBuffer = [];
  static const int _vadWindow = 512;
  StreamSubscription<Uint8List>? _micSub;

  @override
  void initState() {
    super.initState();
    _asr.addListener(_onEngineUpdate);
    _scroll.addListener(_onScroll);
  }

  void _onEngineUpdate() {
    if (_wasAtBottom) _scrollToEnd();
    _saveFinalized();
    setState(() {});
  }

  // Append each finalized segment to this recording's history file once its
  // display text is final (waits for OpenCC in traditional mode).
  void _saveFinalized() {
    for (final seg in _asr.finals) {
      if (seg.text.isEmpty || !seg.converted || !_saved.add(seg.index)) {
        continue;
      }
      _store.append(_savePath, seg.text).then((path) => _savePath = path);
    }
  }

  void _onScroll() {
    final pos = _scroll.position;
    _wasAtBottom = pos.maxScrollExtent - pos.pixels < 60;
  }

  void _scrollToEnd() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scroll.hasClients) return;
      _scroll.jumpTo(_scroll.position.maxScrollExtent);
    });
  }

  Future<void> _toggle() async {
    if (_recording) {
      await _stop();
    } else {
      await _start();
    }
  }

  Future<void> _start() async {
    if (!await _recorder.hasPermission()) return;
    if (_asr.state == EngineState.uninitialized) {
      await _asr.init();
      if (_asr.state == EngineState.error) return;
    } else {
      _asr.reset();
    }

    _savePath = null; // each recording becomes a new history file
    _saved.clear();

    _micSub = (await _recorder.startStream(const RecordConfig(
      encoder: AudioEncoder.pcm16bits,
      sampleRate: 16000,
      numChannels: 1,
    )))
        .listen((data) {
      final f = _toInt16Float32(data);
      // Feed the VAD exact 512-sample windows — matches the sherpa-onnx
      // official example; larger chunks left the VAD silent on device.
      _sampleBuffer.addAll(f);
      while (_sampleBuffer.length >= _vadWindow) {
        final chunk =
            Float32List.fromList(_sampleBuffer.sublist(0, _vadWindow));
        _sampleBuffer.removeRange(0, _vadWindow);
        _asr.acceptWaveform(chunk);
      }
    });

    _watch.reset();
    _watch.start();
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) => setState(() {}));
    _wasAtBottom = true;
    setState(() => _recording = true);
  }

  Future<void> _stop() async {
    await _micSub?.cancel();
    _micSub = null;
    await _recorder.stop();
    _sampleBuffer.clear();
    _asr.flush(); // emit any trailing open segment
    _watch.stop();
    _ticker?.cancel();
    setState(() => _recording = false);
  }

  // PCM16 little-endian bytes -> float32 in [-1, 1].
  static Float32List _toInt16Float32(Uint8List bytes) {
    final n = bytes.length ~/ 2;
    final out = Float32List(n);
    final bd = ByteData.sublistView(bytes);
    for (var i = 0; i < n; i++) {
      out[i] = bd.getInt16(i * 2, Endian.little) / 32768.0;
    }
    return out;
  }

  String get _elapsed {
    final s = _watch.elapsedMilliseconds ~/ 1000;
    return '${(s ~/ 60).toString().padLeft(2, '0')}:${(s % 60).toString().padLeft(2, '0')}';
  }

  Future<void> _showSettings() async {
    if (_asr.state == EngineState.uninitialized) {
      await _asr.init();
      if (_asr.state == EngineState.error) return;
    }
    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) => SettingsSheet(asr: _asr),
    );
    setState(() {}); // sheet changes may affect the transcript display
  }

  /// Per-conversation quick picker: changes the effective language/output
  /// script for THIS conversation only (defaults live in the settings sheet).
  Future<void> _showQuickPicker() async {
    if (_asr.state == EngineState.uninitialized) {
      await _asr.init();
      if (_asr.state == EngineState.error) return;
    }
    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      builder: (_) => _QuickPickerSheet(asr: _asr),
    );
    setState(() {});
  }

  String get _quickPickerLabel {
    final script =
        _asr.script == 'traditional' ? '繁' : '簡';
    return _asr.language == 'en'
        ? 'EN'
        : '${_languageLabel(_asr.language)}・$script';
  }

  @override
  void dispose() {
    _ticker?.cancel();
    _micSub?.cancel();
    _recorder.dispose();
    _scroll.dispose();
    _asr.removeListener(_onEngineUpdate);
    _asr.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final hasContent =
        _asr.finals.isNotEmpty || _asr.draft.isNotEmpty || _recording;

    return Scaffold(
      appBar: AppBar(
        title: const Text('即時轉錄'),
        centerTitle: true,
        actions: [
          if (_recording)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: Center(
                child: Row(children: [
                  Container(
                    width: 10,
                    height: 10,
                    decoration: BoxDecoration(
                      color: _asr.isSpeech ? Colors.redAccent : Colors.grey,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(_elapsed),
                ]),
              ),
            ),
          ActionChip(
            label: Text(_quickPickerLabel),
            tooltip: '本次對話的語言與輸出文字',
            onPressed: _showQuickPicker,
          ),
          IconButton(
            icon: const Icon(Icons.history),
            tooltip: '歷史對話',
            onPressed: () {
              Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const HistoryPage()),
              );
            },
          ),
          IconButton(
            icon: const Icon(Icons.settings_outlined),
            tooltip: '設定',
            onPressed: _showSettings,
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: _asr.state == EngineState.error
          ? Center(child: Text('初始化失敗：${_asr.error}'))
          : Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 600),
                child: Column(
                  children: [
                    Expanded(
                      child: !hasContent
                          ? const Center(
                              child: Text('按下方麥克風開始即時轉錄',
                                  style: TextStyle(color: Colors.grey)),
                            )
                          : ListView.builder(
                              controller: _scroll,
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 16, vertical: 12),
                              itemCount:
                                  _asr.finals.length + (_asr.draft.isEmpty ? 0 : 1),
                              itemBuilder: (context, i) {
                                if (i < _asr.finals.length) {
                                  final seg = _asr.finals[i];
                                  final pending = seg.text.isEmpty;
                                  return Padding(
                                    padding: const EdgeInsets.only(bottom: 10),
                                    child: Text(
                                      pending ? '…' : seg.text,
                                      style: TextStyle(
                                        fontSize: 17,
                                        height: 1.5,
                                        color: pending
                                            ? Colors.grey
                                            : Colors.white,
                                      ),
                                    ),
                                  );
                                }
                                // Draft line (pass 1, unpunctuated).
                                return Padding(
                                  padding: const EdgeInsets.only(bottom: 10),
                                  child: Text(
                                    _asr.draft,
                                    style: TextStyle(
                                      fontSize: 17,
                                      height: 1.5,
                                      fontStyle: FontStyle.italic,
                                      color: Colors.grey.shade500,
                                    ),
                                  ),
                                );
                              },
                            ),
                    ),
                    SafeArea(
                      child: Padding(
                        padding: const EdgeInsets.all(20),
                        child: Center(
                          child: _MicButton(
                            recording: _recording,
                            busy: _asr.state == EngineState.initializing,
                            onTap: _toggle,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
    );
  }
}

// ── Settings sheet ──

const List<(String, String, String)> _languageOptions = [
  ('zh', '中文（普通話）', '大部分是中文就選這個；夾英文單字也沒問題'),
  ('yue', '粵語', '廣東話'),
  ('en', 'English', '大部分是英文就選這個'),
];

String _languageLabel(String value) {
  for (final (v, title, _) in _languageOptions) {
    if (v == value) return title;
  }
  return value;
}

class SettingsSheet extends StatefulWidget {
  final AsrService asr;
  const SettingsSheet({super.key, required this.asr});

  @override
  State<SettingsSheet> createState() => _SettingsSheetState();
}

class _SettingsSheetState extends State<SettingsSheet> {
  final Map<String, DownloadProgress> _progress = {};
  String? _error;

  AsrService get _asr => widget.asr;

  @override
  void initState() {
    super.initState();
    _asr.addListener(_onAsrChanged);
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

  String _sizeLabel(int bytes) {
    final gb = bytes / (1024 * 1024 * 1024);
    if (gb >= 1) return '${gb.toStringAsFixed(1)} GB';
    return '${(bytes / (1024 * 1024)).round()} MB';
  }

  Future<void> _download(DedicatedModel m) async {
    setState(() {
      _error = null;
      _progress[m.id] = DownloadProgress(
        modelId: m.id,
        fraction: 0,
        downloadedBytes: 0,
        totalBytes: m.totalBytes,
        currentFile: '',
      );
    });
    try {
      await downloadModel(m, _asr.modelsDir!, onProgress: (p) {
        if (mounted) setState(() => _progress[m.id] = p);
      });
      _asr.refreshFinal(); // newly downloaded model/punct takes effect at once
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _progress.remove(m.id));
    }
  }

  Future<void> _confirmDelete(DedicatedModel m) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('刪除${m.label}？'),
        content: Text('將釋放 ${_sizeLabel(m.totalBytes)} 儲存空間，之後會自動改用內建模型。'),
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
      await deleteModel(m, _asr.modelsDir!);
      _asr.refreshFinal(); // stop applying punctuation / the deleted model
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
      return;
    }
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final asr = _asr;

    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.85,
        ),
        child: SingleChildScrollView(
          padding: const EdgeInsets.only(bottom: 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                  child: Text(
                    _error!,
                    style:
                        TextStyle(color: Theme.of(context).colorScheme.error),
                  ),
                ),
              const Padding(
                padding: EdgeInsets.fromLTRB(16, 16, 16, 4),
                child: Text('預設轉錄語言',
                    style:
                        TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
              ),
              RadioGroup<String>(
                groupValue: asr.defaultLanguage,
                onChanged: (v) => asr.setDefaultLanguage(v!),
                child: Column(
                  children: [
                    for (final (value, title, helper) in _languageOptions)
                      RadioListTile<String>(
                        value: value,
                        title: Text(title),
                        subtitle: helper.isEmpty ? null : Text(helper),
                      ),
                  ],
                ),
              ),
              const Padding(
                padding: EdgeInsets.fromLTRB(16, 8, 16, 4),
                child: Text('裝置等級',
                    style:
                        TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
              ),
              RadioGroup<String>(
                groupValue: asr.tier,
                onChanged: (v) => asr.setTier(v!),
                child: const Column(
                  children: [
                    RadioListTile<String>(
                      value: 'high',
                      title: Text('高準確（預設）'),
                      subtitle: Text('自動選用最準的模型'),
                    ),
                    RadioListTile<String>(
                      value: 'low',
                      title: Text('低階裝置'),
                      subtitle: Text('只下載小模型，降低記憶體需求'),
                    ),
                  ],
                ),
              ),
              ..._modelSection(asr),
              const Padding(
                padding: EdgeInsets.fromLTRB(16, 8, 16, 4),
                child: Text('標點',
                    style:
                        TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
              ),
              ListTile(
                title:
                    Text('${punctModel.label}（${_sizeLabel(punctModel.totalBytes)}）'),
                subtitle: Text(
                  _progress[punctModel.id] != null
                      ? '下載中 ${_sizeLabel(_progress[punctModel.id]!.downloadedBytes)} / ${_sizeLabel(_progress[punctModel.id]!.totalBytes)}'
                      : _downloaded(punctModel)
                          ? '已下載・所有模式自動加標點'
                          : '${punctModel.note}・未下載',
                ),
                trailing: _trailingWidget(punctModel, _progress[punctModel.id]),
              ),
              const Padding(
                padding: EdgeInsets.fromLTRB(16, 8, 16, 4),
                child: Text('預設輸出文字',
                    style:
                        TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
              ),
              RadioGroup<String>(
                groupValue: asr.defaultScript,
                onChanged: (v) => asr.setDefaultScript(v!),
                child: const Column(
                  children: [
                    RadioListTile<String>(
                      value: 'simplified',
                      title: Text('簡體（模型原文）'),
                    ),
                    RadioListTile<String>(
                      value: 'traditional',
                      title: Text('繁體（OpenCC 轉換）'),
                      subtitle: Text('只換字形，不改講者的用詞'),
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

  /// The single model recommended for the current language + tier, with its
  /// download state. Hidden when the recommendation is the bundled model.
  List<Widget> _modelSection(AsrService asr) {
    final m = modelFor(asr.defaultLanguage, asr.tier);
    if (m == null) return const [];
    final prog = _progress[m.id];
    return [
      const Padding(
        padding: EdgeInsets.fromLTRB(16, 8, 16, 4),
        child: Text('語言模型',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
      ),
      ListTile(
        title: Text('${m.label}（${_sizeLabel(m.totalBytes)}）'),
        subtitle: Text(prog != null
            ? '下載中 ${_sizeLabel(prog.downloadedBytes)} / ${_sizeLabel(prog.totalBytes)}'
            : _downloaded(m)
                ? '已下載・生效中'
                : '未下載・目前使用內建模型'),
        trailing: _trailingWidget(m, prog),
      ),
    ];
  }

  Widget _trailingWidget(DedicatedModel m, DownloadProgress? prog) {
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
}

/// Per-conversation quick picker: writes the session-effective settings
/// (defaults live in SettingsSheet).
class _QuickPickerSheet extends StatefulWidget {
  final AsrService asr;
  const _QuickPickerSheet({required this.asr});

  @override
  State<_QuickPickerSheet> createState() => _QuickPickerSheetState();
}

class _QuickPickerSheetState extends State<_QuickPickerSheet> {
  AsrService get _asr => widget.asr;

  @override
  void initState() {
    super.initState();
    _asr.addListener(_onAsrChanged);
  }

  @override
  void dispose() {
    _asr.removeListener(_onAsrChanged);
    super.dispose();
  }

  void _onAsrChanged() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 16, 16, 4),
            child: Text('轉錄語言（本次對話）',
                style:
                    TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
          ),
          RadioGroup<String>(
            groupValue: _asr.language,
            onChanged: (v) => _asr.setSessionLanguage(v!),
            child: Column(
              children: [
                for (final (value, title, helper) in _languageOptions)
                  RadioListTile<String>(
                    value: value,
                    title: Text(title),
                    subtitle: helper.isEmpty ? null : Text(helper),
                  ),
              ],
            ),
          ),
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 8, 16, 4),
            child: Text('輸出文字（本次對話）',
                style:
                    TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
          ),
          RadioGroup<String>(
            groupValue: _asr.script,
            onChanged: (v) => _asr.setSessionScript(v!),
            child: const Column(
              children: [
                RadioListTile<String>(
                  value: 'simplified',
                  title: Text('簡體（模型原文）'),
                ),
                RadioListTile<String>(
                  value: 'traditional',
                  title: Text('繁體（OpenCC 轉換）'),
                  subtitle: Text('只換字形，不改講者的用詞'),
                ),
              ],
            ),
          ),
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 4, 16, 16),
            child: Text('僅套用於本次對話；長期預設值請到設定頁修改。',
                style: TextStyle(color: Colors.grey, fontSize: 13)),
          ),
        ],
      ),
    );
  }
}

class _MicButton extends StatelessWidget {
  final bool recording;
  final bool busy;
  final VoidCallback onTap;

  const _MicButton(
      {required this.recording, required this.busy, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return GestureDetector(
      onTap: busy ? null : onTap,
      child: Container(
        width: 64,
        height: 64,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: recording ? scheme.errorContainer : scheme.primaryContainer,
        ),
        child: busy
            ? const Padding(
                padding: EdgeInsets.all(18),
                child: CircularProgressIndicator(strokeWidth: 3),
              )
            : Icon(
                recording ? Icons.stop_rounded : Icons.mic_rounded,
                size: 32,
                color: recording
                    ? scheme.onErrorContainer
                    : scheme.onPrimaryContainer,
              ),
      ),
    );
  }
}
