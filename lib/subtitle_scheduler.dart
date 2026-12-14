import 'dart:async';

import 'package:flutter/foundation.dart';

import 'app_settings.dart';
import 'asr_service.dart' show FinalSegment;
import 'translation_service.dart';

/// Schedules on-device/remote subtitle translations for a live or reopened
/// conversation: debounced draft translation, per-segment translation,
/// full-document backfill, and display-script reconversion.
class SubtitleScheduler {
  SubtitleScheduler({
    required this.translations,
    required this.finals,
    required this.language,
    required this.draftRaw,
    required this.isDisposed,
    required this.onChanged,
    this.draftDebounce = const Duration(milliseconds: 600),
  });

  final TranslationService translations;
  final List<FinalSegment> finals;
  final String Function() language;
  final String Function() draftRaw;
  final bool Function() isDisposed;
  final VoidCallback onChanged;
  final Duration draftDebounce;

  /// Live subtitle translation of the active draft in display form ('' = none).
  String draftTranslation = '';
  bool draftTranslating = false;

  Timer? _draftTimer;
  String _draftSource = '';

  Future<String> _displayFor(String raw) => TranslationService.displayTranslation(
        raw,
        language: language(),
        script: kSettings.chineseScript,
      );

  /// Schedule or clear debounced draft subtitle translation when raw draft
  /// text changes.
  void onDraftChanged(String raw) {
    _draftTimer?.cancel();
    if (raw.isEmpty) {
      _draftSource = '';
      if (draftTranslation.isNotEmpty || draftTranslating) {
        draftTranslation = '';
        draftTranslating = false;
        onChanged();
      }
      return;
    }
    if (kSettings.subtitleMode != SubtitleMode.source) {
      _draftTimer = Timer(draftDebounce, () {
        unawaited(_translateDraft());
      });
    }
  }

  /// Queue [s] for translation when the active display mode shows translations
  /// and the segment has final text without one yet.
  Future<void> translateSegmentIfDue(FinalSegment s,
      {bool reading = false}) async {
    final active = reading ? kSettings.readingMode : kSettings.subtitleMode;
    if (active == SubtitleMode.source) return;
    if (s.text.isEmpty || s.translating || s.translation.isNotEmpty) return;
    await _translateSegment(s);
  }

  Future<void> _translateSegment(FinalSegment s) async {
    s.translating = true;
    onChanged();
    final out = await translations.translate(s.text, language());
    if (isDisposed() || !finals.contains(s)) return;
    s.translating = false;
    if (out.isNotEmpty) {
      s.translation = out;
      s.translationDisplay = await _displayFor(out);
    }
    onChanged();
  }

  /// Translate every final segment still missing its translation.
  /// [reading] gates dynamically on `kSettings.readingMode` (else
  /// `subtitleMode`) so switching back to `source` cancels mid-loop.
  Future<void> backfill({
    bool reading = false,
    void Function(int done, int total)? onProgress,
  }) async {
    SubtitleMode currentMode() =>
        reading ? kSettings.readingMode : kSettings.subtitleMode;
    if (currentMode() == SubtitleMode.source) return;
    final pending = [
      for (final s in List.of(finals))
        if (s.text.isNotEmpty && !s.translating && s.translation.isEmpty) s,
    ];
    if (pending.isEmpty) return;
    try {
      await translations.ensurePacks();
    } catch (_) {
      // Packs unavailable (offline) — queued translations fail soft below.
    }
    var done = 0;
    final total = pending.length;
    for (final s in pending) {
      if (isDisposed() || currentMode() == SubtitleMode.source) {
        return;
      }
      await translateSegmentIfDue(s, reading: reading);
      done++;
      onProgress?.call(done, total);
    }
    // Let the queued translations drain before the caller persists.
    await translations.drained;
  }

  /// Fill in display forms for translations loaded from the sidecar without
  /// one yet (reopen path — raw forms are already stored).
  Future<void> convertMissingDisplays() async {
    for (final s in List.of(finals)) {
      if (s.translation.isEmpty || s.translationDisplay.isNotEmpty) continue;
      s.translationDisplay = await _displayFor(s.translation);
      if (isDisposed()) return;
    }
    onChanged();
  }

  /// Reconvert the display form of every stored translation (raw form
  /// unchanged — no re-translation, just OpenCC).
  Future<void> reconvertDisplays() async {
    for (final s in List.of(finals)) {
      if (s.translation.isEmpty) continue;
      final display = await _displayFor(s.translation);
      if (isDisposed() || !finals.contains(s)) return;
      s.translationDisplay = display;
    }
    if (isDisposed()) return;
    // The draft subtitle refills through its debounce — drop the stale one.
    draftTranslation = '';
    onChanged();
  }

  Future<void> _translateDraft() async {
    final raw = draftRaw();
    if (raw.isEmpty || raw == _draftSource) return;
    _draftSource = raw;
    draftTranslating = true;
    onChanged();
    final out = await translations.translate(raw, language());
    if (isDisposed() || draftRaw() != raw) {
      if (!isDisposed() && draftTranslating) {
        draftTranslating = false;
        onChanged();
      }
      return;
    }
    draftTranslating = false;
    if (out.isNotEmpty) {
      final display = await _displayFor(out);
      if (isDisposed() || draftRaw() != raw) return;
      draftTranslation = display;
    }
    onChanged();
  }

  void reset() {
    _draftTimer?.cancel();
    _draftSource = '';
    draftTranslation = '';
    draftTranslating = false;
  }

  void dispose() {
    _draftTimer?.cancel();
  }
}
