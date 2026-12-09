import 'package:flutter/material.dart';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:collection/collection.dart';
import 'package:go_router/go_router.dart';

import 'package:fluffychat/config/app_config.dart';
import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/features/navigation/workspace_nav.dart';
import 'package:fluffychat/features/subscription/models/subscription_state.dart';
import 'package:fluffychat/features/subscription/repo_v2/products_response.dart';
import 'package:fluffychat/features/subscription/repo_v2/subscription_status_response.dart';
import 'package:fluffychat/features/subscription/subscription_constants.dart';
import 'package:fluffychat/features/subscription/utils/storefront_gate.dart';
import 'package:fluffychat/features/subscription/widgets/pro_features_card.dart';
import 'package:fluffychat/features/subscription/widgets/subscription_card.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/utils/async_state.dart';
import 'package:fluffychat/pangea/common/widgets/error_indicator.dart';
import 'package:fluffychat/routes/settings/settings_subscription/subscription_options.dart';
import 'package:fluffychat/routes/settings/settings_subscription/user_subscription_plan_card.dart';
import 'package:fluffychat/utils/localized_exception_extension.dart';

class SettingsSubscriptionView extends StatelessWidget {
  final Widget closeButton;
  final SubscriptionState subscriptionState;
  final AsyncState<List<ProductPlan>> productsState;

  final VoidCallback reloadStatus;
  final Future<void> Function() onEnterDiscountCode;
  final Future<void> Function(ProductPlan) onTapSubscription;
  final ValueNotifier<ProductPlan?> selectedSubscription;
  final PurchasePresentation purchasePresentation;

