import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollDirection;
import 'package:flutter/services.dart';
import 'package:record/record.dart';

import 'asr_service.dart';
import 'conversation_setup.dart'
    show languageValues, transcriptLanguageLabel;
import 'l10n/app_localizations.dart';
import 'settings_page.dart';
import 'transcript_store.dart';
import 'ui_common.dart';

/// Live recording page for one conversation. While recording, the transcript
/// renders as a live list; otherwise the whole transcript is one editable
/// document — one line = one segment = one file line. Edits commit on blur;
/// the document is read-only while the engine is still processing.

/// Android foreground service that keeps the mic alive while recording runs
/// in the background; a no-op stub elsewhere.
const MethodChannel _recordingService =
    MethodChannel('voloc/recording_service');

/// Native AAC-ADTS encoder: the mic PCM stream is batched to it so every
/// conversation keeps a playable, byte-appendable audio file.
const MethodChannel _audioEncoder = MethodChannel('voloc/audio_encoder');

class TranscriptScreen extends StatefulWidget {
  final AsrService asr;
  // Open an existing conversation: resume editing and recording into the
  // same file.
  final String? initialPath;
  final String? initialTitle;
  const TranscriptScreen({
    super.key,
    required this.asr,
    this.initialPath,
    this.initialTitle,
  });

  @override
  State<TranscriptScreen> createState() => _TranscriptScreenState();
}

class _TranscriptScreenState extends State<TranscriptScreen> {
  final AudioRecorder _recorder = AudioRecorder();
  final TranscriptStore _store = TranscriptStore();
  final ScrollController _scroll = ScrollController();
  final Stopwatch _watch = Stopwatch();
  Timer? _ticker;

  bool _recording = false;
  bool _wasAtBottom = true;
  // History file for this conversation (null until the first save) plus the
  // segment indices already written — stop → edit → record keeps appending
  // to one file: one conversation, one file.
  String? _savePath;
  final Set<int> _saved = {};
  int _pendingSaves = 0;
  // Document editor (idle mode): the whole transcript is one field.
  final TextEditingController _docCtrl = TextEditingController();
  final FocusNode _docFocus = FocusNode();
  bool _docDirty = false;
  // True while a document commit is rebuilding the engine + file.
  bool _committing = false;
  // VAD wants exact 512-sample windows (silero window size).
  final List<double> _sampleBuffer = [];
  static const int _vadWindow = 512;
  StreamSubscription<Uint8List>? _micSub;

  // Audio saving: PCM16 bytes batched to the native AAC-ADTS encoder.
  // [_audioFailed] drops audio for the session (transcription unaffected).
  // [_audioBase] is the conversation's saved audio seconds before this page
  // opened — the resume base for both segment tags and the encoder clock.
  final BytesBuilder _audioBuf = BytesBuilder(copy: false);
  bool _audioFailed = false;
  double _audioBase = 0;

  String? get _aacPath =>
      _savePath == null ? null : TranscriptStore.audioPath(_savePath!);

  AsrService get _asr => widget.asr;

  @override
  void initState() {
    super.initState();
    _asr.addListener(_onEngineUpdate);
    _docFocus.addListener(_onDocFocus);
    if (widget.initialPath != null) {
      // Defer: replaceTranscript notifies listeners — must not happen mid-build.
      WidgetsBinding.instance.addPostFrameCallback((_) => _loadExisting());
    } else {
      // Fresh conversation: drop any transcript left over in the shared engine.
      _asr.reset();
    }
  }

  /// Resume an existing conversation: load its lines as the document and
  /// mark every loaded segment as already saved, so new recordings append
  /// to the same file without duplicating old lines.
  Future<void> _loadExisting() async {
    final path = widget.initialPath!;
    List<String> lines;
    try {
      lines = _store
          .readSync(path)
          .split('\n')
          .map((l) => l.trim())
          .where((l) => l.isNotEmpty)
          .toList();
    } catch (_) {
      return; // unreadable — fall back to an empty conversation
    }
    if (!mounted) return;
    _audioBase = _store.readMeta(path).audioSeconds;
    // Guard _saveFinalized: the loaded segments are already on disk and
    // must not be appended again (possibly into a fresh file).
    _committing = true;
    _asr.replaceTranscript(lines);
    _savePath = path;
    _saved
      ..clear()
      ..addAll(_asr.finals.map((s) => s.index));
    _committing = false;
    setState(() {});
  }

