import 'package:collection/collection.dart';

import 'package:fluffychat/features/subscription/enums/manage_account_kind_enum.dart';
import 'package:fluffychat/features/subscription/enums/subscription_access_level_enum.dart';
import 'package:fluffychat/features/subscription/enums/subscription_duration_enum.dart';
import 'package:fluffychat/features/subscription/enums/subscription_type_enum.dart';
import 'package:fluffychat/features/subscription/pro_gift/pro_gift.dart';
import 'package:fluffychat/features/subscription/repo_v2/products_response.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/utils/base_response.dart';
import 'package:fluffychat/pangea/common/utils/date_formatter.dart';
import 'package:fluffychat/pangea/common/utils/price_formatter.dart';

class SubscriptionStatusResponse extends BaseResponse {
  final SubscriptionAccessLevel accessLevel;
  final SubscriptionWinning? winning;
  final BillingIssue? billingIssue;
  final List<SubscriptionEntitlement> entitlements;
  final bool manageEligible;
  final bool trialEligible;
  final bool trialClaimed;
  final DateTime? trialEndsAt;

  const SubscriptionStatusResponse({
    required this.accessLevel,
    this.winning,
    this.billingIssue,
    required this.entitlements,
    this.manageEligible = false,
    this.trialEligible = false,
    this.trialClaimed = false,
    this.trialEndsAt,
  });

  factory SubscriptionStatusResponse.fromJson(Map<String, dynamic> json) {
    return SubscriptionStatusResponse(
      accessLevel: SubscriptionAccessLevel.fromString(
        json['access_level'] as String,
      ),
      winning: json['winning'] != null
          ? SubscriptionWinning.fromJson(
              json['winning'] as Map<String, dynamic>,
            )
          : null,
      billingIssue: json['billing_issue'] != null
          ? BillingIssue.fromJson(json['billing_issue'] as Map<String, dynamic>)
          : null,
      entitlements: (json['entitlements'] as List<dynamic>? ?? [])
          .map(
            (e) => SubscriptionEntitlement.fromJson(e as Map<String, dynamic>),
          )
          .toList(),
      manageEligible: json['manage_eligible'] as bool? ?? false,
      trialEligible: json['trial_eligible'] as bool? ?? false,
      trialClaimed: json['trial_claimed'] as bool? ?? false,
      trialEndsAt: json['trial_ends_at'] != null
          ? DateTime.parse(json['trial_ends_at'] as String)
          : null,
    );
  }

  @override
  Map<String, dynamic> toJson() {
    return {
      'access_level': accessLevel.name,
      'winning': winning?.toJson(),
      'billing_issue': billingIssue?.toJson(),
      'entitlements': entitlements.map((e) => e.toJson()).toList(),
      'manage_eligible': manageEligible,
      'trial_eligible': trialEligible,
      'trial_claimed': trialClaimed,
      'trial_ends_at': trialEndsAt?.toIso8601String(),
    };
  }

  bool get isActive =>
      accessLevel == SubscriptionAccessLevel.full && winning != null;

  bool get isTrialOfferable => trialEligible == true && trialClaimed != true;

  /// Access the account already has without spending its free trial: a paid
  /// plan, a seat or a comp.
  bool get hasActiveNonTrialAccess =>
      entitlements.any((e) => e.isActive && e.type != SubscriptionType.trial);

  /// The Pro this account was given and still has, for the one-time notice.
  List<ProGift> get proGifts => [
    for (final e in entitlements)
      if (e.isActive)
        if (ProGiver.of(e.type) case final giver?)
          ProGift(
            entitlementRef: e.entitlementRef,
            giver: giver,
            endsAt: e.hasNoEnd ? null : e.endsAt,
          ),
  ];

  /// A billable entitlement whose `planId` is missing. The catalog plan is
  /// reverse-mapped from the Stripe price the CMS stored, so a paid winner
  /// without one is an anomaly (CLIENT-EMJ, #8842).
  bool get isPaidWithoutPlan {
    final winning = this.winning;
    return accessLevel == SubscriptionAccessLevel.full &&
        winning != null &&
        winning.planId == null &&
        winning.type?.isBillable == true;
  }

  /// An entitlement in its grace period without a grace end. The server
  /// lists a grace-period entitlement only while that date is ahead, so this
  /// is an anomaly; the plan card then falls back to the end date.
  bool get hasGracePeriodWithoutEnd =>
      entitlements.any((e) => e.isInGracePeriod && e.graceEndsAt == null);

