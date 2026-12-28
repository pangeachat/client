import 'package:flutter/material.dart';

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/courses/course_objectives/rounded_mark.dart';

/// The learner's own star for a Mission, whatever a course asks for (#10087),
/// drawn like the course page's: light grey until it is lit, then gold.
class MissionStar extends StatelessWidget {
  /// How many stars it stands for: lit from the first, with their number in a
  /// badge from the second.
  final int stars;
  final double size;

  const MissionStar({required this.stars, required this.size, super.key});

  /// What the learner's [stars] for a Mission read as, or null for none.
  static String? labelFor(int stars, L10n l10n) => switch (stars) {
    <= 0 => null,
    1 => l10n.missionStarEarned,
    _ => '${l10n.missionStarEarned} $stars',
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = L10n.of(context);
    return Semantics(
      label: labelFor(stars, l10n),
      child: ExcludeSemantics(
        child: SizedBox.square(
          dimension: size,
          child: Badge(
            isLabelVisible: stars > 1,
            label: Text('$stars'),
            backgroundColor: theme.colorScheme.primary,
            textColor: theme.colorScheme.onPrimary,
            largeSize: MediaQuery.textScalerOf(context).scale(16.0),
            child: RoundedMark.star(context, lit: stars > 0, size: size),
          ),
        ),
      ),
    );
  }
}