  /// Nothing decoding, nothing unsaved — safe to write the whole document.
  bool get _transcriptQuiet =>
      !_recording &&
      _asr.draft.isEmpty &&
      _pendingSaves == 0 &&
      !_asr.finals.any((s) => !s.converted || s.text.isEmpty);

  void _onEngineUpdate() {
    if (_wasAtBottom) _scrollToEnd();
    _saveFinalized();
    if (!_recording && !_docDirty) _mirrorDoc();
    setState(() {});
  }

  // Append each finalized segment to this conversation's history file once
  // its display text is final (waits for OpenCC in traditional mode); the
  // sidecar start time keeps the same line order.
  void _saveFinalized() {
    if (_committing) return;
    for (final seg in _asr.finals) {
      if (seg.text.isEmpty || !seg.converted || !_saved.add(seg.index)) {
        continue;
      }
      _pendingSaves++;
      _store.append(_savePath, seg.text).then((path) {
        _savePath = path;
        _store.appendStart(path, seg.start);
      }).whenComplete(() {
        _pendingSaves--;
        if (mounted) setState(() {});
      });
    }
  }

  // The idle document mirrors the engine text until the user edits it —
  // then their version wins and mirroring stops until the next commit.
  void _mirrorDoc() {
    final text =
        _asr.finals.map((s) => s.text.isEmpty ? '…' : s.text).join('\n');
    if (text != _docCtrl.text) _docCtrl.text = text;
  }

  void _onDocFocus() {
    if (!_docFocus.hasFocus) _commitDoc();
  }

  /// Whole-document commit: lines become segments, the file is rewritten.
  Future<void> _commitDoc() async {
    _docFocus.unfocus();
    if (_committing || !_docDirty) return;
    // Only reachable when quiet — the field is read-only otherwise, so the
    // document always matches what gets written.
    if (!_transcriptQuiet) return;
    _committing = true;
    _docDirty = false;
    final lines = _docCtrl.text
        .split('\n')
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .toList();
    // Keep sidecar times for unchanged lines (positional match); edited,
    // added or shifted lines lose their tag.
    final oldLines = _savePath == null
        ? const <String>[]
        : _store.readSync(_savePath!).split('\n').map((l) => l.trim()).toList();
    final oldStarts = _savePath == null
        ? const <double?>[]
        : _store.readMeta(_savePath!).starts;
    _asr.replaceTranscript(lines); // notifies → mirror writes the same text
    final path = await _store.saveLines(_savePath, lines);
    _savePath = path;
    _store.writeMeta(path,
        audioSeconds: _audioBase,
        starts: [
          for (var i = 0; i < lines.length; i++)
            i < oldLines.length &&
                    i < oldStarts.length &&
                    lines[i] == oldLines[i]
                ? oldStarts[i]
                : null,
        ]);
    _saved
      ..clear()
      ..addAll(_asr.finals.map((s) => s.index));
    _committing = false;
    if (mounted) setState(() {});
  }

  // Auto-follow is gesture-driven only: any user scroll toward earlier
  // content (ScrollDirection.forward — the "swipe up to read" direction)
  // stops it at once — engine updates arrive many times per second and
  // would otherwise jump back to the bottom mid-drag. Scrolling back near
  // the bottom re-arms it.
  void _onUserScroll(UserScrollNotification n) {
    if (n.direction == ScrollDirection.forward) {
      _wasAtBottom = false;
    } else {
      final pos = _scroll.position;
      _wasAtBottom = pos.maxScrollExtent - pos.pixels < 60;
    }
  }

