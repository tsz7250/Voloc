import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import 'app_settings.dart';
import 'asr_models.dart';
import 'audio_export.dart';
import 'conversation_tasks.dart';
import 'l10n/app_localizations.dart';
import 'transcript_store.dart';

String conversationStatusLabel(
  ConversationStatus status,
  AppLocalizations l10n,
) =>
    switch (status) {
      ConversationStatus.queued => l10n.conversationQueued,
      ConversationStatus.processing => l10n.conversationProcessing,
      ConversationStatus.recording => l10n.conversationRecording,
      ConversationStatus.failed => l10n.conversationFailed,
      ConversationStatus.idle => '',
    };

/// Shared UI atoms used on every page — section headers, value rows,
/// confirm dialogs, progress bars — so spacing, typography and colors
/// stay identical app-wide.

/// Section title above a grouped card or list.
Widget sectionHeader(String title) => Padding(
      padding: const EdgeInsets.fromLTRB(4, 16, 4, 8),
      child: Text(title,
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
    );

/// Row trailing: current value plus a chevron.
Widget valueTrailing(BuildContext context, String value) {
  final color = Theme.of(context).colorScheme.onSurfaceVariant;
  return Row(mainAxisSize: MainAxisSize.min, children: [
    Flexible(child: Text(value, style: TextStyle(color: color))),
    const SizedBox(width: 4),
    Icon(Icons.chevron_right, size: 20, color: color),
  ]);
}

/// Display name of the UI language currently set in [kSettings].
String localeLabel(AppLocalizations l10n) => switch (kSettings.localeCode) {
      'zhHant' => l10n.localeZhHant,
      'zhHans' => l10n.localeZhHans,
      'en' => l10n.localeEn,
      _ => l10n.localeSystem,
    };

/// Localized display name for a downloadable model — the registry labels in
/// asr_core are plain Chinese (pure-Dart file), the UI layer translates.
String modelLabel(DedicatedModel m, AppLocalizations l10n) => switch (m.id) {
      'paraformer-zh' => l10n.modelNameParaformerZh,
      'funasr-nano' => l10n.modelNameFunasrNano,
      'wenet-yue' => l10n.modelNameWenetYue,
      'parakeet-v2' => l10n.modelNameParakeetV2,
      'moonshine-v2-en' => l10n.modelNameMoonshineV2En,
      'punct' => l10n.modelNamePunct,
      'draft-zh-2025' => l10n.modelNameDraftZh,
      'draft-en-xasr' => l10n.modelNameDraftEn,
      'draft-yue-para' => l10n.modelNameDraftYue,
      _ => m.label,
    };

/// Size label for model pickers: self-punctuating models are all-in; the
/// rest need the shared punctuation model on top (its own download unit).
String modelSizeLabelPlus(DedicatedModel m, AppLocalizations l10n) =>
    m.selfPunctuating
        ? modelSizeLabel(m.totalBytes)
        : '${modelSizeLabel(m.totalBytes)} + ${l10n.punctShort} ${modelSizeLabel(punctFile.sizeBytes)}';

/// Confirmation dialog with a cancel and a confirm button. Destructive
/// confirmations tint the confirm button with the scheme error color.
Future<bool> showConfirmDialog({
  required BuildContext context,
  required String title,
  required String body,
  required String confirmLabel,
  required String cancelLabel,
  bool destructive = false,
}) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(title),
      content: Text(body),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(cancelLabel)),
        TextButton(
          onPressed: () => Navigator.pop(context, true),
          style: destructive
              ? TextButton.styleFrom(
                  foregroundColor:
                      Theme.of(context).colorScheme.error,
                )
              : null,
          child: Text(confirmLabel),
        ),
      ],
    ),
  );
  return ok == true;
}

