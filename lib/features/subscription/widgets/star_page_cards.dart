import 'package:flutter/material.dart';

import 'package:fluffychat/config/app_config.dart';
import 'package:fluffychat/config/pangea_colors.dart';
import 'package:fluffychat/features/subscription/widgets/pro_features_card.dart';

/// A surface for text over the star art, which no text sits on directly
/// (subscriptions.instructions.md § Star background).
class StarPageCard extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;

  const StarPageCard({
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

/// The Pro features card as the pages over the star art frame it.
class StarPageProFeaturesCard extends StatelessWidget {
  const StarPageProFeaturesCard({super.key});

  @override
  Widget build(BuildContext context) => ProFeaturesCard(
    titlePadding: const EdgeInsets.all(4.0),
    padding: const EdgeInsets.all(12.0),
    borderRadius: 12.0,
    frameColor: Theme.of(context).pangea.goldFixedDim,
    borderWidth: 2,
  );
}
