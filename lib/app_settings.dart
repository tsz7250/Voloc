import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'remote_asr.dart' show RemoteConfig;
import 'translation_service.dart' show SubtitleMode;

/// App-level settings: appearance (theme/locale), subtitle display, and
/// LAN remote-PC config. Persisted via shared_preferences.
class AppSettings extends ChangeNotifier {
  static const _prefThemeMode = 'app.themeMode';
  static const _prefLocale = 'app.locale';
  static const _prefSubtitleMode = 'app.subtitle.mode';
  static const _prefReadingMode = 'app.reading.mode';
  static const _prefChineseScript = 'app.chinese.script';
  static const _legacyPrefSubtitleScript = 'app.subtitle.script';
  static const _legacyPrefDefaultScript = 'asr.default.script';
  static const _prefRemoteEnabled = 'app.remote.enabled';
  static const _prefRemoteHost = 'app.remote.host';
  static const _prefRemotePort = 'app.remote.port';
  static const _prefRemoteToken = 'app.remote.token';

  ThemeMode themeMode = ThemeMode.system;
  // 'system' | 'zhHant' | 'zhHans' | 'en'.
  String localeCode = 'system';

  /// Live subtitle display mode while recording (remember-last).
  SubtitleMode subtitleMode = SubtitleMode.bilingual;

  /// Display mode of the reading view for finished conversations
  /// (remember-last; independent of [subtitleMode]).
  SubtitleMode readingMode = SubtitleMode.bilingual;

  /// Unified Chinese output script for transcripts, subtitle translations,
  /// and exports: 'simplified' | 'traditional'.
  String chineseScript = 'simplified';

  /// 區網電腦（遠端精修/翻譯/串流）— 空字串 = 未設定；enabled 記住新增對話頁選擇。
  bool remoteEnabled = false;
  String remoteHost = '';
  int remotePort = 8766;
  String remoteToken = '';

  RemoteConfig get remoteConfig => RemoteConfig(
      enabled: remoteEnabled,
      host: remoteHost,
      port: remotePort,
      token: remoteToken);

  /// null = follow the system locale.
  Locale? get locale {
    switch (localeCode) {
      case 'zhHant':
        return const Locale.fromSubtags(
            languageCode: 'zh', scriptCode: 'Hant');
      case 'zhHans':
        return const Locale.fromSubtags(
            languageCode: 'zh', scriptCode: 'Hans');
      case 'en':
        return const Locale('en');
    }
    return null;
  }

  Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    final tm = prefs.getString(_prefThemeMode);
    if (tm == 'light') themeMode = ThemeMode.light;
    if (tm == 'dark') themeMode = ThemeMode.dark;
    final lc = prefs.getString(_prefLocale);
    if (lc != null && const ['system', 'zhHant', 'zhHans', 'en'].contains(lc)) {
      localeCode = lc;
    }
    for (final entry in [
      (prefs.getString(_prefSubtitleMode), (SubtitleMode m) => subtitleMode = m),
      (prefs.getString(_prefReadingMode), (SubtitleMode m) => readingMode = m),
    ]) {
      final (raw, set) = entry;
      if (raw == null) continue;
      try {
        set(SubtitleMode.values.byName(raw));
      } catch (_) {
        // Unknown stored value — keep the default.
      }
    }
    final cs = prefs.getString(_prefChineseScript);
    if (cs == 'traditional' || cs == 'simplified') {
      chineseScript = cs!;
    } else {
      // Migrate from legacy per-feature script prefs: keep traditional if
      // either transcript or subtitle was set to traditional.
      final oldSub = prefs.getString(_legacyPrefSubtitleScript);
      final oldDef = prefs.getString(_legacyPrefDefaultScript);
      if (oldSub == 'traditional' || oldDef == 'traditional') {
        chineseScript = 'traditional';
      } else if (oldSub == 'simplified' || oldDef == 'simplified') {
        chineseScript = 'simplified';
      }
    }
    remoteHost = prefs.getString(_prefRemoteHost) ?? '';
    remotePort = prefs.getInt(_prefRemotePort) ?? 8766;
    remoteToken = prefs.getString(_prefRemoteToken) ?? '';
    final re = prefs.getBool(_prefRemoteEnabled);
    remoteEnabled = re ?? (remoteHost.isNotEmpty && remoteToken.isNotEmpty);
  }

  /// 一次寫齊 — 只 notify 一次。
  Future<void> setRemoteConfig(RemoteConfig cfg) async {
    remoteEnabled = cfg.enabled;
    remoteHost = cfg.host;
    remotePort = cfg.port;
    remoteToken = cfg.token;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_prefRemoteEnabled, cfg.enabled);
    await prefs.setString(_prefRemoteHost, cfg.host);
    await prefs.setInt(_prefRemotePort, cfg.port);
    await prefs.setString(_prefRemoteToken, cfg.token);
  }

  Future<void> setRemoteEnabled(bool value) async {
    if (remoteEnabled == value) return;
    remoteEnabled = value;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_prefRemoteEnabled, value);
  }

  Future<void> setSubtitleMode(SubtitleMode mode) =>
      _set(_prefSubtitleMode, mode.name, () => subtitleMode = mode);

  Future<void> setReadingMode(SubtitleMode mode) =>
      _set(_prefReadingMode, mode.name, () => readingMode = mode);

  Future<void> setChineseScript(String script) =>
      _set(_prefChineseScript, script, () => chineseScript = script);

  Future<void> _set(String key, String value, void Function() apply) async {
    apply();
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(key, value);
  }

  Future<void> setThemeMode(ThemeMode mode) async {
    themeMode = mode;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
        _prefThemeMode, switch (mode) {
          ThemeMode.light => 'light',
          ThemeMode.dark => 'dark',
          _ => 'system',
        });
  }

  Future<void> setLocaleCode(String code) async {
    localeCode = code;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefLocale, code);
  }
}

/// App-lifetime settings instance shared by main.dart and the settings page.
final AppSettings kSettings = AppSettings();