  bool get onlyActiveEntitlementIsTrial {
    final activeEntitlements = entitlements.where((e) => e.isActive);
    return activeEntitlements.length == 1 &&
        activeEntitlements.single.type == SubscriptionType.trial;
  }

  SubscriptionEntitlement? get activeTrial => entitlements.firstWhereOrNull(
    (e) => e.type == SubscriptionType.trial && e.isActive,
  );

  /// Whether [entitlement] is a paid plan bought during the free trial that
  /// has not started. Checkout sets such a plan to begin when the trial ends,
  /// so its first period ends with the trial and nothing has been charged. A
  /// plan charged at once, or one running after the trial, ends later.
  bool hasNotStarted(SubscriptionEntitlement entitlement) {
    if (entitlement.type != SubscriptionType.paid) return false;
    final trialEndsAt = activeTrial?.endsAt;
    final planEndsAt = entitlement.endsAt;
    if (trialEndsAt == null || planEndsAt == null) return false;
    return planEndsAt.difference(trialEndsAt).abs() <= _trialEndTolerance;
  }

  /// Stripe keeps the trial's end in whole seconds.
  static const _trialEndTolerance = Duration(minutes: 1);

  /// The cancel confirmation's text for [cancelableEntitlement].
  String cancelDescription(L10n l10n) {
    final entitlement = cancelableEntitlement;
    final endsAt = entitlement?.endsAt;
    if (entitlement == null || endsAt == null) {
      return l10n.cancelDescriptionWithoutRenewalDate;
    }
    final trialEndsAt = activeTrial?.endsAt;
    if (trialEndsAt != null && hasNotStarted(entitlement)) {
      return l10n.cancelDescriptionPlanNotStarted(
        DateFormatter.format(trialEndsAt),
      );
    }
    return l10n.cancelDescriptionWithRenewalDate(DateFormatter.format(endsAt));
  }

  SubscriptionEntitlement? get _winningEntitlement {
    final winning = this.winning;
    if (winning == null || winning.planId == null) return null;
    return entitlements.firstWhereOrNull((e) => e.planId == winning.planId);
  }

  SubscriptionEntitlement? get cardDisplayEntitlement {
    final winning = this.winning;
    if (winning != null &&
        winning.type != SubscriptionType.trial &&
        winning.planId != null) {
      final winningEntitlement = _winningEntitlement;
      if (winningEntitlement != null) return winningEntitlement;
    }

    return entitlements.firstWhereOrNull(
      (e) => e.isActive && e.type != SubscriptionType.trial,
    );
  }

  SubscriptionEntitlement? get cancelableEntitlement {
    final winningEntitlement = _winningEntitlement;
    if (winningEntitlement != null && winningEntitlement.canCancel) {
      return winningEntitlement;
    }
    return entitlements.firstWhereOrNull((e) => e.canCancel);
  }
}

class SubscriptionWinning {
  final SubscriptionType? type;
  final String status;
  final DateTime? endsAt;
  final DateTime? paidThroughAt;
  final DateTime? graceEndsAt;
  final bool cancelAtPeriodEnd;
  final String? provider;
  final String? planId;
  final String? entitlementRef;

  const SubscriptionWinning({
    this.type,
    required this.status,
    this.endsAt,
    this.paidThroughAt,
    this.graceEndsAt,
    this.cancelAtPeriodEnd = false,
    this.provider,
    this.planId,
    this.entitlementRef,
  });

  factory SubscriptionWinning.fromJson(Map<String, dynamic> json) {
    final type = json['type'];
    return SubscriptionWinning(
      type: type is String ? SubscriptionType.fromString(type) : null,
      status: json['status'] as String,
      endsAt: _parseDate(json['ends_at']),
      paidThroughAt: _parseDate(json['paid_through_at']),
      graceEndsAt: _parseDate(json['grace_ends_at']),
      cancelAtPeriodEnd: json['cancel_at_period_end'] as bool? ?? false,
      provider: json['provider'] as String?,
      planId: json['planId'] as String? ?? json['plan_id'] as String?,
      entitlementRef:
          json['entitlementRef'] as String? ??
          json['entitlement_ref'] as String?,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'type': type?.name,
      'status': status,
      'ends_at': endsAt?.toIso8601String(),
      'paid_through_at': paidThroughAt?.toIso8601String(),
      'grace_ends_at': graceEndsAt?.toIso8601String(),
      'cancel_at_period_end': cancelAtPeriodEnd,
      'provider': provider,
      'planId': planId,
      'entitlementRef': entitlementRef,
    };
  }

  static DateTime? _parseDate(dynamic value) {
    if (value == null) return null;
    return DateTime.tryParse(value as String);
  }
}

