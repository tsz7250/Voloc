import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import 'app_settings.dart';
import 'l10n/app_localizations.dart';
import 'transcript_store.dart';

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
  final hasAudio = !recording && aac.existsSync() && aac.lengthSync() > 0;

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
            SharePlus.instance
                .share(ShareParams(files: [XFile(aacPath)], text: title));
          },
        ),
      ]),
    ),
  );
}
