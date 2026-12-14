import 'package:flutter/material.dart';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/config/app_config.dart';
import 'package:fluffychat/config/pangea_colors.dart';
import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/features/subscription/subscription_constants.dart';
import 'package:fluffychat/features/subscription/widgets/pro_features_card.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/onboarding/onboarding_account_line.dart';
import 'package:fluffychat/routes/onboarding/onboarding_page_group.dart';
import 'package:fluffychat/routes/onboarding/onboarding_step_views/onboarding_forward_button.dart';
import 'package:fluffychat/routes/onboarding/onboarding_step_views/onboarding_step_body.dart';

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
    final gold = theme.pangea.goldFixedDim;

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

    return OnboardingPageGroup(
      label: L10n.of(context).pageLabel(L10n.of(context).freeTrial),
      child: Scaffold(
        appBar: AppBar(
          centerTitle: true,
          title: Semantics(
            container: true,
            child: Text(
              L10n.of(context).welcomeToPangeaChat,
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
          ),
          automaticallyImplyLeading: false,
        ),
        // Under the bar, as on the other onboarding pages, where the line can
        // grow with large text.
        body: Column(
          children: [
            OnboardingAccountLine(client: client),
            Expanded(
              child: Stack(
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
                  Center(
                    child: Container(
                      // Matches the wizard shell in onboarding_page.dart.
                      width: double.infinity,
                      constraints: const BoxConstraints(maxWidth: 600.0),
                      padding: const EdgeInsets.only(
                        left: 16.0,
                        right: 16.0,
                        bottom: 20.0,
                      ),
                      child: Column(
                        children: [
                          Expanded(
                            child: Center(
                              child: OnboardingStepBody(
                                label:
                                    '${L10n.of(context).thanksForSigningUp} ${L10n.of(context).sevenDaysFree} ${L10n.of(context).noCreditCardRequired}',
                                scrollable: true,
                                child: Column(
                                  children: [
                                    Column(
                                      spacing: 16.0,
                                      children: [
                                        Container(
                                          padding: EdgeInsets.all(2.0),
                                          decoration: BoxDecoration(
                                            color: theme.colorScheme.surface,
                                            borderRadius: BorderRadius.circular(
                                              AppConfig.borderRadius,
                                            ),
                                          ),
                                          child: ExcludeSemantics(
                                            child: Column(
                                              spacing: 8.0,
                                              children: [
                                                Text(
                                                  L10n.of(
                                                    context,
                                                  ).thanksForSigningUp,
                                                  style: mediumTextStyle,
                                                  textAlign: TextAlign.center,
                                                ),
                                                Text(
                                                  L10n.of(
                                                    context,
                                                  ).sevenDaysFree,
                                                  style: largeTextStyle
                                                      ?.copyWith(
                                                        color:
                                                            theme.pangea.gold,
                                                        fontWeight:
                                                            FontWeight.w900,
                                                      ),
                                                  textAlign: TextAlign.center,
                                                ),
                                                // Up top and large, so nobody reads
                                                // the trial as asking for payment.
                                                Text(
                                                  L10n.of(
                                                    context,
                                                  ).noCreditCardRequired,
                                                  style: noCardTextStyle
                                                      ?.copyWith(
                                                        fontWeight:
                                                            FontWeight.bold,
                                                      ),
                                                  textAlign: TextAlign.center,
                                                ),
                                              ],
                                            ),
                                          ),
                                        ),
                                        ProFeaturesCard(
                                          titlePadding: const EdgeInsets.all(
                                            4.0,
                                          ),
                                          padding: const EdgeInsets.all(12.0),
                                          borderRadius: 12.0,
                                          frameColor: gold,
                                          borderWidth: 2,
                                        ),
                                        Container(
                                          padding: EdgeInsets.all(2.0),
                                          decoration: BoxDecoration(
                                            color: theme.colorScheme.surface,
                                            borderRadius: BorderRadius.circular(
                                              AppConfig.borderRadius,
                                            ),
                                          ),
                                          child: Semantics(
                                            container: true,
                                            child: Text(
                                              L10n.of(
                                                context,
                                              ).manageTrialInSettings,
                                              textAlign: TextAlign.center,
                                              style: mediumTextStyle,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                          Semantics(
                            container: true,
                            child: OnboardingForwardButton(
                              onPressed: forward,
                              label: L10n.of(context).claimTrial,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
