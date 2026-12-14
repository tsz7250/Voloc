import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollDirection;
import 'package:flutter/services.dart';
import 'package:record/record.dart';

import 'app_settings.dart';
import 'asr_service.dart';
import 'remote_asr.dart' show RemoteConfig, RemoteFallbackKind;
import 'asr_models.dart' show kDenoiseMode;
import 'conversation_tasks.dart';
import 'ios_pcm_recorder.dart';
import 'conversation_setup.dart' show languageValues, transcriptLanguageLabel;
import 'l10n/app_localizations.dart';
import 'speech_dot_vad.dart';
import 'translation_service.dart' show SubtitleMode;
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
  // Idle view: the segmented reading view is the default; the document
  // editor is one edit-button press away.
  bool _editing = false;
  // Reading-view backfill progress: null while idle, else 0..1 — drives
  // the thin progress bar and the '…' placeholders on untranslated lines.
  bool _backfilling = false;
  double? _backfillProgress;
  bool _wasBusy = false;
  SubtitleMode _lastLiveMode = kSettings.subtitleMode;
  SubtitleMode _lastReadingMode = kSettings.readingMode;
  RemoteConfig _lastRemoteConfig = kSettings.remoteConfig;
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
    _wasBusy = _task.busy;
    _task.addListener(_onEngineUpdate);
    _asr.addListener(_onEngineUpdate);
    kSettings.addListener(_onSettingsChanged);
    _docFocus.addListener(_onDocFocus);
    _mirrorDoc();
    unawaited(_backfillReading());
    if (widget.initialPath == null) {
      unawaited(_task.preload());
    }
  }

  /// Nothing decoding, nothing unsaved — safe to write the whole document.
  bool get _transcriptQuiet => !_recording && !_task.busy && !_committing;

  void _onEngineUpdate() {
    if (_wasAtBottom) _scrollToEnd();
    if (!_recording && _editing && !_docDirty) _mirrorDoc();
    final finished = _wasBusy && !_task.busy;
    _wasBusy = _task.busy;
    setState(() {});
    // 遠端退回本地 — 一次性提示（kind 已由 engine 去重）。
    final notice = _asr.remoteFallback;
    if (notice != null && mounted) {
      _asr.remoteFallback = null;
      final l10n = AppLocalizations.of(context)!;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(switch (notice) {
          RemoteFallbackKind.translate => l10n.remoteFallbackTranslate,
          RemoteFallbackKind.stream => l10n.remoteFallbackStream,
          RemoteFallbackKind.asr => l10n.remoteFallbackAsr,
        }),
        duration: const Duration(seconds: 3),
      ));
    }
    if (finished && !_recording) unawaited(_backfillReading());
  }

  void _onSettingsChanged() {
    final liveChanged = kSettings.subtitleMode != _lastLiveMode;
    final readingChanged = kSettings.readingMode != _lastReadingMode;
    final remoteChanged = kSettings.remoteConfig != _lastRemoteConfig;
    _lastLiveMode = kSettings.subtitleMode;
    _lastReadingMode = kSettings.readingMode;
    _lastRemoteConfig = kSettings.remoteConfig;
    if (!liveChanged && !readingChanged && !remoteChanged) return;
    if (mounted) setState(() {});
    if (liveChanged && _recording && kSettings.subtitleMode != SubtitleMode.source) {
      unawaited(_asr.backfillTranslations());
    }
    if (readingChanged && !_recording && !_task.busy) {
      unawaited(_backfillReading());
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

  // ── Subtitle translation UI ──

  /// Backfill missing subtitles for the reading view and persist them.
  /// No-op in source mode and for empty transcripts — a fresh conversation
  /// must not trigger the one-time language-pack download.
  Future<void> _backfillReading() async {
    if (kSettings.readingMode == SubtitleMode.source) return;
    if (_asr.finals.isEmpty || _task.busy || _backfilling) return;
    setState(() {
      _backfilling = true;
      _backfillProgress = 0;
    });
    try {
      await _asr.backfillTranslations(
        reading: true,
        onProgress: (done, total) {
          if (!mounted) return;
          setState(() => _backfillProgress = total == 0 ? null : done / total);
        },
      );
      // The page may have been popped (or the conversation deleted) while
      // the backfill ran — never write the sidecar from a dead state.
      if (!mounted) return;
      _task.persistTranslations();
    } finally {
      if (mounted) {
        setState(() {
          _backfilling = false;
          _backfillProgress = null;
        });
      }
    }
  }

  /// Download the subtitle language packs behind a progress dialog (the
  /// plugin exposes no per-byte progress). Failures surface as a snackbar;
  /// translations fail soft either way.
  Future<void> _ensureSubtitlePacks() async {
    if (widget.asr.translations.packsReady) return;
    final l10n = AppLocalizations.of(context)!;
    unawaited(showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => PopScope(
        canPop: false,
        child: AlertDialog(
          content: Row(children: [
            const CircularProgressIndicator(),
            const SizedBox(width: 20),
            Expanded(child: Text(l10n.subtitlePackDownloading)),
          ]),
        ),
      ),
    ));
    Object? failure;
    try {
      await widget.asr.translations.ensurePacks();
    } catch (e) {
      failure = e;
    }
    if (!mounted) return;
    Navigator.of(context, rootNavigator: true).pop();
    if (failure != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(l10n.subtitlePackFailed)),
      );
    }
  }

  /// The AppBar subtitle-mode action: live mode while recording, reading
  /// mode otherwise — two independent preferences, one icon. The mode
  /// renders at once (setState before the pack download and backfill).
  Future<void> _showSubtitleMode() async {
    final l10n = AppLocalizations.of(context)!;
    final live = _recording;
    await showSubtitleModeSheet(
      context,
      title: l10n.subtitleModeTitle,
      current: live ? kSettings.subtitleMode : kSettings.readingMode,
      onSelect: (mode) async {
        // Update _last* before notifying kSettings so _onSettingsChanged does
        // not double-trigger backfill ahead of _ensureSubtitlePacks.
        if (live) {
          _lastLiveMode = mode;
          await kSettings.setSubtitleMode(mode);
        } else {
          _lastReadingMode = mode;
          await kSettings.setReadingMode(mode);
        }
        if (mounted) setState(() {});
        if (mode != SubtitleMode.source) await _ensureSubtitlePacks();
        if (live) {
          unawaited(_asr.backfillTranslations());
        } else {
          unawaited(_backfillReading());
        }
      },
    );
    if (mounted) setState(() {});
  }

  /// Source text row of one transcript line — the live view's original
  /// styling, extracted so subtitle rows can compose with it.
  Widget _sourceLine(String text, {bool italic = false, bool pending = false}) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Text(
        pending ? '…' : text,
        style: TextStyle(
          fontSize: 17,
          height: 1.5,
          fontStyle: italic ? FontStyle.italic : null,
          color: pending || italic ? scheme.onSurfaceVariant : scheme.onSurface,
        ),
      ),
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
    } catch (error) {
      debugPrint('Recording toggle failed: $error');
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
    try {
      await _task.ensureDraftReady();
    } catch (e) {
      debugPrint('Draft download failed: $e');
      if (mounted) {
        final l10n = AppLocalizations.of(context)!;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(l10n.draftDownloadFailed),
            action: SnackBarAction(
              label: l10n.retry,
              onPressed: () {
                if (mounted && !_recording && !_toggling) unawaited(_toggle());
              },
            ),
          ),
        );
      }
      return;
    }
    if (!mounted || _task.busy) return;
    await _asr.init();
    if (!mounted) {
      unawaited(_asr.releaseWorkers());
      return;
    }
    if (_asr.state != EngineState.ready) return;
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
    // If pass 2 is already idle, backfill immediately; otherwise
    // _onEngineUpdate triggers it once flushing finishes.
    if (!_task.busy) unawaited(_backfillReading());
  }

  String get _title =>
      widget.initialTitle ?? AppLocalizations.of(context)!.newConversationTitle;

  String get _elapsed {
    final s = _watch.elapsedMilliseconds ~/ 1000;
    return '${(s ~/ 60).toString().padLeft(2, '0')}:${(s % 60).toString().padLeft(2, '0')}';
  }

  String _quickPickerLabel(AppLocalizations l10n) {
    if (_asr.language == 'en') return 'EN';
    return _asr.language == 'zh' ? l10n.langZhShort : l10n.langYueShort;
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
    _asr.removeListener(_onEngineUpdate);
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
    kSettings.removeListener(_onSettingsChanged);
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
            icon: const Icon(Icons.translate_rounded),
            tooltip: l10n.subtitleModeTitle,
            onPressed: _showSubtitleMode,
          ),
          if (!_recording)
            IconButton(
              icon: Icon(_editing
                  ? Icons.check_rounded
                  : Icons.edit_outlined),
              tooltip: _editing ? l10n.readingTooltip : l10n.editTooltip,
              onPressed: () async {
                if (_editing) {
                  if (!await _commitDoc()) return;
                  if (mounted) setState(() => _editing = false);
                  unawaited(_backfillReading());
                } else {
                  _mirrorDoc();
                  setState(() => _editing = true);
                }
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
                    if (_asr.state == EngineState.initializing ||
                        _task.busy ||
                        _task.status == ConversationStatus.failed)
                      Padding(
                        padding: const EdgeInsets.all(12),
                        child: Text(
                          _asr.state == EngineState.initializing
                              ? l10n.loadingModel
                              : conversationStatusLabel(_task.status, l10n),
                        ),
                      ),
                    Expanded(
                      child: _recording
                          ? _liveTranscript()
                          : _editing
                              ? TextField(
                                  controller: _docCtrl,
                                  focusNode: _docFocus,
                                  readOnly: !_transcriptQuiet,
                                  maxLines: null,
                                  expands: true,
                                  keyboardType: TextInputType.multiline,
                                  textAlignVertical: TextAlignVertical.top,
                                  style: const TextStyle(
                                      fontSize: 17, height: 1.5),
                                  onChanged: (_) => _docDirty = true,
                                  decoration: InputDecoration(
                                    hintText: l10n.docHint,
                                    border: InputBorder.none,
                                    contentPadding:
                                        const EdgeInsets.all(16),
                                  ),
                                )
                              : _readingTranscript(),
                    ),
                    SafeArea(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                        child: Center(
                          child: _buildMicButton(l10n),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
    );
  }

  /// Mic button with a zero-height-cost bottom-right model badge when a LAN
  /// PC is configured: active sessions report live connection state, idle
  /// sessions preview the selected preference.
  Widget _buildMicButton(AppLocalizations l10n) {
    final cfg = kSettings.remoteConfig;
    final active = _recording || _task.busy;
    final usingPc =
        active ? (cfg.isActive && _asr.remoteConnected == true) : cfg.isActive;
    final tooltip = !cfg.isActive
        ? l10n.localModelName
        : usingPc
            ? l10n.remoteModelName
            : (_asr.remoteConnected == null
                ? l10n.remoteTesting
                : l10n.remoteTestFail);
    return _MicButton(
      recording: _recording,
      busy: _toggling || (!_recording && _task.busy),
      showModelBadge: cfg.isConfigured,
      usingPc: usingPc,
      badgeTooltip: tooltip,
      onTap: _toggle,
    );
  }

  /// Scrollable transcript list shell shared by the live and reading views:
  /// user-scroll detection + jump-to-latest FAB when scrolled up.
  Widget _transcriptList({
    required int itemCount,
    required IndexedWidgetBuilder itemBuilder,
  }) {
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
            itemCount: itemCount,
            itemBuilder: itemBuilder,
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

  /// Live view while recording: finalized segments plus the draft line,
  /// each with its subtitle row per the live display mode.
  Widget _liveTranscript() {
    return _transcriptList(
      itemCount: _asr.finals.length + (_asr.draft.isEmpty ? 0 : 1),
      itemBuilder: (context, i) {
        final mode = kSettings.subtitleMode;
        final subs = mode != SubtitleMode.source;
        if (i < _asr.finals.length) {
          final seg = _asr.finals[i];
          // Pass 2 still decoding: show the draft preview in place — the
          // text never vanishes at a cut, it upgrades to the final result.
          if (seg.decoding) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (mode != SubtitleMode.translation)
                  _sourceLine(seg.text, italic: true),
                if (subs) subtitleLine(context, '', pending: true),
              ],
            );
          }
          final pending = seg.text.isEmpty;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (mode != SubtitleMode.translation)
                _sourceLine(seg.text, pending: pending),
              if (subs &&
                  (mode == SubtitleMode.translation ||
                      seg.translationDisplay.isNotEmpty ||
                      seg.translating))
                subtitleLine(
                  context,
                  seg.translationDisplay,
                  pending: seg.translating,
                ),
            ],
          );
        }
        // Draft line (pass 1, unpunctuated) plus its subtitle.
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (mode != SubtitleMode.translation)
              _sourceLine(_asr.draft, italic: true),
            if (subs)
              subtitleLine(
                context,
                _asr.draftTranslation,
                pending: _asr.draftTranslating,
              ),
          ],
        );
      },
    );
  }

  /// Reading view while not recording: the finalized segments per the
  /// reading display mode. Data comes from the engine finals (loaded from
  /// the file when the task opened — no ASR engine runs); missing
  /// subtitles backfill through [_backfillReading]. In translation-only
  /// mode lines without a translation collapse — switch modes to read the
  /// source.
  Widget _readingTranscript() {
    final mode = kSettings.readingMode;
    return Column(
      children: [
        if (_backfilling)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: RoundedProgress(value: _backfillProgress),
          ),
        Expanded(
          child: _transcriptList(
            itemCount: _asr.finals.length,
            itemBuilder: (context, i) {
              final seg = _asr.finals[i];
              if (mode == SubtitleMode.translation) {
                // Lines without a translation hold '…' while the backfill
                // reaches them; they collapse only when the backfill
                // finished without producing one.
                final pending = seg.translationDisplay.isEmpty &&
                    (seg.decoding || seg.translating || _backfilling);
                return subtitleLine(
                  context,
                  seg.translationDisplay,
                  pending: pending,
                );
              }
              final subPending = seg.translating ||
                  (_backfilling && seg.translationDisplay.isEmpty);
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _sourceLine(
                    seg.text,
                    pending: seg.text.isEmpty || seg.decoding,
                  ),
                  // Source mode renders the source line only — the stored
                  // translations stay put for the other modes.
                  if (mode == SubtitleMode.bilingual &&
                      (seg.translating ||
                          seg.translationDisplay.isNotEmpty ||
                          subPending))
                    subtitleLine(
                      context,
                      seg.translationDisplay,
                      pending: subPending,
                    ),
                ],
              );
            },
          ),
        ),
      ],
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
  final bool showModelBadge;
  final bool usingPc;
  final String? badgeTooltip;
  final VoidCallback onTap;

  const _MicButton({
    required this.recording,
    required this.busy,
    this.showModelBadge = false,
    this.usingPc = false,
    this.badgeTooltip,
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
          if (widget.showModelBadge)
            Positioned(
              right: -2,
              bottom: -2,
              child: Tooltip(
                message: widget.badgeTooltip ?? '',
                child: Container(
                  width: 22,
                  height: 22,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: widget.usingPc
                        ? scheme.primary
                        : scheme.surfaceContainerHighest,
                    border: Border.all(color: scheme.surface, width: 2),
                  ),
                  child: Icon(
                    widget.usingPc
                        ? Icons.computer_outlined
                        : Icons.smartphone,
                    size: 12,
                    color: widget.usingPc
                        ? scheme.onPrimary
                        : scheme.onSurfaceVariant,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
