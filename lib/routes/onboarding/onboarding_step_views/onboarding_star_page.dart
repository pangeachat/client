import 'package:flutter/material.dart';

import 'package:matrix/matrix.dart';

import 'package:fluffychat/config/app_config.dart';
import 'package:fluffychat/config/pangea_colors.dart';
import 'package:fluffychat/features/subscription/widgets/pro_features_card.dart';
import 'package:fluffychat/features/subscription/widgets/star_background.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/onboarding/onboarding_account_line.dart';
import 'package:fluffychat/routes/onboarding/onboarding_page_group.dart';
import 'package:fluffychat/routes/onboarding/onboarding_step_views/onboarding_forward_button.dart';
import 'package:fluffychat/routes/onboarding/onboarding_step_views/onboarding_step_body.dart';

/// The layout of onboarding's closing pages, the free-trial offer and the
/// notice of given Pro: cards over the star art with one forward button.
/// Each of [cards] brings its own background, since no text sits on the art
/// (subscriptions.instructions.md § Star background).
class OnboardingStarPage extends StatelessWidget {
  final Client client;

  /// Names the page for a screen reader.
  final String pageName;

  /// What the cards say, read as one group.
  final String bodyLabel;
  final List<Widget> cards;
  final String buttonLabel;
  final VoidCallback forward;

  const OnboardingStarPage({
    super.key,
    required this.client,
    required this.pageName,
    required this.bodyLabel,
    required this.cards,
    required this.buttonLabel,
    required this.forward,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    return OnboardingPageGroup(
      label: l10n.pageLabel(pageName),
      child: Scaffold(
        appBar: AppBar(
          centerTitle: true,
          title: Semantics(
            container: true,
            child: Text(
              l10n.welcomeToPangeaChat,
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
                  const StarBackground(reachesScreenBottom: true),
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
                                label: bodyLabel,
                                scrollable: true,
                                child: Column(spacing: 16.0, children: cards),
                              ),
                            ),
                          ),
                          Semantics(
                            container: true,
                            child: OnboardingForwardButton(
                              onPressed: forward,
                              label: buttonLabel,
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

/// A card on [OnboardingStarPage]: a surface for text over the star art.
class OnboardingStarCard extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;

  const OnboardingStarCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(2.0),
  });

  @override
  Widget build(BuildContext context) => Container(
    padding: padding,
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.surface,
      borderRadius: BorderRadius.circular(AppConfig.borderRadius),
    ),
    child: child,
  );
}

/// The Pro features card as the closing pages frame it.
class OnboardingProFeaturesCard extends StatelessWidget {
  const OnboardingProFeaturesCard({super.key});

  @override
  Widget build(BuildContext context) => ProFeaturesCard(
    titlePadding: const EdgeInsets.all(4.0),
    padding: const EdgeInsets.all(12.0),
    borderRadius: 12.0,
    frameColor: Theme.of(context).pangea.goldFixedDim,
    borderWidth: 2,
  );
}
