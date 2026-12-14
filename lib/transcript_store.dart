import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'translation_service.dart' show SubtitleMode, TranslationService;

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

/// Translation sidecar: the session language the translations came from
/// (drives display-script conversion at render time) plus one subtitle
/// translation per transcript line (null = none, raw simplified form for
/// Chinese — display conversion happens per the subtitle script setting).
typedef TranscriptTranslations = ({String? language, List<String?> translations});

/// File-backed conversation storage: one plain-text file per conversation in
/// the app documents directory. Lines map 1:1 to transcript segments — the
/// recording page edits by line index.
class TranscriptStore {
  Directory? _dir;

  /// Content cache keyed by path: (mtime, size, content). [list] reuses the
  /// stored content when a file's stat matches — during recording the home
  /// page reloads many times per second and only the one file being written
  /// to actually changes. Rebuilt on every [list] call so deleted files
  /// drop out.
  final Map<String, (DateTime, int, String)> _contentCache = {};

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
  /// sessions), the JSON meta file and the JSON translation sidecar. The
  /// `.times` / `.trans` extensions keep the sidecars out of [list] (which
  /// only lists .txt).
  static String audioPath(String txtPath) => p.setExtension(txtPath, '.aac');
  static String pcmPath(String txtPath) => p.setExtension(txtPath, '.pcm');
  static String metaPath(String txtPath) => p.setExtension(txtPath, '.times');
  static String transPath(String txtPath) => p.setExtension(txtPath, '.trans');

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

  /// Read the translation sidecar; missing or corrupt file → empty meta.
  TranscriptTranslations readTrans(String txtPath) {
    try {
      final f = File(transPath(txtPath));
      if (!f.existsSync()) {
        return (language: null, translations: <String?>[]);
      }
      final map = jsonDecode(f.readAsStringSync()) as Map<String, dynamic>;
      return (
        language: map['lang'] as String?,
        translations: <String?>[
          for (final v in (map['translations'] as List? ?? const []))
            v == null ? null : v as String,
        ],
      );
    } catch (_) {
      return (language: null, translations: <String?>[]);
    }
  }

  /// Rewrite the whole translation sidecar ([translations] stays aligned
  /// with the txt lines).
  void writeTrans(String txtPath,
      {required String? language, required List<String?> translations}) {
    File(transPath(txtPath)).writeAsStringSync(jsonEncode({
      'lang': language,
      'translations': translations,
    }));
  }

  /// Lines for exporting one conversation per [mode]: `(main lines, extra)`.
  /// Raw translations from the `.trans` sidecar convert per [script]; lines
  /// without a translation fall back to the source line in translation mode.
  Future<(List<String>, List<String?>)> readExportLines(
    String txtPath,
    SubtitleMode mode, {
    String script = 'simplified',
  }) async {
    final lines = File(txtPath)
        .readAsStringSync()
        .split('\n')
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .toList();
    if (mode == SubtitleMode.source) {
      return (lines, const <String?>[]);
    }
    final trans = readTrans(txtPath);
    final subs = <String?>[];
    for (var i = 0; i < lines.length; i++) {
      final t = i < trans.translations.length ? trans.translations[i] : null;
      if (t == null || t.isEmpty) {
        subs.add(null);
      } else {
        subs.add(await TranslationService.displayTranslation(
          t,
          language: trans.language ?? '',
          script: script,
        ));
      }
    }
    if (mode == SubtitleMode.translation) {
      return (
        [for (var i = 0; i < lines.length; i++) subs[i] ?? lines[i]],
        const <String?>[],
      );
    }
    return (lines, subs);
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
    _deleteSidecar(pcmPath(path));
    _deleteSidecar(metaPath(path));
    _deleteSidecar(transPath(path));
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
    _renameSidecar(pcmPath(path), pcmPath(target));
    _renameSidecar(metaPath(path), metaPath(target));
    _renameSidecar(transPath(path), transPath(target));
  }

  /// Replace the whole conversation content with [lines]; creates the file
  /// when [path] is null. Returns the path used. Synchronous write like the
  /// other mutations.
  Future<String> saveLines(String? path, List<String> lines) async {
    path ??= await _createFile();
    final pending = File('$path.tmp');
    try {
      pending.writeAsStringSync(lines.join('\n'), flush: true);
      pending.renameSync(path);
    } catch (_) {
      if (pending.existsSync()) pending.deleteSync();
      rethrow;
    }
    return path;
  }

  /// All conversations, newest first. Reads are synchronous (small text
  /// files, called on list refreshes) so the whole listing completes in one
  /// event-loop turn; unchanged files reuse cached content (see
  /// [_contentCache]).
  Future<List<ConversationEntry>> list() async {
    final dir = await _transcriptsDir();
    final stamped = <(File, FileStat)>[];
    for (final f in dir
        .listSync()
        .whereType<File>()
        .where((f) => f.path.endsWith('.txt'))) {
      try {
        stamped.add((f, f.statSync()));
      } catch (_) {
        // File vanished mid-listing — skip it.
      }
    }
    stamped.sort((a, b) => b.$2.modified.compareTo(a.$2.modified));
    final out = <ConversationEntry>[];
    final fresh = <String, (DateTime, int, String)>{};
    for (final (f, stat) in stamped) {
      try {
        final cached = _contentCache[f.path];
        final String content;
        if (cached != null &&
            cached.$1 == stat.modified &&
            cached.$2 == stat.size) {
          content = cached.$3;
        } else {
          content = f.readAsStringSync();
        }
        fresh[f.path] = (stat.modified, stat.size, content);
        out.add((
          path: f.path,
          title: _title(f.path),
          content: content,
          modified: _dateFromName(f.path) ?? stat.modified,
        ));
      } catch (_) {
        // File vanished mid-listing — skip it.
      }
    }
    _contentCache
      ..clear()
      ..addAll(fresh);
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
/// time stay plain. [extra] adds a continuation line under each entry,
/// indented to align under the text (bilingual exports).
String buildTimedText(List<String> lines, List<double?> starts,
    {List<String?>? extra}) {
  final out = <String>[];
  for (var i = 0; i < lines.length; i++) {
    final tagged = i < starts.length && starts[i] != null;
    final tag = tagged ? '[${formatTimestamp(starts[i]!)}] ' : '';
    out.add('$tag${lines[i]}');
    final continuation = extra == null ||
            i >= extra.length ||
            extra[i] == null ||
            extra[i]!.isEmpty
        ? null
        : extra[i]!;
    if (continuation != null) {
      out.add('${' ' * tag.length}$continuation');
    }
  }
  return out.join('\n');
}
