import 'package:flutter/material.dart';

import 'package:matrix/matrix.dart';

import 'package:fluffychat/config/pangea_colors.dart';
import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/features/subscription/widgets/star_page_cards.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/onboarding/onboarding_step_views/onboarding_star_page.dart';

class FreeTrialStepView extends StatelessWidget {
  final Client client;
  final VoidCallback forward;
  const FreeTrialStepView({
    super.key,
    required this.client,
    required this.forward,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = L10n.of(context);

    final isColumnMode = FluffyThemes.isColumnMode(context);

    final mediumTextStyle = isColumnMode
        ? theme.textTheme.bodyMedium
        : theme.textTheme.bodySmall;

    final largeTextStyle = isColumnMode
        ? theme.textTheme.displayMedium
        : theme.textTheme.headlineMedium;

    final noCardTextStyle = isColumnMode
        ? theme.textTheme.titleLarge
        : theme.textTheme.titleMedium;

    return OnboardingStarPage(
      client: client,
      pageName: l10n.freeTrial,
      bodyLabel:
          '${l10n.thanksForSigningUp} ${l10n.sevenDaysFree} ${l10n.noCreditCardRequired}',
      buttonLabel: l10n.claimTrial,
      forward: forward,
      cards: [
        StarPageCard(
          child: ExcludeSemantics(
            child: Column(
              spacing: 8.0,
              children: [
                Text(
                  l10n.thanksForSigningUp,
                  style: mediumTextStyle,
                  textAlign: TextAlign.center,
                ),
                Text(
                  l10n.sevenDaysFree,
                  style: largeTextStyle?.copyWith(
                    color: theme.pangea.gold,
                    fontWeight: FontWeight.w900,
                  ),
                  textAlign: TextAlign.center,
                ),
                // Up top and large, so nobody reads the trial as asking for
                // payment.
                Text(
                  l10n.noCreditCardRequired,
                  style: noCardTextStyle?.copyWith(fontWeight: FontWeight.bold),
                  textAlign: TextAlign.center,
                ),
              ],
            ),
          ),
        ),
        const StarPageProFeaturesCard(),
        StarPageCard(
          child: Semantics(
            container: true,
            child: Text(
              l10n.manageTrialInSettings,
              textAlign: TextAlign.center,
              style: mediumTextStyle,
            ),
          ),
        ),
      ],
    );
  }
}
