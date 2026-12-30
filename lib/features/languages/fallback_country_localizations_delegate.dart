import 'package:flutter/widgets.dart';

import 'package:country_picker/country_picker.dart';

import 'package:fluffychat/features/languages/locale_provider.dart';

/// English country names for an app translation country_picker has no names
/// for, matching the English names the picker already shows without them.
class FallbackCountryLocalizationsDelegate
    extends LocalizationsDelegate<CountryLocalizations> {
  const FallbackCountryLocalizationsDelegate();

  @override
  bool isSupported(Locale locale) =>
      !CountryLocalizations.delegate.isSupported(locale);

  @override
  Future<CountryLocalizations> load(Locale locale) =>
      CountryLocalizations.delegate.load(LocaleProvider.fallbackLocale);

  @override
  bool shouldReload(FallbackCountryLocalizationsDelegate old) => false;
}
