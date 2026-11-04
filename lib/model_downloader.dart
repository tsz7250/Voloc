import 'dart:async';
import 'dart:io';

import 'package:background_downloader/background_downloader.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import 'asr_models.dart';

/// Progress of a model download, fraction is 0..1 across all files.
class DownloadProgress {
  final String modelId;
  final double fraction;
  final int downloadedBytes;
  final int totalBytes;
  final String currentFile;
  const DownloadProgress({
    required this.modelId,
    required this.fraction,
    required this.downloadedBytes,
    required this.totalBytes,
    required this.currentFile,
  });

  /// Progress entry for [m] with the bytes derived from [fraction].
  factory DownloadProgress.forModel(DedicatedModel m,
      {required double fraction, required String currentFile}) {
    return DownloadProgress(
      modelId: m.id,
      fraction: fraction,
      downloadedBytes: (fraction * m.totalBytes).round(),
      totalBytes: m.totalBytes,
      currentFile: currentFile,
    );
  }
}

/// Models currently downloading (guards double-taps; survives sheet close).
final Set<String> activeDownloads = {};

/// Cancel any background tasks for [modelId] — leftovers from a killed
/// session (before a fresh download) or still running (before a delete).
/// Tolerates plugin failure (tests).
Future<void> cancelTasksForModel(String modelId) async {
  try {
    final tasks = await FileDownloader().allTasks();
    final ids = [
      for (final t in tasks) if (t.metaData == modelId) t.taskId
    ];
    if (ids.isNotEmpty) await FileDownloader().cancelTasksWithIds(ids);
  } catch (_) {}
}

/// Download a dedicated model's files through the OS background downloader
/// (WorkManager on Android, background URLSession on iOS) — downloads keep
/// running when the app is backgrounded or killed; progress is delivered via
/// the central `updates` stream (watched by DownloadTracker). Files already on
/// disk with the expected size are skipped, so an interrupted download
/// resumes from the first missing file.
///
/// [onProgress] receives per-file live fractions: an awaited `download()`
/// routes its updates to these callbacks only — they never reach the shared
/// `updates` stream (background_downloader routes awaited tasks exclusively
/// to `awaitTasks`).
Future<void> downloadModel(
    DedicatedModel model, String modelsDir,
    {void Function(DownloadFile file, double fraction)? onProgress}) async {
  if (!activeDownloads.add(model.id)) {
    throw Exception('該模型已在下載中');
  }
  final fd = FileDownloader();
  try {
    // Tasks left over from a killed session — cancel them so the loop below
    // owns the whole model (completed files are skipped by the size check).
    await cancelTasksForModel(model.id);

    for (final f in model.files) {
      final dst = File(p.join(modelsDir, f.dir, f.name));
      await Directory(dst.parent.path).create(recursive: true);
      if (dst.existsSync() && dst.lengthSync() == f.sizeBytes) continue;

      final task = DownloadTask(
        taskId: 'voloc-model:${model.id}:${f.dir}/${f.name}',
        url: f.url,
        // Matches prepareModels(): applicationSupport/models/<model id>.
        baseDirectory: BaseDirectory.applicationSupport,
        directory: 'models/${f.dir}',
        filename: f.name,
        metaData: model.id,
        // Transient kills (app backgrounded in the window before the
        // foreground service rises, network blips) become waitingToRetry
        // instead of a final failure — WorkManager re-runs with backoff.
        retries: 3,
        // The running notification enables Android's foreground-service mode
        // (Config.runInForegroundIfFileLargerThan) which lifts WorkManager's
        // 9-minute limit for our 250–500MB model files.
        notificationConfig: TaskNotificationConfig(
          running: const TaskNotification('Voloc', '{filename}'),
          progressBar: true,
        ),
      );
      final result = await fd.download(
          task,
          onProgress: onProgress == null
              ? null
              : (fraction) => onProgress(f, fraction));
      // The native side may have finished while this isolate was suspended —
      // trust the file on disk over the reported status.
      if (result.status != TaskStatus.complete &&
          !(dst.existsSync() && dst.lengthSync() == f.sizeBytes)) {
        throw Exception(result.status == TaskStatus.notFound
            ? '下載失敗 HTTP 404：${f.name}'
            : '下載失敗（${f.name}），請重試');
      }
    }
  } finally {
    activeDownloads.remove(model.id);
  }
}

/// Aggregate download fraction across a model's files: files already on disk
/// with the expected size count as done; a file in flight contributes its
/// fraction keyed `<dir>/<name>`. 1.0 when nothing remains.
double aggregateDownloadFraction(
    DedicatedModel model, String modelsDir, Map<String, double> fileFraction) {
  final total = model.totalBytes;
  if (total == 0) return 1;
  var done = 0;
  for (final f in model.files) {
    final file = File(p.join(modelsDir, f.dir, f.name));
    if (file.existsSync() && file.lengthSync() == f.sizeBytes) {
      done += f.sizeBytes;
      continue;
    }
    final frac = fileFraction['${f.dir}/${f.name}'];
    if (frac != null) done += (frac.clamp(0.0, 1.0) * f.sizeBytes).round();
  }
  return done / total;
}

