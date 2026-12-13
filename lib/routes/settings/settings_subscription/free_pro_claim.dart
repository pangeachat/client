import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'package:url_launcher/url_launcher_string.dart';

import 'package:fluffychat/config/pangea_colors.dart';
import 'package:fluffychat/features/subscription/enums/subscription_type_enum.dart';
import 'package:fluffychat/features/subscription/repo_v2/claim_promo_code_repo.dart';
import 'package:fluffychat/features/subscription/repo_v2/subscription_management_repo.dart';
import 'package:fluffychat/features/subscription/repo_v2/subscription_status_response.dart';
import 'package:fluffychat/features/subscription/repo_v2/validate_promo_code_repo.dart';
import 'package:fluffychat/features/subscription/repo_v2/validate_promo_code_response.dart';
import 'package:fluffychat/features/subscription/utils/storefront_gate.dart';
import 'package:fluffychat/features/subscription/widgets/subscription_card.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/config/environment.dart';
import 'package:fluffychat/pangea/common/utils/async_state.dart';
import 'package:fluffychat/pangea/common/utils/date_formatter.dart';
import 'package:fluffychat/routes/settings/settings_subscription/discount_code_view_model.dart';
import 'package:fluffychat/widgets/matrix.dart';

/// How a free-year code is offered on this device
/// (subscriptions.instructions.md § Gift link).
enum FreeProClaimMode {
  /// Web and Android: claimed in place.
  inApp,

  /// iOS where steering is allowed: claimed on the web, opened in the system
  /// browser where checkout would open. Claiming a code inside the iOS app is
  /// the unlock Apple 3.1.1 names.
  onWeb,

  /// iOS where steering is not allowed: no claim is offered, as no checkout is.
  none,
}

FreeProClaimMode freeProClaimMode({
  required bool isWeb,
  required TargetPlatform platform,
  required PurchasePresentation presentation,
}) {
  if (isWeb || platform != TargetPlatform.iOS) return FreeProClaimMode.inApp;
  return presentation == PurchasePresentation.full
      ? FreeProClaimMode.onWeb
      : FreeProClaimMode.none;
}

/// The account's current Pro other than a free trial, which a claim would not
/// replace: the server refuses that claim, so the page does not offer it.
/// Returns null when the account has no such Pro.
({DateTime? until})? heldPro(SubscriptionStatusResponse? status) {
  final winning = status?.winning;
  if (status == null || !status.isActive || winning == null) return null;
  if (winning.type == SubscriptionType.trial) return null;
  return (until: winning.endsAt);
}

/// The gift link the web app claims on, marked so the iOS universal-link
/// association leaves it to the browser (web/.well-known/apple-app-site-association).
String webClaimUrl(String frontendUrl, String code) {
  final base = frontendUrl.endsWith('/')
      ? frontendUrl.substring(0, frontendUrl.length - 1)
      : frontendUrl;
  return '$base/gift/${Uri.encodeComponent(code)}?claim=web';
}

/// Offers a free-year code's claim in place of the plans and checkout.
class FreeProClaim extends StatelessWidget {
  final DiscountCodeViewModel viewModel;
  final ValidatePromoCodeResponse response;

