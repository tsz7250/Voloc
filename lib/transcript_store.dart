import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// A conversation in the list: file path, display title derived from the
/// file name (or a rename), full text (drives preview / word count / search)
/// and its date (filename timestamp when present, else file mtime).
typedef ConversationEntry = ({
  String path,
  String title,
  String content,
  DateTime modified,
});

/// Per-conversation sidecar data: saved audio duration in seconds (the
/// resume time base for segment tags) and one start time per transcript
/// line (null = untagged line).
typedef TranscriptMeta = ({double audioSeconds, List<double?> starts});

/// File-backed conversation storage: one plain-text file per conversation in
/// the app documents directory. Lines map 1:1 to transcript segments — the
/// recording page edits by line index.
class TranscriptStore {
  Directory? _dir;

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
  /// Returns the file path used. After the directory resolves once, all file
  /// work is synchronous — small text appends are atomic with respect to the
  /// UI event loop, so no write queue is needed.
  Future<String> append(String? path, String text) async {
    path ??= await _createFile();
    final f = File(path);
    final prefix = f.existsSync() && f.lengthSync() > 0 ? '\n' : '';
    f.writeAsStringSync('$prefix$text', mode: FileMode.append);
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
    File(path).createSync();
    return path;
  }

  Future<String> read(String path) => File(path).readAsString();

  /// Synchronous read for opening a conversation (small text files).
  String readSync(String path) => File(path).readAsStringSync();

  /// Sidecar paths: compressed audio (AAC-ADTS, byte-appendable across
  /// sessions) and the JSON meta file. The `.times` extension keeps the
  /// sidecar out of [list] (which only lists .txt).
  static String audioPath(String txtPath) => p.setExtension(txtPath, '.aac');
  static String metaPath(String txtPath) => p.setExtension(txtPath, '.times');

  /// Read the sidecar meta; missing or corrupt file → empty meta.
  TranscriptMeta readMeta(String txtPath) {
    try {
      final f = File(metaPath(txtPath));
      if (!f.existsSync()) return (audioSeconds: 0.0, starts: <double?>[]);
      final map = jsonDecode(f.readAsStringSync()) as Map<String, dynamic>;
      return (
        audioSeconds: (map['audioSeconds'] as num?)?.toDouble() ?? 0.0,
        starts: <double?>[
          for (final v in (map['starts'] as List? ?? const []))
            (v as num?)?.toDouble(),
        ],
      );
    } catch (_) {
      return (audioSeconds: 0.0, starts: <double?>[]);
    }
  }

  void writeMeta(String txtPath,
      {required double audioSeconds, required List<double?> starts}) {
    File(metaPath(txtPath)).writeAsStringSync(jsonEncode({
      'audioSeconds': audioSeconds,
      'starts': starts,
    }));
  }

  /// Append one segment start time (null = untagged line), keeping the
  /// starts list aligned with the txt lines.
  void appendStart(String txtPath, double? start) {
    final meta = readMeta(txtPath);
    writeMeta(txtPath,
        audioSeconds: meta.audioSeconds, starts: [...meta.starts, start]);
  }

  /// Update the saved audio duration (called when a recording session ends).
  void setAudioSeconds(String txtPath, double seconds) {
    final meta = readMeta(txtPath);
    writeMeta(txtPath, audioSeconds: seconds, starts: meta.starts);
  }

  void _deleteSidecar(String path) {
    final f = File(path);
    if (f.existsSync()) f.deleteSync();
  }

  void _renameSidecar(String from, String to) {
    final f = File(from);
    if (f.existsSync()) f.renameSync(to);
  }

  /// Delete a conversation file. Synchronous: deletion is one syscall and
  /// callers refresh the list right after.
  void delete(String path) {
    File(path).deleteSync();
    _deleteSidecar(audioPath(path));
    _deleteSidecar(metaPath(path));
  }

