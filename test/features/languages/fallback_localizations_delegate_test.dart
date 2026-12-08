import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import 'package:country_picker/country_picker.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/widgets/fluffy_chat_app.dart';

void main() {
  Future<BuildContext> pumpApp(WidgetTester tester, Locale locale) async {
    late BuildContext captured;
    // The translation is a deferred library; load it outside fake time.
    await tester.runAsync(() => L10n.delegate.load(locale));
    await tester.pumpWidget(
      MaterialApp(
        locale: locale,
        localizationsDelegates: FluffyChatApp.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: Builder(
          builder: (context) {
            captured = context;
            return const SizedBox();
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    return captured;
  }

  testWidgets('Hausa shows the app in Hausa with English widget strings', (
    tester,
  ) async {
    final context = await pumpApp(tester, const Locale('ha'));
    expect(L10n.of(context).localeName, 'ha');
    expect(MaterialLocalizations.of(context).okButtonLabel, 'OK');
    expect(CupertinoLocalizations.of(context).todayLabel, 'Today');
    expect(
      CountryLocalizations.of(context)?.countryName(countryCode: 'NG'),
      'Nigeria',
    );
  });

  testWidgets('a language Flutter covers keeps its own widget strings', (
    tester,
  ) async {
    final context = await pumpApp(tester, const Locale('es'));
    expect(L10n.of(context).localeName, 'es');
    expect(MaterialLocalizations.of(context).cancelButtonLabel, 'Cancelar');
  });
}