  const FreeProClaim({
    super.key,
    required this.viewModel,
    required this.response,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final theme = Theme.of(context);
    final subscription = MatrixState.pangeaController.subscriptionController;

    // Rebuilds on both the claim and the subscription state: the storefront
    // may resolve after the page opens (iOS), and a claim made on the web
    // shows up as Pro on return.
    return ListenableBuilder(
      listenable: Listenable.merge([viewModel.claimLoader, subscription.state]),
      builder: (context, _) {
        final state = viewModel.claimLoader.value;
        // A claim made here is reported as such, before the held-Pro check
        // its own refresh would otherwise trip.
        if (state case AsyncLoaded(value: final granted)) {
          return _ClaimedPro(until: granted.expiresAt);
        }
        final held = heldPro(subscription.subscriptionStatus);
        if (held != null) {
          // Pro on return from the browser claim is that claim, not Pro held
          // before: the code is spent, so it is not offered to pass on.
          return viewModel.webClaimOpened
              ? _ClaimedPro(until: held.until)
              : _AlreadyPro(until: held.until);
        }

        final mode = freeProClaimMode(
          isWeb: kIsWeb,
          platform: defaultTargetPlatform,
          presentation: subscription.purchasePresentation,
        );
        if (mode == FreeProClaimMode.none) return const SizedBox.shrink();

        if (state case AsyncError(error: final ClaimPromoCodeException e)) {
          switch (e.refusal) {
            case ClaimPromoCodeRefusal.alreadySubscribed:
              return _AlreadyPro(until: e.subscribedUntil);
            case ClaimPromoCodeRefusal.codeUnavailable:
              return _Line(
                icon: Icons.error_outline,
                color: theme.colorScheme.error,
                text: l10n.invalidDiscountCode,
              );
            case ClaimPromoCodeRefusal.failed:
              break;
          }
        }
        final failed = state is AsyncError;
        final loading = state is AsyncLoading;
        return Column(
          spacing: 10.0,
          children: [
            _Line(
              icon: Icons.card_giftcard,
              color: theme.pangea.success,
              text: l10n.freeProCodeOffer(response.claimMonths ?? 12),
            ),
            if (failed)
              _Line(
                icon: Icons.error_outline,
                color: theme.colorScheme.error,
                text: l10n.oopsSomethingWentWrong,
              ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: theme.colorScheme.primary,
                foregroundColor: theme.colorScheme.onPrimary,
              ),
              onPressed: loading
                  ? null
                  : () => mode == FreeProClaimMode.onWeb
                        ? _claimOnWeb()
                        : _claimInApp(context),
              child: loading
                  ? const SizedBox.square(
                      dimension: 18,
                      child: CircularProgressIndicator.adaptive(strokeWidth: 2),
                    )
                  : Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(
                          mode == FreeProClaimMode.onWeb
                              ? l10n.claimFreeProOnWeb
                              : l10n.claimFreePro,
                        ),
                      ],
                    ),
            ),
          ],
        );
      },
    );
  }

  void _claimInApp(BuildContext context) {
    // The user ID is read now: the refresh runs even if the page has closed.
    final userID = Matrix.of(context).client.userID;
    viewModel.claimFreePro(
      onGranted: () => MatrixState.pangeaController.subscriptionController
          .reinitialize(userID),
    );
  }

  Future<void> _claimOnWeb() async {
    // One status poll when the learner returns from the browser, the same
    // round a visit to the billing page gets.
    viewModel.webClaimOpened = true;
    // The claim happens in the browser, out of the app's sight: a cached
    // "valid" answer could offer the spent code again when the page reopens.
    await ValidatePromoCodeRepo.instance.clearCache();
    await SubscriptionManagementRepo.setLaunchedBillingPortal();
    await launchUrlString(
      webClaimUrl(Environment.frontendURL, viewModel.controller.text.trim()),
      mode: LaunchMode.externalApplication,
    );
  }
}

class _ClaimedPro extends StatelessWidget {
  final DateTime? until;
  const _ClaimedPro({required this.until});

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final until = this.until;
    return _Line(
      icon: Icons.check,
      color: Theme.of(context).pangea.success,
      text: until == null
          ? l10n.successfullySubscribed
          : l10n.freeProClaimed(DateFormatter.format(until)),
    );
  }
}

class _AlreadyPro extends StatelessWidget {
  final DateTime? until;
  const _AlreadyPro({required this.until});

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final until = this.until;
    return _Line(
      icon: Icons.info_outline,
      color: Theme.of(context).colorScheme.onSurface,
      text: until == null
          ? l10n.alreadyHavePro
          : l10n.alreadyHaveProUntil(DateFormatter.format(until)),
    );
  }
}

class _Line extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String text;

  const _Line({required this.icon, required this.color, required this.text});

  @override
  Widget build(BuildContext context) {
    return SubscriptionCard(
      child: Row(
        spacing: 10.0,
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, color: color, size: 24.0),
          Flexible(
            child: Text(text, style: TextStyle(color: color)),
          ),
        ],
      ),
    );
  }
}