  const SettingsSubscriptionView({
    super.key,
    required this.closeButton,
    required this.subscriptionState,
    required this.productsState,
    required this.reloadStatus,
    required this.onEnterDiscountCode,
    required this.onTapSubscription,
    required this.selectedSubscription,
    required this.purchasePresentation,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final isColumnMode = FluffyThemes.isColumnMode(context);
    return Scaffold(
      appBar: AppBar(
        leading: Center(child: closeButton),
        title: Text(
          L10n.of(context).subscriptionManagement,
          style: isColumnMode
              ? Theme.of(context).textTheme.titleLarge
              : Theme.of(
                  context,
                ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
        ),
        centerTitle: false,
        titleSpacing: 0,
      ),
      body: Stack(
        children: [
          SizedBox.expand(
            child: ExcludeSemantics(
              child: CachedNetworkImage(
                imageUrl:
                    "${AppConfig.assetsBaseURL}/${SubscriptionConstants.starBackground}",
                fit: BoxFit.cover,
                alignment: Alignment.center,
                placeholder: (context, url) => const SizedBox(),
                errorWidget: (context, url, error) => const SizedBox(),
              ),
            ),
          ),
          SingleChildScrollView(
            child: Container(
              alignment: Alignment.topCenter,
              child: Container(
                padding: EdgeInsets.only(left: 16.0, right: 16.0, bottom: 16.0),
                constraints: BoxConstraints(maxWidth: 400),
                child: switch (subscriptionState) {
                  SubscriptionLoading() => Center(
                    child: CircularProgressIndicator.adaptive(),
                  ),
                  SubscriptionError(error: final error) => Center(
                    child: SubscriptionCard(
                      child: Row(
                        spacing: 8.0,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          ErrorIndicator(
                            message: error.toLocalizedString(context),
                          ),
                          IconButton(
                            tooltip: L10n.of(context).refresh,
                            icon: Icon(Icons.refresh),
                            onPressed: reloadStatus,
                          ),
                        ],
                      ),
                    ),
                  ),
                  SubscriptionActive(response: final subscriptionStatus) ||
                  SubscriptionInactive(
                    response: final subscriptionStatus,
                  ) => () {
                    final products = switch (productsState) {
                      AsyncLoaded(value: final products) => products,
                      _ => const <ProductPlan>[],
                    };

                    final activeTrial = subscriptionStatus.activeTrial;

                    final displayEntitlement =
                        subscriptionStatus.cardDisplayEntitlement;

                    final displayPlan = displayEntitlement?.planId != null
                        ? products.firstWhereOrNull(
                            (p) => p.planId == displayEntitlement?.planId,
                          )
                        : null;

                    return Column(
                      spacing: 20.0,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        ProFeaturesCard(
                          titlePadding: isColumnMode
                              ? const EdgeInsets.all(12.0)
                              : const EdgeInsets.all(4.0),
                          padding: isColumnMode
                              ? const EdgeInsets.all(24)
                              : const EdgeInsets.symmetric(
                                  vertical: 16,
                                  horizontal: 24,
                                ),
                        ),
                        subscriptionStatus.isActive
                            ? FullAccessContent(
                                showTrialInfo: activeTrial != null,
                                trialDescription: activeTrial
                                    ?.paymentPeriodDescription(l10n),
                                showSubscriptionCard: !subscriptionStatus
                                    .onlyActiveEntitlementIsTrial,
                                subscriptionTitle:
                                    displayEntitlement?.subscriptionTitle(
                                      l10n,
                                    ) ??
                                    l10n.currentSubscription,
                                paymentPeriodDescription: displayEntitlement
                                    ?.paymentPeriodDescription(
                                      l10n,
                                      plan: displayPlan,
                                    ),
                                paymentPeriodIsError:
                                    displayEntitlement?.isInGracePeriod ??
                                    false,
                                price: displayEntitlement?.planCardPrice(
                                  l10n,
                                  displayPlan,
                                ),
                                manageEligible:
                                    subscriptionStatus.manageEligible,
                                onTapSubscription: onTapSubscription,
                                productsState: productsState,
                                selectedSubscription: selectedSubscription,
                                onEnterDiscountCode: onEnterDiscountCode,
                                showSubscriptionOptions: subscriptionStatus
                                    .onlyActiveEntitlementIsTrial,
                                purchasePresentation: purchasePresentation,
                              )
                            : _SubscriptionOptionsByPurchasePresentation(
                                purchasePresentation,
                                onEnterDiscountCode: onEnterDiscountCode,
                                onTapSubscription: onTapSubscription,
                                productsState: productsState,
                                selectedSubscription: selectedSubscription,
                              ),
                      ],
                    );
                  }(),
                },
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class FullAccessContent extends StatelessWidget {
  final bool showTrialInfo;
  final String? trialDescription;

  final bool showSubscriptionCard;
  final String? subscriptionTitle;
  final String? paymentPeriodDescription;
  final bool paymentPeriodIsError;
  final PlanCardPrice? price;

  final bool manageEligible;
  final bool showSubscriptionOptions;

  final Future<void> Function() onEnterDiscountCode;
  final Future<void> Function(ProductPlan) onTapSubscription;
  final AsyncState<List<ProductPlan>> productsState;
  final ValueNotifier<ProductPlan?> selectedSubscription;

  final PurchasePresentation purchasePresentation;

  const FullAccessContent({
    super.key,
    this.showTrialInfo = false,
    this.trialDescription,
    this.showSubscriptionCard = true,
    this.subscriptionTitle,
    this.paymentPeriodDescription,
    this.paymentPeriodIsError = false,
    this.price,
    this.manageEligible = false,
    this.showSubscriptionOptions = false,
    required this.onEnterDiscountCode,
    required this.onTapSubscription,
    required this.productsState,
    required this.selectedSubscription,
    required this.purchasePresentation,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isColumnMode = FluffyThemes.isColumnMode(context);

    final subscriptionTitle = this.subscriptionTitle;
    final trialDescription = this.trialDescription;

    return Column(
      spacing: 20.0,
      children: [
        if (showTrialInfo && trialDescription != null)
          SubscriptionCard(
            child: Text(
              trialDescription,
              style: isColumnMode
                  ? theme.textTheme.titleMedium
                  : theme.textTheme.titleSmall,
            ),
          ),
        if (showSubscriptionCard && subscriptionTitle != null)
          UserSubscriptionPlanCard(
            subscriptionTitle: subscriptionTitle,
            priceDisplay: price?.price,
            struckPriceDisplay: price?.struckPrice,
            paymentPeriodDescription: paymentPeriodDescription,
            paymentPeriodIsError: paymentPeriodIsError,
          ),
        if (manageEligible)
          InkWell(
            onTap: () => context.go(
              WorkspaceNav.openSettings(
                GoRouterState.of(context).uri,
                page: 'subscription/history',
              ),
            ),
            borderRadius: BorderRadius.circular(12.0),
            child: Container(
              padding: EdgeInsets.all(8.0),
              decoration: BoxDecoration(
                color: theme.colorScheme.surface,
                border: Border.all(
                  color: theme.colorScheme.primaryContainer,
                  width: 3.0,
                ),
                borderRadius: BorderRadius.circular(12.0),
                // A ring in the page's surface colour cuts the card out from
                // the star art behind it (tester report, 2026-09-15).
                boxShadow: [
                  BoxShadow(
                    color: theme.colorScheme.surface,
                    spreadRadius: 3.0,
                  ),
                ],
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      L10n.of(context).manage,
                      style: isColumnMode
                          ? theme.textTheme.titleMedium
                          : theme.textTheme.titleSmall,
                    ),
                  ),
                  Icon(Icons.chevron_right),
                ],
              ),
            ),
          ),
        if (showSubscriptionOptions)
          _SubscriptionOptionsByPurchasePresentation(
            purchasePresentation,
            onEnterDiscountCode: onEnterDiscountCode,
            onTapSubscription: onTapSubscription,
            productsState: productsState,
            selectedSubscription: selectedSubscription,
          ),
      ],
    );
  }
}

/// Non-US Android: names the web as the place to subscribe, with no tappable
/// link and no in-app checkout (Play's linkless-information allowance).
class _WebPurchaseNotice extends StatelessWidget {
  const _WebPurchaseNotice();

  @override
  Widget build(BuildContext context) {
    return SubscriptionCard(
      child: Text(
        L10n.of(context).subscribeOnTheWeb,
        textAlign: TextAlign.center,
        style: Theme.of(context).textTheme.bodyLarge,
      ),
    );
  }
}

/// Non-US iOS: a neutral notice that names no destination (Apple 3.1.1).
class _PurchaseUnavailableNotice extends StatelessWidget {
  const _PurchaseUnavailableNotice();

  @override
  Widget build(BuildContext context) {
    return SubscriptionCard(
      child: Text(
        L10n.of(context).subscriptionsNotAvailableInApp,
        textAlign: TextAlign.center,
        style: Theme.of(context).textTheme.bodyLarge,
      ),
    );
  }
}

class _SubscriptionOptionsByPurchasePresentation extends StatelessWidget {
  final PurchasePresentation purchasePresentation;

  final Future<void> Function() onEnterDiscountCode;
  final Future<void> Function(ProductPlan) onTapSubscription;

  final AsyncState<List<ProductPlan>> productsState;
  final ValueNotifier<ProductPlan?> selectedSubscription;

  const _SubscriptionOptionsByPurchasePresentation(
    this.purchasePresentation, {
    required this.onEnterDiscountCode,
    required this.onTapSubscription,
    required this.productsState,
    required this.selectedSubscription,
  });

  @override
  Widget build(BuildContext context) {
    return switch (purchasePresentation) {
      PurchasePresentation.full => SubscriptionOptions(
        onEnterDiscountCode: onEnterDiscountCode,
        onTapSubscription: onTapSubscription,
        productsState: productsState,
        selectedSubscription: selectedSubscription,
      ),
      PurchasePresentation.webInfo => const _WebPurchaseNotice(),
      PurchasePresentation.hidden => const _PurchaseUnavailableNotice(),
    };
  }
}