class SubscriptionEntitlement {
  final String entitlementRef;
  final SubscriptionType? type;
  final String? provider;
  final String? sourceSubscriptionId;
  final bool cancelable;
  final String status;
  final DateTime? endsAt;
  final DateTime? graceEndsAt;
  final ManageAction? manageAction;
  final String? planId;
  final bool cancelAtPeriodEnd;

  /// The discount on the subscription's coming invoices, for a user's own
  /// Stripe subscription; null when there is none or it is unknown.
  final EntitlementDiscount? discount;

  /// Whether Stripe has a card to charge at renewal; null when unknown.
  final bool? hasPaymentMethod;

  /// The renewal of the first full-price payment, worked out by the server
  /// (2-step-choreographer#3452) so the app computes no billing dates; null
  /// with no discount, a discount that never ends, or no data.
  final DateTime? fullPriceFrom;

  /// The statuses the server gives a subscription whose renewal payment
  /// failed: access lasts until [graceEndsAt] unless a payment goes through.
  static const _gracePeriodStatuses = {'past_due', 'grace'};

  const SubscriptionEntitlement({
    required this.entitlementRef,
    this.type,
    this.provider,
    this.sourceSubscriptionId,
    required this.cancelable,
    required this.status,
    this.endsAt,
    this.graceEndsAt,
    this.manageAction,
    this.planId,
    this.cancelAtPeriodEnd = false,
    this.discount,
    this.hasPaymentMethod,
    this.fullPriceFrom,
  });

  factory SubscriptionEntitlement.fromJson(Map<String, dynamic> json) {
    final type = json['type'];
    return SubscriptionEntitlement(
      entitlementRef: json['entitlementRef'] as String,
      type: type is String ? SubscriptionType.fromString(type) : null,
      provider: json['provider'] as String?,
      planId: json['planId'] as String? ?? json['plan_id'] as String?,
      sourceSubscriptionId: json['sourceSubscriptionId'] as String?,
      cancelable: json['cancelable'] as bool? ?? false,
      status: json['status'] as String,
      manageAction: json['manage_action'] != null
          ? ManageAction.fromJson(json['manage_action'] as Map<String, dynamic>)
          : null,
      endsAt: json['ends_at'] != null
          ? DateTime.tryParse(json['ends_at'] as String)
          : null,
      graceEndsAt: json['grace_ends_at'] != null
          ? DateTime.tryParse(json['grace_ends_at'] as String)
          : null,
      cancelAtPeriodEnd: json['cancel_at_period_end'] as bool? ?? false,
      discount: json['discount'] is Map<String, dynamic>
          ? EntitlementDiscount.fromJson(
              json['discount'] as Map<String, dynamic>,
            )
          : null,
      hasPaymentMethod: json['has_payment_method'] as bool?,
      fullPriceFrom: json['full_price_from'] != null
          ? DateTime.tryParse(json['full_price_from'] as String)
          : null,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'entitlementRef': entitlementRef,
      'type': type?.name,
      'provider': provider,
      'planId': planId,
      'sourceSubscriptionId': sourceSubscriptionId,
      'cancelable': cancelable,
      'status': status,
      'manage_action': manageAction?.toJson(),
      'ends_at': endsAt?.toIso8601String(),
      'grace_ends_at': graceEndsAt?.toIso8601String(),
      'cancel_at_period_end': cancelAtPeriodEnd,
      'discount': discount?.toJson(),
      'has_payment_method': hasPaymentMethod,
      'full_price_from': fullPriceFrom?.toIso8601String(),
    };
  }

  bool get isInGracePeriod => _gracePeriodStatuses.contains(status);

  /// A lifetime grant is stored with no end or one far in the future.
  static final _lifetimeEndsAfter = DateTime(2100);

  bool get hasNoEnd {
    final endsAt = this.endsAt;
    return endsAt == null || endsAt.isAfter(_lifetimeEndsAfter);
  }

  bool get isActive {
    if (status != 'active') return false;
    final endsAt = this.endsAt;
    return endsAt == null || endsAt.isAfter(DateTime.now());
  }

  SubscriptionDuration? get _duration =>
      SubscriptionDuration.values.firstWhereOrNull((d) => d.name == planId);

  String subscriptionTitle(L10n l10n) {
    final fallback = l10n.currentSubscription;
    return switch (type) {
      SubscriptionType.paid => _duration?.copy(l10n) ?? fallback,
      SubscriptionType.trial => l10n.freeTrial,
      SubscriptionType.comp => l10n.promoSubscription,
      SubscriptionType.seat => l10n.seatSubscription,
      null => fallback,
    };
  }