  /// Rename a conversation file. [newTitle] is sanitized to legal filename
  /// characters. Synchronous like [delete]: one syscall, callers refresh the
  /// list right after.
  void rename(String path, String newTitle) {
    final clean = newTitle.replaceAll(RegExp(r'[\\/:*?"<>|]'), '').trim();
    if (clean.isEmpty) throw ArgumentError('名稱不可為空');
    final dir = p.dirname(path);
    var target = p.join(dir, '$clean.txt');
    if (target == path) return;
    var n = 2;
    while (File(target).existsSync()) {
      target = p.join(dir, '$clean-$n.txt');
      n++;
    }
    File(path).renameSync(target);
    _renameSidecar(audioPath(path), audioPath(target));
    _renameSidecar(metaPath(path), metaPath(target));
  }

  /// Replace one line of a conversation file; [text] == null deletes it.
  /// Synchronous so edits are atomic with respect to the async append queue.
  void rewriteLine(String path, int index, String? text) {
    final f = File(path);
    if (!f.existsSync()) {
      if (text != null) f.writeAsStringSync(text);
      return;
    }
    final lines = f.readAsStringSync().split('\n');
    if (index >= lines.length) {
      if (text != null) lines.add(text);
    } else if (text == null) {
      lines.removeAt(index);
    } else {
      lines[index] = text;
    }
    f.writeAsStringSync(lines.join('\n'));
  }

  /// Replace the whole conversation content with [lines]; creates the file
  /// when [path] is null. Returns the path used. Synchronous write like the
  /// other mutations.
  Future<String> saveLines(String? path, List<String> lines) async {
    path ??= await _createFile();
    File(path).writeAsStringSync(lines.join('\n'));
    return path;
  }

  /// All conversations, newest first. Reads are synchronous (small text
  /// files, called on list refreshes) so the whole listing completes in one
  /// event-loop turn.
  Future<List<ConversationEntry>> list() async {
    final dir = await _transcriptsDir();
    final files = dir
        .listSync()
        .whereType<File>()
        .where((f) => f.path.endsWith('.txt'))
        .toList()
      ..sort((a, b) => b.statSync().modified.compareTo(a.statSync().modified));
    final out = <ConversationEntry>[];
    for (final f in files) {
      try {
        out.add((
          path: f.path,
          title: _title(f.path),
          content: f.readAsStringSync(),
          modified: _dateFromName(f.path) ?? f.statSync().modified,
        ));
      } catch (_) {
        // File vanished mid-listing — skip it.
      }
    }
    return out;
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

  DateTime? _dateFromName(String path) {
    final m = RegExp(r'對話_(\d{8})_(\d{6})')
        .firstMatch(p.basenameWithoutExtension(path));
    if (m == null) return null;
    final d = m.group(1)!;
    final t = m.group(2)!;
    return DateTime(
      int.parse(d.substring(0, 4)),
      int.parse(d.substring(4, 6)),
      int.parse(d.substring(6, 8)),
      int.parse(t.substring(0, 2)),
      int.parse(t.substring(2, 4)),
      int.parse(t.substring(4, 6)),
    );
  }
}

/// `MM:SS` (rolls to `H:MM:SS` from one hour) for export time tags.
String formatTimestamp(double seconds) {
  final s = seconds.floor();
  String two(int v) => v.toString().padLeft(2, '0');
  final h = s ~/ 3600;
  final m = (s % 3600) ~/ 60;
  final sec = s % 60;
  return h > 0 ? '$h:${two(m)}:${two(sec)}' : '${two(m)}:${two(sec)}';
}

/// Zip transcript lines with their segment start times; lines without a
/// time stay plain.
String buildTimedText(List<String> lines, List<double?> starts) => [
      for (var i = 0; i < lines.length; i++)
        i < starts.length && starts[i] != null
            ? '[${formatTimestamp(starts[i]!)}] ${lines[i]}'
            : lines[i]
    ].join('\n');
