import 'package:flutter/widgets.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';

import 'package:fluffychat/features/analytics/xp_values.dart';
import 'package:fluffychat/features/languages/intl_locale_data_fallback.dart';
import 'package:fluffychat/l10n/l10n.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(IntlLocaleDataFallback.register);

  // Every translation takes the star's XP from the table, so none can keep an
  // old number of its own (.github#1127).
  test('the Can-Do tooltip states the given XP in every language', () async {
    for (final Locale locale in L10n.supportedLocales) {
      final l10n = await L10n.delegate.load(locale);
      for (final xp in [kXpPerStar, 7654]) {
        expect(
          l10n.canDoAnalyticsTooltipBody('Can-Do', xp),
          contains(NumberFormat.decimalPattern(l10n.localeName).format(xp)),
          reason: '$locale',
        );
      }
    }
  });
}