  /// The line beneath the plan on the plan card. [plan] is the price of this
  /// entitlement's plan, when known, for the discount lines.
  String? paymentPeriodDescription(L10n l10n, {ProductPlan? plan}) {
    final endsAt = this.endsAt;
    switch (type) {
      case SubscriptionType.paid:
      case SubscriptionType.seat:
        if (isInGracePeriod) {
          final graceEndsAt = this.graceEndsAt ?? endsAt;
          if (graceEndsAt == null) return null;
          return l10n.subscriptionGracePeriodEndsOn(
            DateFormatter.format(graceEndsAt),
          );
        }
        if (endsAt == null) return null;
        if (cancelAtPeriodEnd) {
          return l10n.subscriptionEndsOn(DateFormatter.format(endsAt));
        }
        return _renewalLine(l10n, endsAt, plan) ??
            l10n.subscriptionRenewsOn(DateFormatter.format(endsAt));
      case SubscriptionType.comp:
        if (endsAt == null || hasNoEnd) return l10n.lifetimeSubscription;
        return l10n.subscriptionEndsOn(DateFormatter.format(endsAt));
      case SubscriptionType.trial:
        if (endsAt == null) return l10n.freeTrialDescription;
        return l10n.trialExpiration(DateFormatter.format(endsAt));
      case null:
        if (endsAt == null) return null;
        return l10n.subscriptionEndsOn(DateFormatter.format(endsAt));
    }
  }

  /// The renewal line for a renewing paid subscription whose discount or card
  /// state changes what happens next, or null for the plain renewal date.
  String? _renewalLine(L10n l10n, DateTime nextRenewal, ProductPlan? plan) {
    if (type != SubscriptionType.paid) return null;
    final fullPriceFrom = this.fullPriceFrom;
    if (hasPaymentMethod == false) {
      // With no card, the first payment that costs something fails and the
      // plan ends. When the next payment's cost can't be told, the plain
      // renewal line stands rather than a warning that may be wrong.
      if (_nextPaymentDiscounted == false) {
        return l10n.subscriptionNoCardEndsOn(DateFormatter.format(nextRenewal));
      }
      final amount = _nextPaymentAmount(plan);
      if (amount == null) return null;
      if (amount > 0) {
        return l10n.subscriptionNoCardEndsOn(DateFormatter.format(nextRenewal));
      }
      // Free next payment: the plan ends at full price, or never if the
      // discount never ends.
      if (fullPriceFrom == null) return null;
      return l10n.subscriptionFreeUntilNoCard(
        DateFormatter.format(fullPriceFrom),
      );
    }
    if (fullPriceFrom == null || !fullPriceFrom.isAfter(nextRenewal)) {
      return null;
    }
    return plan == null
        ? l10n.subscriptionFullPriceFromDate(
            DateFormatter.format(fullPriceFrom),
          )
        : l10n.subscriptionFullPriceFrom(
            plan.priceDisplay,
            DateFormatter.format(fullPriceFrom),
          );
  }

  /// Whether the next payment gets the discount, or null when it can't be
  /// told: a discount that ends, with no full-price date from the server.
  bool? get _nextPaymentDiscounted {
    final discount = this.discount;
    if (discount == null || type != SubscriptionType.paid) return false;
    final fullPriceFrom = this.fullPriceFrom;
    final endsAt = this.endsAt;
    if (fullPriceFrom != null && endsAt != null) {
      return fullPriceFrom.isAfter(endsAt);
    }
    if (discount.duration == 'forever') return true;
    return null;
  }

  /// The next payment's amount in [plan]'s minor units, or null when it can't
  /// be worked out (no plan price, an amount off in another currency, or a
  /// discount whose end is unknown). A 100% discount needs no plan price.
  int? _nextPaymentAmount(ProductPlan? plan) {
    final discounted = _nextPaymentDiscounted;
    if (discounted == null) return null;
    if (!discounted) return plan?.amount;
    final discount = this.discount!;
    final percentOff = discount.percentOff;
    final amountOff = discount.amountOff;
    if (percentOff == 100) return 0;
    if (plan == null) return null;
    if (percentOff != null) {
      // Stripe rounds the amount taken off, then subtracts it.
      final off = (plan.amount * percentOff / 100).round();
      return (plan.amount - off).clamp(0, plan.amount);
    }
    if (amountOff != null &&
        discount.currency?.toLowerCase() == plan.currency.toLowerCase()) {
      return (plan.amount - amountOff).clamp(0, plan.amount);
    }
    return null;
  }

