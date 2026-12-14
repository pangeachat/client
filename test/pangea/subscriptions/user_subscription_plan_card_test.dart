import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/settings/settings_subscription/user_subscription_plan_card.dart';

Widget _wrap(Widget child) => MaterialApp(
  localizationsDelegates: L10n.localizationsDelegates,
  supportedLocales: L10n.supportedLocales,
  locale: const Locale('en'),
  home: Scaffold(body: child),
);

void main() {
  testWidgets('a discount strikes through the full price', (tester) async {
    await tester.pumpWidget(
      _wrap(
        const UserSubscriptionPlanCard(
          subscriptionTitle: 'Monthly',
          priceDisplay: r'$4.99',
          struckPriceDisplay: r'$9.99',
        ),
      ),
    );
    await tester.pumpAndSettle();
    final struck = tester.widget<Text>(find.text(r'$9.99'));
    expect(struck.style?.decoration, TextDecoration.lineThrough);
    expect(struck.semanticsLabel, r'Full price $9.99');
    expect(find.text(r'$4.99'), findsOneWidget);
  });

  testWidgets('no struck price without a discount', (tester) async {
    await tester.pumpWidget(
      _wrap(
        const UserSubscriptionPlanCard(
          subscriptionTitle: 'Monthly',
          priceDisplay: r'$9.99',
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text(r'$9.99'), findsOneWidget);
    expect(
      tester.widget<Text>(find.text(r'$9.99')).style?.decoration,
      isNot(TextDecoration.lineThrough),
    );
  });

  testWidgets('the manage button takes its label', (tester) async {
    await tester.pumpWidget(
      _wrap(
        UserSubscriptionPlanCard(
          subscriptionTitle: 'Monthly',
          showManage: true,
          canManageNotifier: ValueNotifier(true),
          manageLabel: 'Add a card',
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Add a card'), findsOneWidget);
    expect(find.text('Change'), findsNothing);
  });

  testWidgets('a failed renewal line shows as an error', (tester) async {
    await tester.pumpWidget(
      _wrap(
        const UserSubscriptionPlanCard(
          subscriptionTitle: 'Monthly',
          paymentPeriodDescription: 'Payment failed',
          paymentPeriodIsError: true,
        ),
      ),
    );
    await tester.pumpAndSettle();
    final context = tester.element(find.text('Payment failed'));
    expect(
      tester.widget<Text>(find.text('Payment failed')).style?.color,
      Theme.of(context).colorScheme.error,
    );
  });
}
