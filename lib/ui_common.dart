import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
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
import 'translation_service.dart' show SubtitleMode;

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

/// Non-zero popover anchor for iOS/iPad share sheets (`share_plus` throws on
/// iPad when `sharePositionOrigin` is null or empty).
Rect shareOrigin(BuildContext context) {
  final box = context.findRenderObject() as RenderBox?;
  if (box != null && box.hasSize && !box.size.isEmpty) {
    return box.localToGlobal(Offset.zero) & box.size;
  }
  return const Rect.fromLTWH(0, 0, 1, 1);
}

/// Shared UI atoms used on every page — section headers, value rows,
/// confirm dialogs, progress bars — so spacing, typography and colors
/// stay identical app-wide.

/// Section title above a grouped card or list.
Widget sectionHeader(String title) => Padding(
      padding: const EdgeInsets.fromLTRB(4, 16, 4, 8),
      child: Text(title,
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
    );

/// Row trailing: current value plus a chevron. Single line with ellipsis —
/// a long value must never squeeze the row title into vertical wrapping.
Widget valueTrailing(BuildContext context, String value) {
  final color = Theme.of(context).colorScheme.onSurfaceVariant;
  return Row(mainAxisSize: MainAxisSize.min, children: [
    Flexible(
      child: Text(
        value,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(color: color),
      ),
    ),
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

/// The translation row under a transcript line — small, secondary colour,
/// '…' while the translation is still decoding. Empty [text] renders
/// nothing.
Widget subtitleLine(
  BuildContext context,
  String text, {
  bool pending = false,
}) {
  if (text.isEmpty && !pending) return const SizedBox.shrink();
  final scheme = Theme.of(context).colorScheme;
  return Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: Text(
      text.isEmpty ? '…' : text,
      style: TextStyle(
        fontSize: 15,
        height: 1.4,
        color: scheme.onSurfaceVariant,
      ),
    ),
  );
}

/// Localized label for a [SubtitleMode] — shared by the display-mode
/// sheet, the export sheet and the settings page.
String subtitleModeLabel(SubtitleMode mode, AppLocalizations l10n) =>
    switch (mode) {
      SubtitleMode.source => l10n.subtitleModeSource,
      SubtitleMode.bilingual => l10n.subtitleModeBilingual,
      SubtitleMode.translation => l10n.subtitleModeTranslation,
    };

/// The three-way display-mode sheet — shared by the recording page (live
/// subtitle mode) and the reading view (reading mode). Footer carries the
/// ML Kit attribution the usage guidelines require.
Future<void> showSubtitleModeSheet(
  BuildContext context, {
  required String title,
  required SubtitleMode current,
  required ValueChanged<SubtitleMode> onSelect,
}) async {
  final l10n = AppLocalizations.of(context)!;
  final scheme = Theme.of(context).colorScheme;
  final selected = await showModalBottomSheet<SubtitleMode>(
    context: context,
    builder: (sheetContext) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
            child: Text(title,
                style: const TextStyle(
                    fontSize: 16, fontWeight: FontWeight.w600)),
          ),
          RadioGroup<SubtitleMode>(
            groupValue: current,
            onChanged: (v) => Navigator.pop(sheetContext, v),
            child: Column(
              children: [
                for (final mode in SubtitleMode.values)
                  RadioListTile<SubtitleMode>(
                    value: mode,
                    title: Text(subtitleModeLabel(mode, l10n)),
                  ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: Text(
              l10n.subtitleAttribution,
              style:
                  TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
            ),
          ),
        ],
      ),
    ),
  );
  if (selected != null && selected != current) onSelect(selected);
}

/// 單筆要匯出的對話：標題、逐字稿路徑與修改時間（組 zip 內檔名用）。
typedef ExportItem = ({String title, String txtPath, DateTime modified});

/// 一個對話匯出後的 zip 內檔名：日期時間前綴＋消毒過的標題，
/// 例如 `2026-12-12_1430_新對話.txt`。
String exportEntryName(String title, DateTime modified, String suffix) {
  final safe = title.replaceAll(RegExp(r'[/\\:*?"<>|]'), '_');
  String two(int v) => v.toString().padLeft(2, '0');
  return '${modified.year}-${two(modified.month)}-${two(modified.day)}'
      '_${two(modified.hour)}${two(modified.minute)}_$safe$suffix';
}

/// 回傳 [name] 在 [used] 中第一個未用的變體，撞名時在副檔名前加
/// `_2`、`_3`…
String uniqueZipName(Set<String> used, String name) {
  var candidate = name;
  var i = 2;
  while (used.contains(candidate)) {
    candidate =
        '${p.basenameWithoutExtension(name)}_$i${p.extension(name)}';
    i++;
  }
  used.add(candidate);
  return candidate;
}

/// 把 name → bytes 打包成應用程式暫存目錄裡的一個 zip，產生前先清掃
/// 舊的匯出 zip（與 prepareAudioExport 同一模式）。
Future<File> buildExportZip(Map<String, List<int>> entries,
    {Directory? dir}) async {
  final tmp = dir ?? await getTemporaryDirectory();
  await for (final e in tmp
      .list()
      .where((e) => p.basename(e.path).startsWith('voloc-export-'))) {
    try {
      await e.delete(recursive: true);
    } catch (_) {}
  }
  final archive = Archive();
  for (final e in entries.entries) {
    archive.addFile(ArchiveFile(e.key, e.value.length, e.value));
  }
  final f = File(p.join(
      tmp.path, 'voloc-export-${DateTime.now().millisecondsSinceEpoch}.zip'));
  await f.writeAsBytes(ZipEncoder().encode(archive));
  return f;
}

/// 一或多個對話的匯出選項：純文字、時間標記文字（sidecar 帶有段落
/// 時間時）與已存音訊（錄音還在寫入時停用）。單筆直接分享檔案；多筆
/// 打包成一個 zip。
Future<void> showExportSheet(
  BuildContext context, {
  required List<ExportItem> items,
  bool recording = false,
}) async {
  final l10n = AppLocalizations.of(context)!;
  final store = TranscriptStore();

  bool hasAudioFile(String txtPath) {
    final aac = File(TranscriptStore.audioPath(txtPath));
    final pcm = File(TranscriptStore.pcmPath(txtPath));
    return (aac.existsSync() && aac.lengthSync() > 0) ||
        (pcm.existsSync() && pcm.lengthSync() > 0);
  }

  final anyTags = items
      .any((it) => store.readMeta(it.txtPath).starts.any((s) => s != null));
  final anyAudio = !recording && items.any((it) => hasAudioFile(it.txtPath));
  final shareText = items.length == 1
      ? items.first.title
      : l10n.sharedCount(items.length);
  // Export display mode — picked per export (defaults to the reading
  // preference), not tied to any live session state.
  var mode = kSettings.readingMode;

  Future<void> shareFiles(List<XFile> files, String text) =>
      SharePlus.instance.share(ShareParams(
        files: files,
        text: text,
        sharePositionOrigin: shareOrigin(context),
      ));

  /// 顯示「準備中」對話框，同時由 [job] 產生要分享的檔案。
  Future<void> shareWithProgress(
      Future<List<XFile>> Function() job) async {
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
    List<XFile>? files;
    Object? failure;
    try {
      files = await job();
    } catch (e) {
      failure = e;
    }
    if (!context.mounted) return;
    Navigator.of(context, rootNavigator: true).pop();
    if (failure != null || files == null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(l10n.exportFailed)));
      return;
    }
    await shareFiles(files, shareText);
  }

  /// Render one or more text items: single item writes a file in tmp,
  /// multiple items pack into a single zip via [buildExportZip].
  Future<List<XFile>> packText(
    String suffix,
    Future<String> Function(ExportItem it) render,
  ) async {
    if (items.length == 1) {
      final it = items.first;
      final tmp = await getTemporaryDirectory();
      final f = File(p.join(
          tmp.path, '${p.basenameWithoutExtension(it.txtPath)}$suffix'));
      await f.writeAsString(await render(it));
      return [XFile(f.path)];
    }
    final used = <String>{};
    final entries = <String, List<int>>{};
    for (final it in items) {
      entries[uniqueZipName(
              used, exportEntryName(it.title, it.modified, suffix))] =
          utf8.encode(await render(it));
    }
    return [XFile((await buildExportZip(entries)).path)];
  }

  Future<void> shareTimed() async {
    Future<List<XFile>> build() => packText('_timed.txt', (it) async {
          final meta = store.readMeta(it.txtPath);
          final (lines, extra) = await store.readExportLines(
              it.txtPath, mode, script: kSettings.chineseScript);
          return buildTimedText(lines, meta.starts, extra: extra);
        });

    if (items.length == 1) {
      await shareFiles(await build(), shareText);
    } else {
      await shareWithProgress(build);
    }
  }

  Future<void> sharePlain() async {
    // Source mode keeps the original file (name and mtime stay intact).
    if (mode == SubtitleMode.source) {
      if (items.length == 1) {
        await shareFiles([XFile(items.first.txtPath)], shareText);
        return;
      }
      await shareWithProgress(() async {
        final used = <String>{};
        final entries = <String, List<int>>{
          for (final it in items)
            uniqueZipName(
                used, exportEntryName(it.title, it.modified, '.txt')):
              File(it.txtPath).readAsBytesSync(),
        };
        return [XFile((await buildExportZip(entries)).path)];
      });
      return;
    }
    await shareWithProgress(() => packText('.txt', (it) async {
          final (lines, extra) = await store.readExportLines(
              it.txtPath, mode, script: kSettings.chineseScript);
          final out = <String>[];
          for (var i = 0; i < lines.length; i++) {
            out.add(lines[i]);
            final sub = i < extra.length ? extra[i] : null;
            if (sub != null && sub.isNotEmpty) out.add(sub);
          }
          return out.join('\n');
        }));
  }

  Future<void> shareAudio() async {
    await shareWithProgress(() async {
      final eligible = [
        for (final it in items)
          if (hasAudioFile(it.txtPath)) it,
      ];
      if (items.length == 1) {
        return [XFile((await prepareAudioExport(eligible.first.txtPath)).path)];
      }
      final used = <String>{};
      final entries = <String, List<int>>{};
      for (final it in eligible) {
        final audio = await prepareAudioExport(it.txtPath);
        entries[uniqueZipName(
            used, exportEntryName(it.title, it.modified, '.aac'))] =
            audio.readAsBytesSync();
      }
      return [XFile((await buildExportZip(entries)).path)];
    });
  }

  await showModalBottomSheet<void>(
    context: context,
    builder: (sheetContext) => SafeArea(
      child: StatefulBuilder(
        builder: (sheetContext, setSheetState) => Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
              child: SegmentedButton<SubtitleMode>(
                showSelectedIcon: false,
                segments: [
                  for (final m in SubtitleMode.values)
                    ButtonSegment(
                      value: m,
                      label: Text(subtitleModeLabel(m, l10n)),
                    ),
                ],
                selected: {mode},
                onSelectionChanged: (s) =>
                    setSheetState(() => mode = s.first),
              ),
            ),
            ListTile(
              leading: const Icon(Icons.text_snippet_outlined),
              title: Text(l10n.exportPlainText),
              onTap: () {
                Navigator.pop(sheetContext);
                sharePlain();
              },
            ),
        ListTile(
          leading: const Icon(Icons.schedule_outlined),
          title: Text(l10n.exportTimedText),
          enabled: anyTags,
          onTap: () {
            Navigator.pop(sheetContext);
            shareTimed();
          },
        ),
        ListTile(
          leading: const Icon(Icons.audiotrack_rounded),
          title: Text(l10n.exportAudio),
          enabled: anyAudio,
          onTap: () {
            Navigator.pop(sheetContext);
            shareAudio();
          },
        ),
          ],
        ),
      ),
    ),
  );
}
