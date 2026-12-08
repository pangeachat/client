import 'package:flutter/material.dart';

import 'package:flutter_localizations/flutter_localizations.dart';

import 'package:fluffychat/features/languages/locale_provider.dart';

/// Flutter's English widget strings for an app translation Flutter has no
/// Material strings for, so the app can show its own text in that language.
class FallbackMaterialLocalizationsDelegate
    extends LocalizationsDelegate<MaterialLocalizations> {
  const FallbackMaterialLocalizationsDelegate();

  @override
  bool isSupported(Locale locale) =>
      !GlobalMaterialLocalizations.delegate.isSupported(locale);

  @override
  Future<MaterialLocalizations> load(Locale locale) =>
      GlobalMaterialLocalizations.delegate.load(LocaleProvider.fallbackLocale);

  @override
  bool shouldReload(FallbackMaterialLocalizationsDelegate old) => false;
}
