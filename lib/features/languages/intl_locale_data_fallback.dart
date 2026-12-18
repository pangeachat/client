import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:intl/date_symbol_data_custom.dart';
import 'package:intl/date_symbols.dart';
import 'package:intl/intl.dart';
import 'package:intl/number_symbols_data.dart';

import 'package:fluffychat/features/languages/locale_provider.dart';
import 'package:fluffychat/l10n/l10n.dart';

/// Gives every app translation date and number formats, so formatting in a
/// translated language intl has no data for (Hausa, Cantonese, ...) uses
/// English conventions instead of throwing.
class IntlLocaleDataFallback {
  static Future<void> register() async {
    // Loading Flutter's own localizations loads its date data, which must be
    // in place before checking which languages lack it.
    await GlobalMaterialLocalizations.delegate.load(
      LocaleProvider.fallbackLocale,
    );
    final fallback = LocaleProvider.fallbackLocale.languageCode;
    final languages = L10n.supportedLocales.map((l) => l.languageCode).toSet();
    for (final language in languages) {
      if (!DateFormat.localeExists(language)) _registerDates(language);
      if (!NumberFormat.localeExists(language)) {
        numberFormatSymbols[language] = numberFormatSymbols[fallback]!;
        compactNumberSymbols[language] = compactNumberSymbols[fallback]!;
      }
    }
  }

  static void _registerDates(String language) {
    final symbols = DateSymbols.deserializeFromMap(
      en_USSymbols.serializeToMap()..['NAME'] = language,
    );
    initializeDateFormattingCustom(
      locale: language,
      symbols: symbols,
      patterns: en_USPatterns,
    );
  }
}
