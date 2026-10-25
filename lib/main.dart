import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:record/record.dart';

import 'asr_service.dart';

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
    setState(() {});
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
              padding: const EdgeInsets.only(right: 16),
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
