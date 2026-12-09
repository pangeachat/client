import 'package:flutter/material.dart';

import 'package:fluffychat/config/pangea_colors.dart';
import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/features/subscription/widgets/frame_container.dart';
import 'package:fluffychat/l10n/l10n.dart';

class _ProFeatureInfo {
  final IconData icon;
  final String text;

  const _ProFeatureInfo({required this.icon, required this.text});

  static List<_ProFeatureInfo> entries(L10n l10n) => [
    _ProFeatureInfo(
      icon: Icons.volume_up_outlined,
      text: l10n.proFeatureListening,
    ),
    _ProFeatureInfo(icon: Icons.mic_outlined, text: l10n.proFeatureSpeaking),
    _ProFeatureInfo(
      icon: Icons.phone_in_talk_outlined,
      text: l10n.proFeatureVoiceCalls,
    ),
    _ProFeatureInfo(
      icon: Icons.translate,
      text: l10n.proFeatureTranslationGrammar,
    ),
    _ProFeatureInfo(
      icon: Icons.lightbulb_outline,
      text: l10n.personalizedPracticeExercises,
    ),
    _ProFeatureInfo(icon: Icons.star_outline, text: l10n.vocabularyFlashcards),
  ];
}

class ProFeaturesCard extends StatelessWidget {
  final double borderWidth;
  final Color? frameColor;
  final Color? backgroundColor;
  final Color? foregroundColor;
  final double borderRadius;
  final EdgeInsetsGeometry padding;
  final EdgeInsetsGeometry titlePadding;

  const ProFeaturesCard({
    super.key,
    this.borderWidth = 3.0,
    this.frameColor,
    this.backgroundColor,
    this.foregroundColor,
    this.borderRadius = 24.0,
    this.padding = const EdgeInsets.all(24),
    this.titlePadding = const EdgeInsets.symmetric(
      horizontal: 20,
      vertical: 12,
    ),
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final gold = theme.pangea.goldFixedDim;
    final isColumnMode = FluffyThemes.isColumnMode(context);
    final foregroundColor = this.foregroundColor ?? theme.pangea.onGoldFixed;

    return Semantics(
      label: L10n.of(context).featuresIncludeLabel,
      container: true,
      child: FrameContainer(
        title: L10n.of(context).proFeatures,
        titleStyle:
            (isColumnMode
                    ? theme.textTheme.titleLarge
                    : theme.textTheme.titleMedium)
                ?.copyWith(fontWeight: FontWeight.bold, color: foregroundColor),
        titlePadding: titlePadding,
        frameColor: frameColor ?? gold,
        borderWidth: borderWidth,
        padding: padding,
        backgroundColor: backgroundColor ?? theme.colorScheme.surface,
        foregroundColor: foregroundColor,
        child: Column(
          spacing: 12.0,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ..._ProFeatureInfo.entries(L10n.of(context)).map(
              (e) => Row(
                spacing: 8.0,
                mainAxisSize: MainAxisSize.min,
                children: [
                  // On the surface body a gold mark reads goldGraphic; the
                  // bright fill gold belongs to the frame and its title.
                  Icon(e.icon, color: theme.pangea.goldGraphic, size: 20.0),
                  Flexible(
                    child: Semantics(
                      container: true,
                      child: Text(
                        e.text,
                        style:
                            (isColumnMode
                                    ? theme.textTheme.titleMedium
                                    : theme.textTheme.titleSmall)
                                ?.copyWith(color: theme.colorScheme.onSurface),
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
