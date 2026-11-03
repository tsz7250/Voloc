import 'package:flutter/material.dart';

import 'package:voloc/l10n/app_localizations.dart';

/// MaterialApp with localization wired to Traditional Chinese — the tests
/// assert on the Traditional Chinese UI strings.
MaterialApp localizedApp(Widget home) => MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      locale: const Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant'),
      home: home,
    );
