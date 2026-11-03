import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// App-level appearance settings: theme mode and UI language. Persisted via
/// shared_preferences; listened to by MaterialApp in main.dart.
class AppSettings extends ChangeNotifier {
  static const _prefThemeMode = 'app.themeMode';
  static const _prefLocale = 'app.locale';

  ThemeMode themeMode = ThemeMode.system;
  // 'system' | 'zhHant' | 'zhHans' | 'en'.
  String localeCode = 'system';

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
