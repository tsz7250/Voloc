import 'dart:io';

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
}

/// Models currently downloading (guards double-taps; survives sheet close).
final Set<String> activeDownloads = {};

/// Download a dedicated model's files from HuggingFace. Files already on disk
/// with the expected size are skipped, so an interrupted download resumes
/// from the first missing file.
Future<void> downloadModel(
  DedicatedModel model,
  String modelsDir, {
  void Function(DownloadProgress)? onProgress,
}) async {
  if (!activeDownloads.add(model.id)) {
    throw Exception('該模型已在下載中');
  }
  final client = HttpClient();
  try {
    final total = model.files.fold<int>(0, (a, f) => a + f.sizeBytes);
    var done = 0;
    var lastPercent = -1;
    void report(String file) {
      final percent = total == 0 ? 100 : (done * 100 ~/ total);
      if (percent != lastPercent) {
        lastPercent = percent;
        onProgress?.call(DownloadProgress(
          modelId: model.id,
          fraction: total == 0 ? 1 : done / total,
          downloadedBytes: done,
          totalBytes: total,
          currentFile: file,
        ));
      }
    }

    for (final f in model.files) {
      final dir = Directory(p.join(modelsDir, f.dir));
      await dir.create(recursive: true);
      final dst = File(p.join(dir.path, f.name));
      if (dst.existsSync() && dst.lengthSync() == f.sizeBytes) {
        done += f.sizeBytes;
        report(f.name);
        continue;
      }

      final tmp = File(p.join(dir.path, '${f.name}.part'));
      final request = await client.getUrl(Uri.parse(f.url));
      final response = await request.close();
      if (response.statusCode != 200) {
        throw Exception('下載失敗 HTTP ${response.statusCode}：${f.name}');
      }
      final sink = tmp.openWrite();
      try {
        await for (final chunk in response) {
          done += chunk.length;
          sink.add(chunk);
          report(f.name);
        }
        await sink.flush();
      } finally {
        await sink.close();
      }
      if (tmp.lengthSync() != f.sizeBytes) {
        throw Exception('檔案大小不符（${f.name}），請重試');
      }
      await tmp.rename(dst.path);
    }
  } finally {
    activeDownloads.remove(model.id);
    client.close();
  }
}

/// Delete a downloaded model. The shared punctuation model is kept —
/// other dedicated models may still need it.
Future<void> deleteModel(DedicatedModel model, String modelsDir) async {
  final dir = Directory(p.join(modelsDir, model.id));
  if (dir.existsSync()) await dir.delete(recursive: true);
}
