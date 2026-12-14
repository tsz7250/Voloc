import 'dart:async';

import 'package:flutter_open_chinese_convert/flutter_open_chinese_convert.dart';
import 'package:google_mlkit_translation/google_mlkit_translation.dart';

import 'remote_asr.dart';

/// How a transcript line displays its on-device translation.
enum SubtitleMode {
  /// Source text only — the translation engine stays idle.
  source,

  /// Source text with the translation underneath.
  bilingual,

  /// Translation only; switch to another mode to see the source.
  translation,
}

/// On-device subtitle translation (ML Kit, offline language packs).
///
/// zh/yue conversations subtitle into English; en conversations into
/// Chinese — ML Kit's only Chinese variant is simplified, so a traditional
/// display script converts at render time via OpenCC (see
/// [displayTranslation]). Both language packs (en + zh) are downloaded
/// once through [ensurePacks]; `translateText` also downloads on demand
/// natively, so a failed pack download only costs latency, not errors.
///
/// One [OnDeviceTranslator] per direction, reused across calls; calls are
/// serialized through an in-Dart FIFO queue — ML Kit translators are
/// single-flight per instance and the plugin gives no queueing contract.
class TranslationService {
  OnDeviceTranslator? _translator;
  String _pair = '';
  Future<void> _chain = Future.value();
  int _inFlight = 0;
  bool _ensuringPacks = false;
  bool _packsReady = false;

  /// PC 遠端翻譯 — 設定好且連線健康時優先；離線/失敗退 ML Kit。
  /// [onRemoteFallback] 由 AsrService 接去一次性提示。
  RemoteClient? _remote;
  RemoteConfig _remoteCfg = const RemoteConfig();
  final List<String> _context = [];
  void Function(RemoteFallbackKind kind)? onRemoteFallback;

  /// 設定/變更遠端翻譯引擎（空 host = 停用）。
  void configureRemote(RemoteConfig cfg) {
    if (_remoteCfg == cfg) return;
    _remoteCfg = cfg;
    _context.clear();
    if (!cfg.isActive) {
      _remote?.dispose();
      _remote = null;
      return;
    }
    if (_remote == null) {
      _remote = RemoteClient(config: cfg,
          onDown: () => onRemoteFallback?.call(RemoteFallbackKind.translate));
    } else {
      _remote!.configure(cfg);
    }
  }

  /// True while [ensurePacks] is downloading — UI shows the progress hint.
  bool get ensuringPacks => _ensuringPacks;

  /// True once [ensurePacks] has succeeded this app run — callers skip the
  /// download UI afterwards.
  bool get packsReady => _packsReady;

  /// ML Kit tag for a transcript language ('yue' rides the zh pack —
  /// written Cantonese is ordinary Chinese text to the translator).
  static String sourceTag(String language) => language == 'yue' ? 'zh' : language;

  /// The other subtitle language: zh/yue → en, en → zh.
  static String targetFor(String language) => language == 'en' ? 'zh' : 'en';

  /// True when this session's subtitles render in Chinese.
  static bool targetsChinese(String language) => targetFor(language) == 'zh';

  /// Download both language packs (one-time, ~30MB each). Instant when
  /// already on disk. Throws on failure — callers own the error UI.
  Future<void> ensurePacks() async {
    if (_ensuringPacks) return _pendingEnsure;
    final manager = OnDeviceTranslatorModelManager();
    _ensuringPacks = true;
    final done = Completer<void>();
    // The completer's error must not surface as an unhandled zone error
    // when no concurrent caller awaits it — .ignore() marks it handled
    // while concurrent awaiters still receive the failure.
    _pendingEnsure = done.future..ignore();
    try {
      for (final tag in const ['en', 'zh']) {
        // downloadModel reports true when already downloaded — no separate
        // check round-trip needed.
        await manager.downloadModel(tag, isWifiRequired: false);
      }
      _packsReady = true;
      done.complete();
    } catch (e) {
      done.completeError(e);
      rethrow;
    } finally {
      _ensuringPacks = false;
    }
  }

  Future<void> _pendingEnsure = Future.value();

  /// Translate [text] (in transcript [language]) into the subtitle
  /// language. Fails soft — returns '' when the native side errors
  /// (missing pack offline), so captions degrade to no-op.
  Future<String> translate(String text, String language) {
    if (text.isEmpty) return Future.value('');
    final source = sourceTag(language);
    final target = targetFor(language);
    final pair = '$source>$target';
    // Chain onto the FIFO; every queued call re-checks the pair so a
    // session language switch reopens the translator between items.
    var out = '';
    _inFlight++;
    _chain = _chain.then((_) async {
      try {
        final remoteOut = await _translateRemote(text, source, target);
        out = remoteOut ?? await _translateNow(text, pair, source, target);
      } finally {
        _inFlight--;
      }
    });
    return _chain.then((_) => out);
  }

  /// PC 遠端翻譯 — null 表示不可用/失敗（呼叫端退 ML Kit）。
  /// 成功時把譯文推進 context（保留最近 2 段）帶給下一段。
  Future<String?> _translateRemote(
      String text, String source, String target) async {
    final remote = _remote;
    if (remote == null) return null;
    try {
      final out = await remote.translate(
          text, source, target, List.of(_context));
      if (out == null || out.isEmpty) return null;
      _context.add(out);
      if (_context.length > 2) _context.removeAt(0);
      return out;
    } catch (_) {
      return null;
    }
  }

  Future<String> _translateNow(
      String text, String pair, String source, String target) async {
    if (_pair != pair) {
      await _translator?.close();
      _translator = OnDeviceTranslator(
        sourceLanguage: BCP47Code.fromRawValue(source)!,
        targetLanguage: BCP47Code.fromRawValue(target)!,
      );
      _pair = pair;
    }
    try {
      return await _translator!.translateText(text);
    } catch (_) {
      return '';
    }
  }

  /// Resolves when every translation queued so far has run — backfill
  /// callers drain through this before persisting.
  Future<void> get drained =>
      _inFlight == 0 ? Future.value() : _chain.then((_) {});

  /// Display form of a translation: Chinese subtitles convert to
  /// traditional through OpenCC when [script] says so; anything else (and
  /// any conversion failure) passes through unchanged.
  static Future<String> displayTranslation(
    String translation, {
    required String language,
    required String script,
  }) async {
    if (translation.isEmpty ||
        !targetsChinese(language) ||
        script != 'traditional') {
      return translation;
    }
    try {
      return await ChineseConverter.convert(translation, S2T());
    } catch (_) {
      return translation;
    }
  }

  void dispose() {
    _translator?.close();
    _translator = null;
    _remote?.dispose();
    _remote = null;
    _pair = '';
  }
}

/// App-lifetime instance shared by the engine, the recording page and the
/// reading view. Tests inject fakes through AsrService instead.
final TranslationService kTranslation = TranslationService();
