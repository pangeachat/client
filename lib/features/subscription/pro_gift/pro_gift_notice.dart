import 'package:flutter/material.dart';

import 'package:fluffychat/config/pangea_colors.dart';
import 'package:fluffychat/features/subscription/pro_gift/pro_gift.dart';
import 'package:fluffychat/features/subscription/widgets/star_background.dart';
import 'package:fluffychat/features/subscription/widgets/star_page_cards.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/widgets/star_rain_widget.dart';

/// What the one-time notice says: the account has Pro, who gave it and until
/// when, a pair of lines for each gift. It draws no background, so whatever
/// holds it puts it on a card (subscriptions.instructions.md § Star
/// background).
class ProGiftNotice extends StatelessWidget {
  final List<ProGift> gifts;

  const ProGiftNotice({super.key, required this.gifts});

  /// One confetti overlay, whichever surface announces.
  static const String confettiKey = "pro-gift-star-rain";

  static void celebrate(BuildContext context) =>
      StarRainWidget.show(context, confettiKey);

  /// The whole notice as one sentence group, for a screen reader.
  static String label(L10n l10n, List<ProGift> gifts) => [
    l10n.proGiftTitle,
    for (final gift in gifts) ...[gift.giver.line(l10n), gift.endLine(l10n)],
  ].join(' ');

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final theme = Theme.of(context);
    return Column(
      spacing: 8.0,
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(Icons.star_rounded, size: 48.0, color: theme.pangea.gold),
        Text(
          l10n.proGiftTitle,
          textAlign: TextAlign.center,
          style: theme.textTheme.headlineSmall?.copyWith(
            fontWeight: FontWeight.w900,
          ),
        ),
        for (final gift in gifts) ...[
          Text(
            gift.giver.line(l10n),
            textAlign: TextAlign.center,
            style: theme.textTheme.titleMedium,
          ),
          Text(
            gift.endLine(l10n),
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium,
          ),
        ],
      ],
    );
  }
}

/// The notice as both surfaces show it, onboarding's closing page and the
/// dialog over the app: what was given, on a card, above what Pro includes.
/// Whatever holds it draws the star art behind.
class ProGiftCards extends StatelessWidget {
  final List<ProGift> gifts;

  const ProGiftCards({super.key, required this.gifts});

  @override
  Widget build(BuildContext context) => Column(
    spacing: 16.0,
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      StarPageCard(
        padding: const EdgeInsets.all(16.0),
        child: ExcludeSemantics(child: ProGiftNotice(gifts: gifts)),
      ),
      const StarPageProFeaturesCard(),
    ],
  );
}

/// The notice over the app, for an account past onboarding.
class ProGiftDialog extends StatelessWidget {
  final List<ProGift> gifts;

  const ProGiftDialog({super.key, required this.gifts});

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final theme = Theme.of(context);
    return Dialog(
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16.0)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: Stack(
          children: [
            const Positioned.fill(child: StarBackground()),
            // The button stays in sight below the cards, which scroll when
            // the screen is too short for them.
            // Room around the cards, so the stars show (subscriptions doc,
            // Star background).
            Padding(
              padding: const EdgeInsets.all(24.0),
              child: Column(
                spacing: 16.0,
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Flexible(
                    child: SingleChildScrollView(
                      // The route's primary scroll view, so the arrow and
                      // page keys scroll the cards with focus on the button.
                      primary: true,
                      // Names the dialog for a screen reader when it opens,
                      // except on iOS, as in AlertDialog.
                      child: Semantics(
                        namesRoute: theme.platform != TargetPlatform.iOS,
                        container: true,
                        label: ProGiftNotice.label(l10n, gifts),
                        child: ProGiftCards(gifts: gifts),
                      ),
                    ),
                  ),
                  ElevatedButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: Text(l10n.gotIt),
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