/// Output-script picker shared by the setup page and the quick picker:
/// a locked info row for English (models output directly), otherwise the
/// simplified/traditional radio group. [value] == null renders the lock.
class ScriptPicker extends StatelessWidget {
  final String? value;
  final ValueChanged<String?>? onChanged;
  const ScriptPicker({super.key, required this.value, this.onChanged});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    assert(value == null || onChanged != null);
    if (value == null) {
      return ListTile(
        leading: const Icon(Icons.lock_outline),
        title: Text(l10n.scriptEnglishTitle),
        subtitle: Text(l10n.scriptEnglishSubtitle),
        enabled: false,
      );
    }
    return RadioGroup<String>(
      groupValue: value,
      onChanged: onChanged!,
      child: Column(
        children: [
          RadioListTile<String>(
              value: 'simplified', title: Text(l10n.scriptSimplified)),
          RadioListTile<String>(
              value: 'traditional', title: Text(l10n.scriptTraditional)),
        ],
      ),
    );
  }
}

/// App-wide rounded linear progress bar.
class RoundedProgress extends StatelessWidget {
  final double? value;
  const RoundedProgress({super.key, this.value});

  @override
  Widget build(BuildContext context) {
    return LinearProgressIndicator(
      value: value,
      minHeight: 6,
      borderRadius: BorderRadius.circular(3),
    );
  }
}

/// Export options for one conversation: plain text, timestamped text (when
/// the sidecar carries any segment times) and the saved AAC audio (when a
/// recording is not still appending to it).
Future<void> showExportSheet(
  BuildContext context, {
  required String title,
  required String txtPath,
  bool recording = false,
}) async {
  final l10n = AppLocalizations.of(context)!;
  final store = TranscriptStore();
  final meta = store.readMeta(txtPath);
  final hasTags = meta.starts.any((s) => s != null);
  final aacPath = TranscriptStore.audioPath(txtPath);
  final aac = File(aacPath);
  final pcm = File(TranscriptStore.pcmPath(txtPath));
  final hasAudio = !recording &&
      ((aac.existsSync() && aac.lengthSync() > 0) ||
          (pcm.existsSync() && pcm.lengthSync() > 0));

  Future<void> shareAudio() async {
    unawaited(
      showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => PopScope(
          canPop: false,
          child: AlertDialog(
            content: Row(
              children: [
                const CircularProgressIndicator(),
                const SizedBox(width: 20),
                Expanded(child: Text(l10n.preparingExport)),
              ],
            ),
          ),
        ),
      ),
    );
    File? audio;
    Object? failure;
    try {
      audio = await prepareAudioExport(txtPath);
    } catch (e) {
      failure = e;
    }
    if (!context.mounted) return;
    Navigator.of(context, rootNavigator: true).pop();
    if (failure != null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(l10n.exportFailed)));
      return;
    }
    await SharePlus.instance.share(
      ShareParams(files: [XFile(audio!.path)], text: title),
    );
  }

  Future<void> shareTimed() async {
    final lines = File(txtPath)
        .readAsStringSync()
        .split('\n')
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .toList();
    final tmp = await getTemporaryDirectory();
    final f = File(p.join(tmp.path,
        '${p.basenameWithoutExtension(txtPath)}_timed.txt'));
    await f.writeAsString(buildTimedText(lines, meta.starts));
    await SharePlus.instance
        .share(ShareParams(files: [XFile(f.path)], text: title));
  }

  await showModalBottomSheet<void>(
    context: context,
    builder: (sheetContext) => SafeArea(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        ListTile(
          leading: const Icon(Icons.text_snippet_outlined),
          title: Text(l10n.exportPlainText),
          onTap: () {
            Navigator.pop(sheetContext);
            SharePlus.instance
                .share(ShareParams(files: [XFile(txtPath)], text: title));
          },
        ),
        ListTile(
          leading: const Icon(Icons.schedule_outlined),
          title: Text(l10n.exportTimedText),
          enabled: hasTags,
          onTap: () {
            Navigator.pop(sheetContext);
            shareTimed();
          },
        ),
        ListTile(
          leading: const Icon(Icons.audiotrack_rounded),
          title: Text(l10n.exportAudio),
          enabled: hasAudio,
          onTap: () {
            Navigator.pop(sheetContext);
            shareAudio();
          },
        ),
      ]),
    ),
  );
}
