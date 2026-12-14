import 'package:flutter/material.dart';

import 'package:voloc/l10n/app_localizations.dart';

/// MaterialApp with localization wired to Traditional Chinese — the tests
/// assert on the Traditional Chinese UI strings. [locale] overrides for
/// tests that exercise another UI language.
MaterialApp localizedApp(Widget home, {Locale? locale}) => MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      locale: locale ??
          const Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant'),
      home: home,
    );