/// Fold one progress update into the stored entry for [m]: aggregate across
/// the model's files, then return the new entry — null when [old] already
/// reflects it (no UI rebuild needed). Pure aside from disk stat calls.
DownloadProgress? foldProgress(DedicatedModel m, String modelsDir,
    Map<String, double> liveFractions, String currentFile,
    DownloadProgress? old) {
  final fraction = aggregateDownloadFraction(m, modelsDir, liveFractions);
  if (old != null &&
      old.fraction == fraction &&
      old.currentFile == currentFile) {
    return null;
  }
  return DownloadProgress.forModel(m, fraction: fraction, currentFile: currentFile);
}

/// Delete a downloaded model, cancelling any of its background tasks that
/// are still running. The shared punctuation model is kept — other dedicated
/// models may still need it.
Future<void> deleteModel(DedicatedModel model, String modelsDir) async {
  await cancelTasksForModel(model.id);
  final dir = Directory(p.join(modelsDir, model.id));
  if (dir.existsSync()) await dir.delete(recursive: true);
}

/// Central download watch, owned by AsrService (the ChangeNotifier): starts
/// the OS background downloader once, and keeps [downloads] fresh from its
/// update stream. Side effects surface via [onChanged] (rebuild UI) and
/// [onModelCompleted] (rebuild the final recognizer); [modelsDir] is read
/// live — it is null until the models are prepared.
class DownloadTracker {
  final void Function()? onChanged;
  final void Function()? onModelCompleted;
  final String? Function() modelsDir;

  /// Model download progress by model id (drives the home progress bar and
  /// the settings page rows).
  final Map<String, DownloadProgress> downloads = {};

  StreamSubscription<Object>? _sub;
  bool _started = false;

  DownloadTracker(
      {required this.modelsDir, this.onChanged, this.onModelCompleted});

  /// Start the OS background downloader once: foreground-service mode for
  /// large files, central tracking (survives app restart), the update
  /// stream feeding [downloads], and progress entries for tasks left
  /// running by a previous session. Tolerates failure (test env) — a failed
  /// start resets so the next download retries initialization.
  Future<void> ensureStarted() async {
    if (_started) return;
    _started = true;
    try {
      // Android 13+ needs the notification permission granted for the
      // foreground-service download notification (and the FGS itself).
      if (await FileDownloader()
              .permissions
              .status(PermissionType.notifications) !=
          PermissionStatus.granted) {
        await FileDownloader()
            .permissions
            .request(PermissionType.notifications);
      }
      await FileDownloader().configure(globalConfig: [
        // MB — the running notification + this config make large files run
        // in an Android foreground service, lifting WorkManager's 9-minute
        // background limit.
        (Config.runInForegroundIfFileLargerThan, 100),
      ]);
      await FileDownloader().start(autoCleanDatabase: true);
      _sub ??= FileDownloader().updates.listen(_handleUpdate);
      final dir = modelsDir();
      if (dir == null) return;
      for (final t in await FileDownloader().allTasks()) {
        final m = anyModelById(t.metaData);
        if (m == null || downloads.containsKey(t.metaData)) continue;
        final prog = foldProgress(m, dir, const {}, t.filename, null);
        if (prog == null) continue;
        downloads[t.metaData] = prog;
        onChanged?.call();
      }
    } catch (e) {
      // Plugin unavailable (tests) — downloads still work, progress UI degrades.
      debugPrint('DownloadTracker init failed: $e');
      _started = false; // retry on the next download attempt
    }
  }

  /// Fold downloader updates into [downloads]: progress from each file task
  /// (aggregated across the model's files), entry removal + final rebuild on
  /// completion. Errors stay with the awaiting caller (downloadDedicated).
  void _handleUpdate(Object update) {
    if (update is TaskProgressUpdate) {
      final modelId = update.task.metaData;
      final m = anyModelById(modelId);
      final dir = modelsDir();
      if (m == null || dir == null || update.progress < 0) {
        return; // negative progress is a final-state sentinel, not progress
      }
      final task = update.task;
      final key = '${p.basename(task.directory)}/${task.filename}';
      final prog =
          foldProgress(m, dir, {key: update.progress}, task.filename, downloads[modelId]);
      if (prog == null) return;
      downloads[modelId] = prog;
      onChanged?.call();
    } else if (update is TaskStatusUpdate) {
      final modelId = update.task.metaData;
      final m = anyModelById(modelId);
      final dir = modelsDir();
      if (m == null || dir == null) return;
      if (update.status == TaskStatus.complete) {
        if (m.isDownloaded(dir)) {
          downloads.remove(modelId);
          onModelCompleted?.call(); // the new model (or punct) takes effect at once
          onChanged?.call();
        }
      } else if (update.status == TaskStatus.failed ||
          update.status == TaskStatus.notFound ||
          update.status == TaskStatus.canceled) {
        // Session callers manage their own entry; drop only restored tasks.
        if (!activeDownloads.contains(modelId) && downloads.containsKey(modelId)) {
          downloads.remove(modelId);
          onChanged?.call();
        }
      }
    }
  }

  /// Fold a live per-file fraction (from the awaited `download()` callbacks)
  /// into [downloads] for [m] — the shared `updates` stream never sees
  /// awaited tasks' updates (see downloadModel).
  void foldFileProgress(
      DedicatedModel m, String modelsDir, DownloadFile f, double fraction) {
    final prog = foldProgress(m, modelsDir, {'${f.dir}/${f.name}': fraction},
        f.name, downloads[m.id]);
    if (prog == null) return;
    downloads[m.id] = prog;
    onChanged?.call();
  }

  /// Stop watching (AsrService.dispose).
  void dispose() {
    _sub?.cancel();
  }}
