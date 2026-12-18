import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';

import 'package:fluffychat/features/languages/intl_locale_data_fallback.dart';
import 'package:fluffychat/l10n/l10n.dart';

void main() {
  final date = DateTime(2026, 12, 8);

  setUpAll(IntlLocaleDataFallback.register);

  test('every app translation can format dates and numbers', () {
    final languages = L10n.supportedLocales.map((l) => l.languageCode).toSet();
    for (final language in languages) {
      expect(
        () => [
          DateFormat.yMMMd(language).format(date),
          DateFormat('HH:mm', language).format(date),
          NumberFormat.decimalPattern(language).format(1234),
          NumberFormat.compact(locale: language).format(1234),
        ],
        returnsNormally,
        reason: language,
      );
    }
  });

  test('a language intl has no data for formats like English', () {
    expect(DateFormat.yMMMd('ha').format(date), 'Dec 8, 2026');
    expect(NumberFormat.decimalPattern('ha').format(1234), '1,234');
    expect(
      NumberFormat.compact(locale: 'yue').format(1234),
      NumberFormat.compact(locale: 'en').format(1234),
    );
  });

  test('a language intl has data for keeps its own formats', () {
    expect(DateFormat.MMMM('es').format(date), 'diciembre');
    expect(NumberFormat.decimalPattern('de').format(1234), '1.234');
  });
}