  void _scrollToEnd() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      // Re-check at execution time: a jump scheduled before the user grabbed
      // the list must not run — jumpTo kills an active drag and its idle
      // notification re-arms follow, which would pin the view forever.
      if (!_wasAtBottom || !_scroll.hasClients) return;
      // Never stomp an active scroll (user drag, ballistic, button animation).
      if (_scroll.position.isScrollingNotifier.value) return;
      final pos = _scroll.position;
      if (pos.maxScrollExtent - pos.pixels < 1) return;
      _scroll.jumpTo(pos.maxScrollExtent);
    });
  }

  /// One-shot animated return to the live tail (jump-to-latest button).
  /// Engine follow keeps using jumpTo — it fires many times per second and
  /// would restart the animation on every update.
  void _animateToEnd() {
    if (!_scroll.hasClients) return;
    _scroll.animateTo(
      _scroll.position.maxScrollExtent,
      duration: const Duration(milliseconds: 250),
      curve: Curves.easeOutCubic,
    );
  }

  Future<void> _toggle() async {
    if (_recording) {
      await _stop();
    } else {
      await _start();
    }
  }

  Future<void> _start() async {
    await _commitDoc(); // apply pending document edits first
    if (!await _recorder.hasPermission()) return;
    if (_asr.state == EngineState.uninitialized) {
      await _asr.init();
      if (_asr.state == EngineState.error) return;
    }
    // No reset here: resuming within the same conversation must keep the
    // transcript and continue the same history file.

    // The audio file hangs off the transcript path — create it up front so
    // recording sessions always write audio, even before the first segment.
    _savePath ??= await _store.append(null, '');
    _asr.setAudioBase(_audioBase);
    if (!_audioFailed) {
      try {
        await _audioEncoder.invokeMethod<void>(
            'begin', {'path': _aacPath});
      } catch (_) {
        _audioFailed = true;
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text(AppLocalizations.of(context)!
                  .audioSaveFailed)));
        }
      }
    }

    _micSub = (await _recorder.startStream(const RecordConfig(
      encoder: AudioEncoder.pcm16bits,
      sampleRate: 16000,
      numChannels: 1,
    )))
        .listen((data) {
      if (!_audioFailed) {
        _audioBuf.add(data);
        if (_audioBuf.length >= 65536) _flushAudio();
      }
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
    _recordingService.invokeMethod<void>('start').catchError((_) {});
  }

  /// Hand the batched PCM to the native encoder; a channel failure drops
  /// audio for the rest of the session.
  void _flushAudio() {
    if (_audioFailed || _audioBuf.isEmpty) return;
    final bytes = _audioBuf.takeBytes();
    _audioEncoder.invokeMethod<void>('encode', bytes).catchError((_) {
      _audioFailed = true;
    });
  }

  Future<void> _stop() async {
    _recordingService.invokeMethod<void>('stop').catchError((_) {});
    await _micSub?.cancel();
    _micSub = null;
    await _recorder.stop();
    _flushAudio();
    try {
      await _audioEncoder.invokeMethod<void>('finish')
          .timeout(const Duration(seconds: 5));
    } catch (_) {}
    _sampleBuffer.clear();
    _asr.flush(); // emit any trailing open segment
    _watch.stop();
    _ticker?.cancel();
    // Persist the audio duration — the resume base for segment tags.
    _audioBase = _asr.samplesFed / 16000;
    if (_savePath != null) _store.setAudioSeconds(_savePath!, _audioBase);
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

  String get _title =>
      widget.initialTitle ?? AppLocalizations.of(context)!.newConversationTitle;

  String get _elapsed {
    final s = _watch.elapsedMilliseconds ~/ 1000;
    return '${(s ~/ 60).toString().padLeft(2, '0')}:${(s % 60).toString().padLeft(2, '0')}';
  }

  String _quickPickerLabel(AppLocalizations l10n) {
    if (_asr.language == 'en') return 'EN';
    const short = {'zh': '中', 'yue': '粵'};
    return '${short[_asr.language] ?? _asr.language}'
        '・${_asr.script == 'traditional' ? l10n.scriptShortTraditional : l10n.scriptShortSimplified}';
  }

  Future<void> _showQuickPicker() async {
    await _commitDoc(); // the sheet may switch script — start from the doc
    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      builder: (_) => _QuickPickerSheet(asr: _asr),
    );
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _ticker?.cancel();
    _micSub?.cancel();
    _docCtrl.dispose();
    _docFocus.dispose();
    _recorder.dispose();
    _scroll.dispose();
    _asr.removeListener(_onEngineUpdate);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) async {
        if (didPop) return;
        if (_recording) {
          await _confirmExit();
          return;
        }
        await _commitDoc();
        if (mounted) Navigator.of(this.context).pop();
      },
      child: _scaffold(),
    );
  }

  /// Recording in progress: confirm, then run the full stop flow and wait
  /// for the trailing segment to decode + save before leaving — otherwise
  /// the last open segment would be lost.
  Future<void> _confirmExit() async {
    final l10n = AppLocalizations.of(context)!;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.exitAndSaveTitle),
        content: Text(l10n.exitAndSaveBody),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(l10n.keepRecording)),
          FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(l10n.exitAndSave)),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await _stop();
    // Bounded wait: trailing decode + save usually takes a few seconds.
    final deadline = DateTime.now().add(const Duration(seconds: 15));
    while (mounted && !_transcriptQuiet && DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    if (mounted) Navigator.pop(context);
  }

  Widget _scaffold() {
    final l10n = AppLocalizations.of(context)!;
    return Scaffold(
      appBar: AppBar(
        title: Text(_title),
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
                      color: _asr.isSpeech
                          ? Colors.redAccent
                          : Theme.of(context).colorScheme.outline,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(_elapsed),
                ]),
              ),
            ),
          ActionChip(
            label: Text(_quickPickerLabel(l10n)),
            tooltip: l10n.sessionLanguageTooltip,
            onPressed: _showQuickPicker,
          ),
          IconButton(
            icon: const Icon(Icons.settings_outlined),
            tooltip: l10n.settings,
            onPressed: () {
              Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => SettingsPage(asr: _asr)),
              );
            },
          ),
          if (_savePath != null)
            IconButton(
              icon: const Icon(Icons.share_outlined),
              tooltip: l10n.export,
              onPressed: () => showExportSheet(context,
                  title: _title, txtPath: _savePath!, recording: _recording),
            ),
          const SizedBox(width: 8),
        ],
      ),
      body: _asr.state == EngineState.error
          ? Center(child: Text(l10n.initFailed('${_asr.error}')))
          : Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 600),
                child: Column(
                  children: [
                    Expanded(
                      child: _recording
                          ? _liveTranscript()
                          : TextField(
                              controller: _docCtrl,
                              focusNode: _docFocus,
                              readOnly: !_transcriptQuiet,
                              maxLines: null,
                              expands: true,
                              keyboardType: TextInputType.multiline,
                              textAlignVertical: TextAlignVertical.top,
                              style: const TextStyle(fontSize: 17, height: 1.5),
                              onChanged: (_) => _docDirty = true,
                              decoration: InputDecoration(
                                hintText: l10n.docHint,
                                border: InputBorder.none,
                                contentPadding: const EdgeInsets.all(16),
                              ),
                            ),
                    ),
                    SafeArea(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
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

  /// Live view while recording: finalized segments plus the draft line.
  /// A jump-to-latest button appears when the user has scrolled away from
  /// the bottom; tapping it resumes auto-follow.
  Widget _liveTranscript() {
    final scheme = Theme.of(context).colorScheme;
    return NotificationListener<UserScrollNotification>(
      onNotification: (n) {
        _onUserScroll(n);
        return false;
      },
      child: Stack(
        children: [
          ListView.builder(
            controller: _scroll,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            itemCount: _asr.finals.length + (_asr.draft.isEmpty ? 0 : 1),
            itemBuilder: (context, i) {
              if (i < _asr.finals.length) {
                final seg = _asr.finals[i];
                // Pass 2 still decoding: show the draft preview in place — the
                // text never vanishes at a cut, it upgrades to the final result.
                if (seg.decoding) {
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Text(
                      seg.text,
                      style: TextStyle(
                        fontSize: 17,
                        height: 1.5,
                        fontStyle: FontStyle.italic,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  );
                }
                final pending = seg.text.isEmpty;
                return Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Text(
                    pending ? '…' : seg.text,
                    style: TextStyle(
                      fontSize: 17,
                      height: 1.5,
                      color: pending ? scheme.onSurfaceVariant : scheme.onSurface,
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
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              );
            },
          ),
          if (!_wasAtBottom)
            Positioned(
              right: 16,
              bottom: 16,
              child: FloatingActionButton.small(
                heroTag: null,
                tooltip: AppLocalizations.of(context)!.jumpToLatest,
                onPressed: () {
                  setState(() => _wasAtBottom = true);
                  _animateToEnd();
                },
                child: const Icon(Icons.arrow_downward_rounded),
              ),
            ),
        ],
      ),
    );
  }
}

/// Per-conversation quick picker: writes the session-effective settings
/// (defaults live in the setup page / settings page). Scrolls on small
/// screens; no helper copy; output script locked to English for en.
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
    final l10n = AppLocalizations.of(context)!;
    final en = _asr.language == 'en';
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
                child: Text(l10n.sessionLanguage,
                    style: const TextStyle(
                        fontSize: 16, fontWeight: FontWeight.w600)),
              ),
              RadioGroup<String>(
                groupValue: _asr.language,
                onChanged: (v) => _asr.setSessionLanguage(v!),
                child: Column(
                  children: [
                    for (final value in languageValues)
                      RadioListTile<String>(
                          value: value,
                          title: Text(transcriptLanguageLabel(l10n, value))),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                child: Text(l10n.sessionScript,
                    style: const TextStyle(
                        fontSize: 16, fontWeight: FontWeight.w600)),
              ),
              if (en)
                ListTile(
                  leading: const Icon(Icons.lock_outline),
                  title: Text(l10n.scriptEnglishTitle),
                  subtitle: Text(l10n.scriptEnglishSubtitle),
                  enabled: false,
                )
              else
                RadioGroup<String>(
                  groupValue: _asr.script,
                  onChanged: (v) => _asr.setSessionScript(v!),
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
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                child: Text(l10n.sessionOnlyHint,
                    style: TextStyle(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                        fontSize: 13)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MicButton extends StatefulWidget {
  final bool recording;
  final bool busy;
  final VoidCallback onTap;

  const _MicButton(
      {required this.recording, required this.busy, required this.onTap});

  @override
  State<_MicButton> createState() => _MicButtonState();
}

class _MicButtonState extends State<_MicButton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulse = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 1600));

  @override
  void initState() {
    super.initState();
    if (widget.recording) _pulse.repeat();
  }

  @override
  void didUpdateWidget(_MicButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.recording && !_pulse.isAnimating) {
      _pulse.repeat();
    } else if (!widget.recording && _pulse.isAnimating) {
      _pulse.stop();
      _pulse.value = 0;
    }
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final recording = widget.recording;
    return GestureDetector(
      onTap: widget.busy ? null : widget.onTap,
      // The pulse ring draws outside the 64px circle — Clip.none keeps the
      // layout size constant between idle and recording.
      child: Stack(
        clipBehavior: Clip.none,
        alignment: Alignment.center,
        children: [
          if (recording)
            SizedBox(
              width: 64,
              height: 64,
              child: OverflowBox(
                maxWidth: 96,
                maxHeight: 96,
                child: AnimatedBuilder(
                  animation: _pulse,
                  builder: (context, _) {
                    final t = _pulse.value;
                    return Container(
                      // Expands from the button edge and fades out per cycle.
                      width: 64 + 28 * t,
                      height: 64 + 28 * t,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: scheme.error
                              .withValues(alpha: (1 - t) * 0.6),
                          width: 2,
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
          Container(
            width: 64,
            height: 64,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color:
                  recording ? scheme.errorContainer : scheme.primaryContainer,
            ),
            child: widget.busy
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
        ],
      ),
    );
  }
}
