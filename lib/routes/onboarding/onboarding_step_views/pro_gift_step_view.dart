import 'package:flutter/material.dart';

import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/subscription/pro_gift/pro_gift.dart';
import 'package:fluffychat/features/subscription/pro_gift/pro_gift_notice.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/onboarding/onboarding_step_views/onboarding_star_page.dart';

/// Onboarding's closing page for an account that was given Pro: the one-time
/// notice with confetti, where the free-trial offer would be.
class ProGiftStepView extends StatefulWidget {
  final Client client;
  final List<ProGift> gifts;
  final VoidCallback forward;

  const ProGiftStepView({
    super.key,
    required this.client,
    required this.gifts,
    required this.forward,
  });

  @override
  State<ProGiftStepView> createState() => _ProGiftStepViewState();
}

class _ProGiftStepViewState extends State<ProGiftStepView> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) ProGiftNotice.celebrate(context);
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    return OnboardingStarPage(
      client: widget.client,
      pageName: l10n.proGiftTitle,
      bodyLabel: ProGiftNotice.label(l10n, widget.gifts),
      buttonLabel: l10n.letsGo,
      forward: widget.forward,
      cards: [
        OnboardingStarCard(
          padding: const EdgeInsets.all(16.0),
          child: ExcludeSemantics(child: ProGiftNotice(gifts: widget.gifts)),
        ),
        const OnboardingProFeaturesCard(),
      ],
    );
  }
}
