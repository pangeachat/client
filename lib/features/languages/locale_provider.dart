import 'package:flutter/material.dart';

import 'package:fluffychat/l10n/l10n.dart';

class LocaleProvider extends ChangeNotifier {
  /// What the UI, and Flutter's widget strings and formats, fall back to.
  static const Locale fallbackLocale = Locale('en');

  Locale? _locale;

  Locale? get locale => _locale;

  void setLocale(String? value) {
    _locale = localeFromLangCode(value);
    notifyListeners();
  }

  /// The translation Flutter should render [value] — a CMS language code — in,
  /// or null when no translation matches it and the UI falls back to English.
  static Locale? localeFromLangCode(String? value) {
    if (value == null || value.isEmpty) return null;

    // Language codes come from the CMS as BCP-47 with '-' (e.g. `es-MX`,
    // `zh-TW`). The app UI is translated by language (and, for Chinese, by
    // script) — not by region — so resolve to the language and drop the
    // region, which Flutter then matches against the base translation. The
    // previous code split on '_' only, so a hyphenated code became a malformed
    // `Locale('es-MX')` that matched nothing and fell back to English.
    final parts = value.replaceAll('_', '-').split('-');
    final lang = parts.first.toLowerCase();
    if (!L10n.delegate.isSupported(Locale(lang))) return null;

    final suffix = parts.length > 1 ? parts[1].toLowerCase() : null;
    // Traditional Chinese ships as its own translation (`intl_zh_Hant`); map
    // its script/region codes to it. Simplified and every other variant use
    // the base language.
    if (lang == 'zh' &&
        suffix != null &&
        const {'hant', 'tw', 'hk', 'mo'}.contains(suffix)) {
      return const Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant');
    }
    return Locale(lang);
  }
}
