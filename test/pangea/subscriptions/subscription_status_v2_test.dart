import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/features/subscription/enums/manage_account_kind_enum.dart';
import 'package:fluffychat/features/subscription/enums/subscription_access_level_enum.dart';
import 'package:fluffychat/features/subscription/enums/subscription_type_enum.dart';
import 'package:fluffychat/features/subscription/repo_v2/products_response.dart';
import 'package:fluffychat/features/subscription/repo_v2/subscription_status_response.dart';
import 'package:fluffychat/l10n/l10n_en.dart';
import 'package:fluffychat/pangea/common/utils/date_formatter.dart';

/// Real-shaped `/subscription/status` fixtures matching choreo
/// `SubscriptionStatusResponseResponse` (status_v2_schema.py). JSON keys mirror the
/// Pydantic field names verbatim: snake_case for `access_level`,
/// `ends_at`, `cancel_at_period_end`, `manage_action`,
/// `trial_*`; camelCase for `entitlementRef`, `sourceSubscriptionId`, `planId`.
void main() {
  Map<String, dynamic> fullActivePaid() => {
    "access_level": "full",
    "winning": {
      "type": "paid",
      "status": "active",
      "ends_at": "2026-08-13T00:00:00+00:00",
      "paid_through_at": "2026-08-13T00:00:00+00:00",
      "grace_ends_at": null,
      "cancel_at_period_end": false,
      "provider": "stripe",
      "planId": "month",
    },
    "billing_issue": null,
    "entitlements": [
      {
        "entitlementRef": "ent_123",
        "type": "paid",
        "provider": "stripe",
        "sourceSubscriptionId": "sub_abc",
        "cancelable": true,
        "status": "active",
        "ends_at": "2026-08-13T00:00:00+00:00",
        "manage_action": {"kind": "portal", "entitlementRef": "ent_123"},
        "planId": "month",
      },
    ],
    "manage_eligible": true,
    "trial_eligible": false,
    "trial_claimed": false,
    "trial_ends_at": null,
  };

  group('SubscriptionStatusResponse.fromJson', () {
    test('full active paid with planId', () {
      final status = SubscriptionStatusResponse.fromJson(fullActivePaid());
      expect(status.accessLevel, SubscriptionAccessLevel.full);
      expect(status.manageEligible, true);

      final winning = status.winning!;
      expect(winning.type, SubscriptionType.paid);
      expect(winning.status, "active");
      expect(winning.planId, "month");
      expect(winning.provider, "stripe");
      expect(winning.cancelAtPeriodEnd, false);
      expect(winning.endsAt, DateTime.utc(2026, 8, 13));

      expect(status.entitlements.length, 1);
      final ent = status.entitlements.single;
      expect(ent.entitlementRef, "ent_123");
      expect(ent.cancelable, true);
      expect(ent.sourceSubscriptionId, "sub_abc");
      expect(ent.manageAction!.kind, ManageActionKind.portal);
      expect(ent.manageAction!.entitlementRef, "ent_123");
      expect(ent.planId, "month");
    });

    test('none (no access, trial-eligible)', () {
      final status = SubscriptionStatusResponse.fromJson({
        "access_level": "none",
        "winning": null,
        "billing_issue": null,
        "entitlements": <dynamic>[],
        "manage_eligible": false,
        "trial_eligible": true,
        "trial_claimed": false,
        "trial_ends_at": null,
      });
      expect(status.accessLevel, SubscriptionAccessLevel.none);
      expect(status.winning, isNull);
      expect(status.entitlements, isEmpty);
      expect(status.trialEligible, true);
    });

    test('cancel_at_period_end set on the winning sub', () {
      final json = fullActivePaid();
      (json["winning"] as Map)["cancel_at_period_end"] = true;
      final status = SubscriptionStatusResponse.fromJson(json);
      expect(status.winning!.cancelAtPeriodEnd, true);
      expect(status.winning!.endsAt, DateTime.utc(2026, 8, 13));
    });

    test('billing issue (past_due) with update_payment action', () {
      final json = fullActivePaid();
      (json["winning"] as Map)["status"] = "past_due";
      json["billing_issue"] = {
        "present": true,
        "reason": "past_due",
        "action": {"kind": "update_payment", "entitlementRef": "ent_123"},
      };
      final status = SubscriptionStatusResponse.fromJson(json);
      expect(status.billingIssue!.present, true);
      expect(status.billingIssue!.reason, "past_due");
      expect(status.billingIssue!.action!.kind, "update_payment");
      expect(status.billingIssue!.action!.entitlementRef, "ent_123");
    });

    test('comp (promotional, not cancelable)', () {
      final status = SubscriptionStatusResponse.fromJson({
        "access_level": "full",
        "winning": {
          "type": "comp",
          "status": "active",
          "ends_at": "2026-12-31T00:00:00+00:00",
          "cancel_at_period_end": false,
          "provider": "manual",
        },
        "entitlements": [
          {
            "entitlementRef": "ent_comp",
            "type": "comp",
            "provider": "manual",
            "cancelable": false,
            "status": "active",
          },
        ],
        "manage_eligible": false,
        "trial_eligible": false,
        "trial_claimed": false,
      });
      expect(status.winning!.type, SubscriptionType.comp);
      expect(status.entitlements.single.cancelable, false);
      // A comp's sourceSubscriptionId is suppressed server-side.
      expect(status.entitlements.single.sourceSubscriptionId, isNull);
    });

    test('seat (group-managed, not cancelable)', () {
      final status = SubscriptionStatusResponse.fromJson({
        "access_level": "full",
        "winning": {
          "type": "seat",
          "status": "active",
          "ends_at": "2026-09-01T00:00:00+00:00",
          "cancel_at_period_end": false,
          "provider": "stripe",
        },
        "entitlements": [
          {
            "entitlementRef": "ent_seat",
            "type": "seat",
            "provider": "stripe",
            "cancelable": false,
            "status": "active",
          },
        ],
        "manage_eligible": false,
      });
      expect(status.winning!.type, SubscriptionType.seat);
      expect(status.entitlements.single.cancelable, false);
    });

    test('trial active', () {
      final status = SubscriptionStatusResponse.fromJson({
        "access_level": "full",
        "winning": {
          "type": "trial",
          "status": "active",
          "ends_at": "2026-07-20T00:00:00+00:00",
          "cancel_at_period_end": false,
          "provider": "manual",
          "planId": null,
        },
        "entitlements": <dynamic>[],
        "manage_eligible": false,
        "trial_eligible": false,
        "trial_claimed": true,
        "trial_ends_at": "2026-07-20T00:00:00+00:00",
      });
      expect(status.winning!.type, SubscriptionType.trial);
      expect(status.winning!.planId, isNull);
      expect(status.trialClaimed, true);
      expect(status.trialEndsAt, DateTime.utc(2026, 7, 20));
    });

    test('tolerates missing optional keys and bad dates', () {
      final status = SubscriptionStatusResponse.fromJson({
        "access_level": "full",
        "winning": {
          "type": "paid",
          "status": "active",
          "ends_at": "not-a-date",
        },
      });
      expect(status.winning!.endsAt, isNull);
      expect(status.winning!.cancelAtPeriodEnd, false);
      expect(status.entitlements, isEmpty);
      expect(status.manageEligible, false);
    });

    test('ignores a legacy entitlement_source field during rollout', () {
      // The client no longer reads the retired `entitlement_source` field; the
      // server still sends it (always "cms"), so it must still parse.
      final status = SubscriptionStatusResponse.fromJson({
        ...fullActivePaid(),
        "entitlement_source": "cms",
      });
      expect(status.accessLevel, SubscriptionAccessLevel.full);
      expect(status.winning!.planId, "month");
      expect(status.toJson().containsKey('entitlement_source'), isFalse);
    });

    test('reads plan_id fallback when backend uses snake_case', () {
      final status = SubscriptionStatusResponse.fromJson({
        "access_level": "full",
        "winning": {"type": "paid", "status": "active", "plan_id": "year"},
      });
      expect(status.winning!.planId, "year");
    });

    test(
      'reads winning.entitlementRef (camelCase and snake_case fallback)',
      () {
        final camel = SubscriptionStatusResponse.fromJson({
          "access_level": "full",
          "winning": {
            "type": "paid",
            "status": "active",
            "entitlementRef": "ent_win",
          },
        });
        expect(camel.winning!.entitlementRef, "ent_win");

        final snake = SubscriptionStatusResponse.fromJson({
          "access_level": "full",
          "winning": {
            "type": "paid",
            "status": "active",
            "entitlement_ref": "ent_win",
          },
        });
        expect(snake.winning!.entitlementRef, "ent_win");
      },
    );
  });

  group('a paid plan bought during the free trial (#10177)', () {
    final trialEnd = DateTime.now().toUtc().add(const Duration(days: 5));
    final trialEndSeconds = DateTime.fromMillisecondsSinceEpoch(
      trialEnd.millisecondsSinceEpoch ~/ 1000 * 1000,
      isUtc: true,
    );

    SubscriptionStatusResponse status({
      required DateTime planEndsAt,
      bool withTrial = true,
    }) => SubscriptionStatusResponse.fromJson({
      "access_level": "full",
      "entitlements": [
        if (withTrial)
          {
            "entitlementRef": "trial:@u:x",
            "type": "trial",
            "provider": "manual",
            "cancelable": false,
            "status": "active",
            "ends_at": trialEnd.toIso8601String(),
          },
        {
          "entitlementRef": "ent_paid",
          "type": "paid",
          "provider": "stripe",
          "cancelable": true,
          "status": "active",
          "ends_at": planEndsAt.toIso8601String(),
          "planId": "month",
        },
      ],
    });

    SubscriptionEntitlement paid(SubscriptionStatusResponse s) =>
        s.entitlements.singleWhere((e) => e.type == SubscriptionType.paid);

    test('starting when the trial ends, it has not started', () {
      final s = status(planEndsAt: trialEndSeconds);
      expect(s.hasNotStarted(paid(s)), isTrue);
    });

    test('charged at once, it runs past the trial and has started', () {
      final s = status(planEndsAt: trialEnd.add(const Duration(days: 30)));
      expect(s.hasNotStarted(paid(s)), isFalse);
    });

    test('with no active trial, it has started', () {
      final s = status(planEndsAt: trialEndSeconds, withTrial: false);
      expect(s.hasNotStarted(paid(s)), isFalse);
    });

    test('a trial is never a plan that has not started', () {
      final s = status(planEndsAt: trialEndSeconds);
      expect(s.hasNotStarted(s.activeTrial!), isFalse);
    });

    test('a plan ending well before the trial is not this case', () {
      final s = status(planEndsAt: trialEnd.subtract(const Duration(days: 2)));
      expect(s.hasNotStarted(paid(s)), isFalse);
    });

    test('ends within a minute of the trial count as the same end', () {
      final within = status(
        planEndsAt: trialEnd.add(const Duration(seconds: 59)),
      );
      final beyond = status(
        planEndsAt: trialEnd.add(const Duration(seconds: 61)),
      );
      expect(within.hasNotStarted(paid(within)), isTrue);
      expect(beyond.hasNotStarted(paid(beyond)), isFalse);
    });

    group('the cancel popup', () {
      final l10n = L10nEn();
      final trialDate = DateFormatter.format(trialEnd);

      test('says the plan has not started, with the trial end', () {
        final s = status(planEndsAt: trialEndSeconds);
        expect(
          s.cancelDescription(l10n),
          l10n.cancelDescriptionPlanNotStarted(trialDate),
        );
      });

      test('keeps the renewal text for a plan charged at once', () {
        final planEnd = trialEnd.add(const Duration(days: 30));
        final s = status(planEndsAt: planEnd);
        expect(
          s.cancelDescription(l10n),
          l10n.cancelDescriptionWithRenewalDate(DateFormatter.format(planEnd)),
        );
      });

      test('keeps the renewal text with no trial running', () {
        final s = status(planEndsAt: trialEndSeconds, withTrial: false);
        expect(
          s.cancelDescription(l10n),
          l10n.cancelDescriptionWithRenewalDate(
            DateFormatter.format(trialEndSeconds),
          ),
        );
      });

      test('has no date when nothing can be cancelled', () {
        final s = SubscriptionStatusResponse.fromJson({
          "access_level": "none",
          "entitlements": <dynamic>[],
        });
        expect(
          s.cancelDescription(l10n),
          l10n.cancelDescriptionWithoutRenewalDate,
        );
      });
    });
  });

  group('paymentPeriodDescription during a grace period', () {
    final l10n = L10nEn();

    SubscriptionEntitlement paid({
      String status = "active",
      String? graceEndsAt,
    }) => SubscriptionEntitlement.fromJson({
      "entitlementRef": "ent_123",
      "type": "paid",
      "provider": "stripe",
      "cancelable": true,
      "status": status,
      "ends_at": "2026-08-13T00:00:00+00:00",
      "grace_ends_at": graceEndsAt,
      "planId": "month",
    });

    test('an active plan shows its renewal date', () {
      expect(
        paid().paymentPeriodDescription(l10n),
        l10n.subscriptionRenewsOn("2026-08-13"),
      );
    });

    for (final status in ["past_due", "grace"]) {
      test('a $status plan shows when its grace period ends', () {
        expect(
          paid(
            status: status,
            graceEndsAt: "2026-08-27T00:00:00+00:00",
          ).paymentPeriodDescription(l10n),
          l10n.subscriptionGracePeriodEndsOn("2026-08-27"),
        );
      });
    }

    test('without a grace end, the grace line uses the end date', () {
      final entitlement = paid(status: "past_due");
      expect(
        entitlement.paymentPeriodDescription(l10n),
        l10n.subscriptionGracePeriodEndsOn("2026-08-13"),
      );
      expect(
        SubscriptionStatusResponse(
          accessLevel: SubscriptionAccessLevel.full,
          entitlements: [entitlement],
        ).hasGracePeriodWithoutEnd,
        isTrue,
      );
    });
  });

  group('the plan card with a discount (#9728)', () {
    final l10n = L10nEn();
    const plan = ProductPlan(
      planId: "month",
      amount: 999,
      currency: "usd",
      interval: "month",
      intervalCount: 1,
    );

    SubscriptionEntitlement paid({
      Map<String, dynamic>? discount,
      bool? hasPaymentMethod = true,
      String? fullPriceFrom,
      bool cancelAtPeriodEnd = false,
    }) => SubscriptionEntitlement.fromJson({
      "entitlementRef": "ent_123",
      "type": "paid",
      "provider": "stripe",
      "cancelable": true,
      "status": "active",
      "ends_at": "2027-01-09T00:00:00+00:00",
      "planId": "month",
      "cancel_at_period_end": cancelAtPeriodEnd,
      "discount": discount,
      "has_payment_method": hasPaymentMethod,
      "full_price_from": fullPriceFrom,
    });

    const freeYear = {
      "percent_off": 100,
      "duration": "repeating",
      "ends_at": "2027-12-09T00:00:00+00:00",
    };
    const halfOff = {
      "percent_off": 50,
      "duration": "repeating",
      "ends_at": "2027-03-01T00:00:00+00:00",
    };

    test('reads the new fields and writes them back', () {
      final e = paid(
        discount: halfOff,
        fullPriceFrom: "2027-03-09T00:00:00+00:00",
      );
      expect(e.discount!.percentOff, 50);
      expect(e.discount!.duration, "repeating");
      expect(e.hasPaymentMethod, isTrue);
      expect(e.fullPriceFrom, DateTime.parse("2027-03-09T00:00:00+00:00"));
      final again = SubscriptionEntitlement.fromJson(e.toJson());
      expect(again.discount!.endsAt, e.discount!.endsAt);
      expect(again.fullPriceFrom, e.fullPriceFrom);
    });

    test('an older server without the fields keeps the plain card', () {
      final e = paid(hasPaymentMethod: null);
      expect(
        e.paymentPeriodDescription(l10n, plan: plan),
        l10n.subscriptionRenewsOn("2027-01-09"),
      );
      final price = e.planCardPrice(l10n, plan)!;
      expect(price.price, plan.priceDisplay);
      expect(price.struckPrice, isNull);
    });

    test('a free period with no card says the plan ends then', () {
      final e = paid(
        discount: freeYear,
        hasPaymentMethod: false,
        fullPriceFrom: "2027-12-09T00:00:00+00:00",
      );
      expect(
        e.paymentPeriodDescription(l10n, plan: plan),
        l10n.subscriptionFreeUntilNoCard("2027-12-09"),
      );
      // A 100% discount reads as free even before the plan price loads.
      expect(
        e.paymentPeriodDescription(l10n),
        l10n.subscriptionFreeUntilNoCard("2027-12-09"),
      );
      final price = e.planCardPrice(l10n, plan)!;
      expect(price.price, l10n.freeSubscription);
      expect(price.struckPrice, plan.priceDisplay);
    });

    test('a discount with a card shows the full price and its date', () {
      final e = paid(
        discount: halfOff,
        fullPriceFrom: "2027-03-09T00:00:00+00:00",
      );
      expect(
        e.paymentPeriodDescription(l10n, plan: plan),
        l10n.subscriptionFullPriceFrom(plan.priceDisplay, "2027-03-09"),
      );
      expect(
        e.paymentPeriodDescription(l10n),
        l10n.subscriptionFullPriceFromDate("2027-03-09"),
      );
      final price = e.planCardPrice(l10n, plan)!;
      expect(price.price, r"$4.99");
      expect(price.struckPrice, plan.priceDisplay);
    });

    test('a discount that ends at the next renewal shows full price', () {
      final e = paid(
        discount: halfOff,
        fullPriceFrom: "2027-01-09T00:00:00+00:00",
      );
      expect(
        e.paymentPeriodDescription(l10n, plan: plan),
        l10n.subscriptionRenewsOn("2027-01-09"),
      );
      expect(e.planCardPrice(l10n, plan)!.struckPrice, isNull);
    });

    test('a forever discount keeps the renewal line, discounted', () {
      final e = paid(discount: {"percent_off": 20, "duration": "forever"});
      expect(
        e.paymentPeriodDescription(l10n, plan: plan),
        l10n.subscriptionRenewsOn("2027-01-09"),
      );
      expect(e.planCardPrice(l10n, plan)!.price, r"$7.99");
    });

    test('an amount off in another currency is not applied', () {
      final e = paid(
        discount: {"amount_off": 300, "currency": "eur", "duration": "forever"},
      );
      expect(e.planCardPrice(l10n, plan)!.struckPrice, isNull);
      final usd = paid(
        discount: {"amount_off": 300, "currency": "usd", "duration": "forever"},
      );
      expect(usd.planCardPrice(l10n, plan)!.price, r"$6.99");
    });

    test('a paid next payment with no card says when the plan ends', () {
      expect(
        paid(
          hasPaymentMethod: false,
        ).paymentPeriodDescription(l10n, plan: plan),
        l10n.subscriptionNoCardEndsOn("2027-01-09"),
      );
    });

    test('a once discount on the next payment shows it, then full price', () {
      final e = paid(
        discount: {"percent_off": 100, "duration": "once"},
        hasPaymentMethod: false,
        fullPriceFrom: "2027-02-09T00:00:00+00:00",
      );
      expect(
        e.paymentPeriodDescription(l10n, plan: plan),
        l10n.subscriptionFreeUntilNoCard("2027-02-09"),
      );
      expect(e.planCardPrice(l10n, plan)!.price, l10n.freeSubscription);
    });

    test('a forever 100% discount with no card simply renews', () {
      final e = paid(
        discount: {"percent_off": 100, "duration": "forever"},
        hasPaymentMethod: false,
      );
      expect(
        e.paymentPeriodDescription(l10n, plan: plan),
        l10n.subscriptionRenewsOn("2027-01-09"),
      );
      expect(e.planCardPrice(l10n, plan)!.price, l10n.freeSubscription);
    });

    test('a part-discounted payment with no card says the plan ends', () {
      final e = paid(
        discount: halfOff,
        hasPaymentMethod: false,
        fullPriceFrom: "2027-03-09T00:00:00+00:00",
      );
      expect(
        e.paymentPeriodDescription(l10n, plan: plan),
        l10n.subscriptionNoCardEndsOn("2027-01-09"),
      );
    });

    test('an amount off covering the price is free', () {
      final e = paid(
        discount: {
          "amount_off": 1500,
          "currency": "usd",
          "duration": "repeating",
          "ends_at": "2027-03-01T00:00:00+00:00",
        },
        hasPaymentMethod: false,
        fullPriceFrom: "2027-03-09T00:00:00+00:00",
      );
      expect(e.planCardPrice(l10n, plan)!.price, l10n.freeSubscription);
      expect(
        e.paymentPeriodDescription(l10n, plan: plan),
        l10n.subscriptionFreeUntilNoCard("2027-03-09"),
      );
      // Without the plan price the cost is unknown: no warning.
      expect(
        e.paymentPeriodDescription(l10n),
        l10n.subscriptionRenewsOn("2027-01-09"),
      );
    });

    test('an ending discount with no full-price date gives no warning', () {
      final e = paid(discount: halfOff, hasPaymentMethod: false);
      expect(
        e.paymentPeriodDescription(l10n, plan: plan),
        l10n.subscriptionRenewsOn("2027-01-09"),
      );
      expect(e.planCardPrice(l10n, plan)!.struckPrice, isNull);
    });

    test('a cancelling or past-due plan shows no discounted price', () {
      const forever = {"percent_off": 20, "duration": "forever"};
      expect(
        paid(
          discount: forever,
          cancelAtPeriodEnd: true,
        ).planCardPrice(l10n, plan)!.struckPrice,
        isNull,
      );
      final pastDue = SubscriptionEntitlement.fromJson({
        ...paid(discount: forever).toJson(),
        "status": "past_due",
        "grace_ends_at": "2027-01-23T00:00:00+00:00",
      });
      expect(pastDue.planCardPrice(l10n, plan)!.struckPrice, isNull);
      expect(
        pastDue.paymentPeriodDescription(l10n, plan: plan),
        l10n.subscriptionGracePeriodEndsOn("2027-01-23"),
      );
    });

    test('a discount without a duration still parses', () {
      final e = paid(discount: {"percent_off": 10});
      expect(e.discount!.duration, isNull);
      expect(
        e.paymentPeriodDescription(l10n, plan: plan),
        l10n.subscriptionRenewsOn("2027-01-09"),
      );
    });

    test('a card is offered only to a renewing plan without one', () {
      expect(paid(hasPaymentMethod: false).needsCard, isTrue);
      expect(paid(hasPaymentMethod: true).needsCard, isFalse);
      expect(paid(hasPaymentMethod: null).needsCard, isFalse);
      expect(
        paid(hasPaymentMethod: false, cancelAtPeriodEnd: true).needsCard,
        isFalse,
      );
    });

    test('a cancelled plan still says when it ends', () {
      expect(
        paid(
          discount: freeYear,
          hasPaymentMethod: false,
          fullPriceFrom: "2027-12-09T00:00:00+00:00",
          cancelAtPeriodEnd: true,
        ).paymentPeriodDescription(l10n, plan: plan),
        l10n.subscriptionEndsOn("2027-01-09"),
      );
    });
  });
}