  /// Whether to offer adding a card: a renewing paid plan with none on file.
  /// A plan set to cancel renews no more, so a card changes nothing.
  bool get needsCard =>
      type == SubscriptionType.paid &&
      hasPaymentMethod == false &&
      !cancelAtPeriodEnd;

  /// The next payment's price for the plan card, and the full price to strike
  /// through beside it when a discount lowers it; null for a paid plan with
  /// no plan price. A plan that is cancelling or past due shows its plain
  /// price, since no discounted payment is coming.
  PlanCardPrice? planCardPrice(L10n l10n, ProductPlan? plan) {
    final renewing = !cancelAtPeriodEnd && !isInGracePeriod;
    final amount = _nextPaymentAmount(plan);
    if (renewing &&
        plan != null &&
        _nextPaymentDiscounted == true &&
        amount != null &&
        amount < plan.amount) {
      return PlanCardPrice(
        price: amount == 0
            ? l10n.freeSubscription
            : PriceFormatter.format(currency: plan.currency, amount: amount),
        struckPrice: plan.priceDisplay,
      );
    }
    final price = plan?.priceDisplay ?? priceDisplay(l10n);
    return price == null ? null : PlanCardPrice(price: price);
  }

  String? priceDisplay(L10n l10n) {
    return switch (type) {
      SubscriptionType.paid || null => null,
      SubscriptionType.trial ||
      SubscriptionType.comp ||
      SubscriptionType.seat => l10n.freeSubscription,
    };
  }

  bool get canCancel => cancelable && !cancelAtPeriodEnd;
}

/// A discount on a subscription's coming invoices, in Stripe's terms: a
/// percentage, or an amount in minor units with its currency.
class EntitlementDiscount {
  final double? percentOff;
  final int? amountOff;
  final String? currency;
  final String? duration;
  final DateTime? endsAt;

  const EntitlementDiscount({
    this.percentOff,
    this.amountOff,
    this.currency,
    this.duration,
    this.endsAt,
  });

  factory EntitlementDiscount.fromJson(Map<String, dynamic> json) {
    return EntitlementDiscount(
      percentOff: (json['percent_off'] as num?)?.toDouble(),
      amountOff: json['amount_off'] as int?,
      currency: json['currency'] as String?,
      duration: json['duration'] as String?,
      endsAt: json['ends_at'] != null
          ? DateTime.tryParse(json['ends_at'] as String)
          : null,
    );
  }

  Map<String, dynamic> toJson() => {
    'percent_off': percentOff,
    'amount_off': amountOff,
    'currency': currency,
    'duration': duration,
    'ends_at': endsAt?.toIso8601String(),
  };
}

/// What the plan card shows as the price: the next payment's, and the full
/// price struck through beside it when a discount lowers it.
class PlanCardPrice {
  final String price;
  final String? struckPrice;

  const PlanCardPrice({required this.price, this.struckPrice});
}

class BillingIssue {
  final bool present;
  final String? reason;
  final ActionDescriptor? action;

  const BillingIssue({required this.present, this.reason, this.action});

  factory BillingIssue.fromJson(Map<String, dynamic> json) {
    return BillingIssue(
      present: json['present'] as bool? ?? false,
      reason: json['reason'] as String?,
      action: json['action'] == null
          ? null
          : ActionDescriptor.fromJson(
              Map<String, dynamic>.from(json['action'] as Map),
            ),
    );
  }

  Map<String, dynamic> toJson() {
    return {'present': present, 'reason': reason, 'action': action?.toJson()};
  }
}

class ActionDescriptor {
  /// "portal" | "update_payment".
  final String kind;
  final String entitlementRef;

  const ActionDescriptor({required this.kind, required this.entitlementRef});

  factory ActionDescriptor.fromJson(Map<String, dynamic> json) =>
      ActionDescriptor(
        kind: json['kind'] as String? ?? "",
        entitlementRef: json['entitlementRef'] as String? ?? "",
      );

  Map<String, dynamic> toJson() {
    return {'kind': kind, 'entitlementRef': entitlementRef};
  }
}

class ManageAction {
  final ManageActionKind kind;
  final String entitlementRef;

  const ManageAction({required this.kind, required this.entitlementRef});

  factory ManageAction.fromJson(Map<String, dynamic> json) {
    return ManageAction(
      kind: ManageActionKind.fromString(json['kind'] as String),
      entitlementRef: json['entitlementRef'] as String,
    );
  }

  Map<String, dynamic> toJson() {
    return {'kind': kind.name, 'entitlementRef': entitlementRef};
  }
}
