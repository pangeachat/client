import 'package:flutter/material.dart';

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/world/world_map_ranking.dart';

/// The start page's rating, at the end of its credit row: a NEW pill while the
/// activity has fewer than [kNewRatingThreshold] ratings, then a thumbs-up icon
/// and the percentage of raters who gave a thumbs up. The thumb, not a ring or
/// dial, is what reads as "share of thumbs up" (#8088): a ring at 0% looked like
/// an empty progress meter. What it means and where it shows:
/// activity-start-page.instructions.md, "The top of the page".
class ActivityRatingMeter extends StatelessWidget {
  /// Up-fraction 0..1, null when the read path didn't carry it.
  final double? average;
  final int? count;

  const ActivityRatingMeter({super.key, this.average, this.count});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    if (isNewActivity(count)) {
      return Tooltip(
        message: L10n.of(context).newActivityBadge,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
          decoration: BoxDecoration(
            color: theme.colorScheme.primaryContainer,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Text(
            L10n.of(context).newActivityBadge,
            style: theme.textTheme.labelSmall?.copyWith(
              color: theme.colorScheme.onPrimaryContainer,
              fontWeight: FontWeight.bold,
            ),
          ),
        ),
      );
    }

    final clamped = (average ?? 0.0).clamp(0.0, 1.0);
    final percent = (clamped * 100).round();

    return Tooltip(
      message: L10n.of(context).activityRatingMeterLabel(percent, count!),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 4.0,
        children: [
          Icon(Icons.thumb_up, size: 18.0, color: theme.colorScheme.primary),
          Text(
            "$percent%",
            style: theme.textTheme.labelLarge?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}
