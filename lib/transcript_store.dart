import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// A conversation in the list: file path + display title derived from the
/// file name.
typedef ConversationEntry = ({String path, String title});

/// File-backed conversation storage: one plain-text file per conversation in
/// the app documents directory.
class TranscriptStore {
  Directory? _dir;
  // Writes are serialized so concurrent appends (engine updates racing the
  // stop flow) can't interleave or duplicate a segment.
  Future<void> _queue = Future.value();

  Future<Directory> _transcriptsDir() async {
    final cached = _dir;
    if (cached != null) return cached;
    final base = await getApplicationDocumentsDirectory();
    final dir = Directory(p.join(base.path, 'transcripts'));
    if (!dir.existsSync()) dir.createSync(recursive: true);
    _dir = dir;
    return dir;
  }

  /// Append one paragraph; creates a timestamped file when [path] is null.
  /// Returns the file path used.
  Future<String> append(String? path, String text) {
    final result = _queue.then((_) => _appendNow(path, text));
    _queue = result.then((_) {}, onError: (_) {});
    return result;
  }

  Future<String> _appendNow(String? path, String text) async {
    path ??= await _createFile();
    final f = File(path);
    final prefix = f.existsSync() && f.lengthSync() > 0 ? '\n' : '';
    await f.writeAsString('$prefix$text', mode: FileMode.append);
    return path;
  }

  Future<String> _createFile() async {
    final dir = await _transcriptsDir();
    final now = DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    final stamp = '${now.year}${two(now.month)}${two(now.day)}_'
        '${two(now.hour)}${two(now.minute)}${two(now.second)}';
    final base = p.join(dir.path, '對話_$stamp');
    var path = '$base.txt';
    var n = 2;
    while (File(path).existsSync()) {
      path = '$base-$n.txt';
      n++;
    }
    await File(path).create();
    return path;
  }

  Future<String> read(String path) => File(path).readAsString();

  /// Delete a conversation file. Synchronous: deletion is one syscall and
  /// callers refresh the list right after.
  void delete(String path) => File(path).deleteSync();

  /// All conversations, newest first.
  Future<List<ConversationEntry>> list() async {
    final dir = await _transcriptsDir();
    final files = dir
        .listSync()
        .whereType<File>()
        .where((f) => f.path.endsWith('.txt'))
        .toList()
      ..sort((a, b) => b.statSync().modified.compareTo(a.statSync().modified));
    return [for (final f in files) (path: f.path, title: _title(f.path))];
  }

  String _title(String path) {
    final name = p.basenameWithoutExtension(path);
    final m = RegExp(r'對話_(\d{8})_(\d{6})').firstMatch(name);
    if (m == null) return name;
    final d = m.group(1)!;
    final t = m.group(2)!;
    return '${d.substring(0, 4)}-${d.substring(4, 6)}-${d.substring(6, 8)} '
        '${t.substring(0, 2)}:${t.substring(2, 4)}:${t.substring(4, 6)}';
  }
}
