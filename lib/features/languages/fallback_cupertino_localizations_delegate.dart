import 'package:flutter/cupertino.dart';

import 'package:flutter_localizations/flutter_localizations.dart';

import 'package:fluffychat/features/languages/locale_provider.dart';

/// Flutter's English widget strings for an app translation Flutter has no
/// Cupertino strings for, so the app can show its own text in that language.
class FallbackCupertinoLocalizationsDelegate
    extends LocalizationsDelegate<CupertinoLocalizations> {
  const FallbackCupertinoLocalizationsDelegate();

  @override
  bool isSupported(Locale locale) =>
      !GlobalCupertinoLocalizations.delegate.isSupported(locale);

  @override
  Future<CupertinoLocalizations> load(Locale locale) =>
      GlobalCupertinoLocalizations.delegate.load(LocaleProvider.fallbackLocale);

  @override
  bool shouldReload(FallbackCupertinoLocalizationsDelegate old) => false;
}
