import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollDirection;
import 'package:flutter/services.dart';
import 'package:record/record.dart';

import 'asr_service.dart';
import 'asr_models.dart' show kDenoiseMode;
import 'conversation_tasks.dart';
import 'ios_pcm_recorder.dart';
import 'conversation_setup.dart' show languageValues, transcriptLanguageLabel;
import 'l10n/app_localizations.dart';
import 'settings_page.dart';
import 'speech_dot_vad.dart';
import 'ui_common.dart';

/// Live recording page for one conversation. While recording, the transcript
/// renders as a live list; otherwise the whole transcript is one editable
/// document — one line = one segment = one file line. Edits commit on blur;
/// the document is read-only while the engine is still processing.

/// Android foreground service that keeps the mic alive while recording runs
/// in the background; a no-op stub elsewhere.
const MethodChannel _recordingService = MethodChannel(
  'voloc/recording_service',
);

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
  final IosPcmRecorder _iosRecorder = IosPcmRecorder();
  late final ConversationTask _task;
  final ScrollController _scroll = ScrollController();
  final Stopwatch _watch = Stopwatch();
  Timer? _ticker;

  bool _recording = false;
  bool _wasAtBottom = true;
  String? get _savePath => _task.path;
  bool _toggling = false;
  Future<void>? _stopping;
  // Document editor (idle mode): the whole transcript is one field.
  final TextEditingController _docCtrl = TextEditingController();
  final FocusNode _docFocus = FocusNode();
  bool _docDirty = false;
  // True while a document commit is rebuilding the engine + file.
  bool _committing = false;
  Future<bool>? _documentCommit;
  StreamSubscription<Uint8List>? _micSub;
  // Instant speech dot: its own VAD isolate fed straight from the mic,
  // independent of the recognition pipeline's backlog.
  SpeechDotVad? _dotVad;
  StreamSubscription<bool>? _dotSub;
  bool _speech = false;
  AsrService get _asr => _task.engine;

  @override
  void initState() {
    super.initState();
    _task =
        ConversationTasks.forService(widget.asr).open(path: widget.initialPath);
    _task.addListener(_onEngineUpdate);
    _docFocus.addListener(_onDocFocus);
    _mirrorDoc();
  }

  /// Nothing decoding, nothing unsaved — safe to write the whole document.
  bool get _transcriptQuiet => !_recording && !_task.busy && !_committing;

  void _onEngineUpdate() {
    if (_wasAtBottom) _scrollToEnd();
    if (!_recording && !_docDirty) _mirrorDoc();
    setState(() {});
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
  Future<bool> _commitDoc() {
    if (_documentCommit != null) return _documentCommit!;
    if (!_docDirty) return Future.value(true);
    // Only reachable when quiet — the field is read-only otherwise, so the
    // document always matches what gets written.
    if (!_transcriptQuiet) return Future.value(false);
    _committing = true;
    _documentCommit = Future<bool>.microtask(() async {
      _docFocus.unfocus();
      final lines = _docCtrl.text
          .split('\n')
          .map((l) => l.trim())
          .where((l) => l.isNotEmpty)
          .toList();
      try {
        await _task.commitDocument(lines);
        _docDirty = false;
        return true;
      } catch (_) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                AppLocalizations.of(context)!.conversationSaveFailed,
              ),
            ),
          );
        }
        return false;
      }
    }).whenComplete(() {
      _committing = false;
      _documentCommit = null;
      if (mounted) setState(() {});
    });
    return _documentCommit!;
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
    if (_toggling) return;
    setState(() => _toggling = true);
    try {
      if (_recording) {
        await _stop();
      } else {
        await _start();
      }
    } catch (_) {
      if (_recording) await _stop();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(AppLocalizations.of(context)!.audioSaveFailed),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _toggling = false);
    }
  }

  Future<void> _start() async {
    if (!await _commitDoc()) return; // apply pending document edits first
    if (!await _recorder.hasPermission()) return;
    if (!mounted || _task.busy) return;
    await _task.start();
    if (!mounted) {
      _task.stop();
      return;
    }
    try {
      final input = Platform.isIOS
          ? await _iosRecorder.start(voiceProcessing: kDenoiseMode == 'system')
          : await _recorder.startStream(
        const RecordConfig(
          encoder: AudioEncoder.pcm16bits,
          sampleRate: 16000,
          numChannels: 1,
          noiseSuppress: kDenoiseMode == 'system',
        ),
      );
      _micSub = input.listen((data) {
        _dotVad?.acceptPcm(data);
        try {
          _task.acceptPcm(data);
        } catch (error) {
          unawaited(_captureFailed(error));
        }
      }, onError: (Object error) {
        unawaited(_captureFailed(error));
      }, onDone: () {
        if (_recording) unawaited(_stop().catchError(_captureFailed));
      });
      // Start the red-dot VAD after capture is live — on failure the dot
      // falls back to the pipeline's (laggy) isSpeech below.
      _speech = false; // a fresh isolate starts undetected — don't keep red
      final dot = SpeechDotVad();
      if (await dot.start(modelsDir: widget.asr.modelsDir)) {
        _dotVad = dot;
        _dotSub = dot.speech.listen((s) {
          if (mounted) setState(() => _speech = s);
        });
      }
    } catch (_) {
      _task.stop();
      rethrow;
    }

    if (!mounted) {
      await _stop();
      return;
    }
    _watch.reset();
    _watch.start();
    _ticker = Timer.periodic(
      const Duration(seconds: 1),
      (_) => setState(() {}),
    );
    _wasAtBottom = true;
    setState(() => _recording = true);
    _recordingService.invokeMethod<void>('start').catchError((_) {});
  }

  Future<void> _captureFailed(Object error) async {
    debugPrint('Microphone stream failed: $error');
    try {
      await _stop();
    } catch (stopError) {
      debugPrint('Microphone stop failed: $stopError');
    }
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(AppLocalizations.of(context)!.audioSaveFailed),
      ));
    }
  }

  Future<void> _stop() => _stopping ??= _finishRecording().whenComplete(() {
    _stopping = null;
  });

  Future<void> _finishRecording() async {
    _recording = false;
    _recordingService.invokeMethod<void>('stop').catchError((_) {});
    try {
      if (Platform.isIOS) await _iosRecorder.stop();
      await _micSub?.cancel();
      _micSub = null;
      await _dotSub?.cancel();
      _dotSub = null;
      _dotVad?.stop();
      _dotVad = null;
      if (!Platform.isIOS) await _recorder.stop();
    } finally {
      _watch.stop();
      _ticker?.cancel();
      try {
        _task.stop();
      } finally {
        if (mounted) setState(() => _recording = false);
      }
    }
  }

  String get _title =>
      widget.initialTitle ?? AppLocalizations.of(context)!.newConversationTitle;

  String get _elapsed {
    final s = _watch.elapsedMilliseconds ~/ 1000;
    return '${(s ~/ 60).toString().padLeft(2, '0')}:${(s % 60).toString().padLeft(2, '0')}';
  }

  String _quickPickerLabel(AppLocalizations l10n) {
    if (_asr.language == 'en') return 'EN';
    final short = _asr.language == 'zh' ? l10n.langZhShort : l10n.langYueShort;
    return '$short'
        '・${_asr.script == 'traditional' ? l10n.scriptShortTraditional : l10n.scriptShortSimplified}';
  }

  Future<void> _showQuickPicker() async {
    // The sheet may switch script — start from the document.
    if (!await _commitDoc()) return;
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
    _dotSub?.cancel();
    _dotVad?.stop();
    _dotVad = null;
    if (Platform.isIOS) {
      unawaited(_iosRecorder.stop().catchError((Object error) {
        debugPrint('Microphone dispose failed: $error');
      }));
    }
    _docCtrl.dispose();
    _docFocus.dispose();
    _recorder.dispose();
    _scroll.dispose();
    _task.removeListener(_onEngineUpdate);
    _task.detach();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) async {
        if (didPop) return;
        if (_toggling) return;
        if (_recording) {
          await _confirmExit();
          return;
        }
        if (!await _commitDoc()) return;
        if (mounted) Navigator.of(this.context).pop();
      },
      child: _scaffold(),
    );
  }

  /// Stop capture before leaving; the app-owned task keeps decoding and saving.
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
            child: Text(l10n.keepRecording),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(l10n.exitAndSave),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _toggling = true);
    try {
      await _stop();
      if (mounted) Navigator.pop(context);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(AppLocalizations.of(context)!.audioSaveFailed),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _toggling = false);
    }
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
                child: Row(
                  children: [
                    Container(
                      width: 10,
                      height: 10,
                      decoration: BoxDecoration(
                        // Instant dot VAD when running; pipeline state as
                        // fallback (its speech updates lag behind decodes).
                        color: (_dotVad != null ? _speech : _asr.isSpeech)
                            ? Colors.redAccent
                            : Theme.of(context).colorScheme.outline,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(_elapsed),
                  ],
                ),
              ),
            ),
          ActionChip(
            label: Text(_quickPickerLabel(l10n)),
            tooltip: l10n.sessionLanguageTooltip,
            onPressed: _task.busy ? null : _showQuickPicker,
          ),
          IconButton(
            icon: const Icon(Icons.settings_outlined),
            tooltip: l10n.settings,
            onPressed: () {
              Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => SettingsPage(asr: widget.asr),
                ),
              );
            },
          ),
          if (_savePath != null)
            IconButton(
              icon: const Icon(Icons.share_outlined),
              tooltip: l10n.export,
              onPressed: _task.busy
                  ? null
                  : () => showExportSheet(
                        context,
                        items: [(
                          title: _title,
                          txtPath: _savePath!,
                          modified: DateTime.now(),
                        )],
                        recording: _recording,
                      ),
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
                    if (_task.busy || _task.status == ConversationStatus.failed)
                      Padding(
                        padding: const EdgeInsets.all(12),
                        child: Text(
                          conversationStatusLabel(_task.status, l10n),
                        ),
                      ),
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
                            busy: _toggling || (!_recording && _task.busy),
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
                      color:
                          pending ? scheme.onSurfaceVariant : scheme.onSurface,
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
          maxHeight: MediaQuery.of(context).size.height * 0.75,
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
                child: Text(
                  l10n.sessionLanguage,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              RadioGroup<String>(
                groupValue: _asr.language,
                onChanged: (v) => _asr.setSessionLanguage(v!),
                child: Column(
                  children: [
                    for (final value in languageValues)
                      RadioListTile<String>(
                        value: value,
                        title: Text(transcriptLanguageLabel(l10n, value)),
                      ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                child: Text(
                  l10n.sessionScript,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (en)
                ScriptPicker(value: null)
              else
                ScriptPicker(
                  value: _asr.script,
                  onChanged: (v) => _asr.setSessionScript(v!),
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                child: Text(
                  l10n.sessionOnlyHint,
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                    fontSize: 13,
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

class _MicButton extends StatefulWidget {
  final bool recording;
  final bool busy;
  final VoidCallback onTap;

  const _MicButton({
    required this.recording,
    required this.busy,
    required this.onTap,
  });

  @override
  State<_MicButton> createState() => _MicButtonState();
}

class _MicButtonState extends State<_MicButton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1600),
  );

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
                          color: scheme.error.withValues(alpha: (1 - t) * 0.6),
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
