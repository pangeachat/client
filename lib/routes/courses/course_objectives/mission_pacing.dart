import 'package:flutter/material.dart';

import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/features/quests/mission_due_date.dart';
import 'package:fluffychat/widgets/expandable_text.dart';

/// A Mission's soft due date from the course's own copy (content-studio), as
/// a muted chip. Shared by the full course plan's Mission headers and the
/// course page's Mission card (#9559), so the date reads the same in both.
/// The date stays after it passes; nothing is blocked or marked.
class MissionDueChip extends StatelessWidget {
  final DateTime dueAt;
  final DateTime? startAt;
  final String? timeZone;

  /// REVIEW MOCK-UP: the dates as plain text with their icon, no chip.
  final bool plain;

  const MissionDueChip({
    required this.dueAt,
    this.startAt,
    this.timeZone,
    this.plain = false,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: plain
          ? EdgeInsets.zero
          : const EdgeInsetsDirectional.fromSTEB(6.0, 2.0, 8.0, 2.0),
      decoration: plain
          ? null
          : BoxDecoration(
              color: theme.colorScheme.surfaceContainerHigh,
              borderRadius: BorderRadius.circular(8.0),
            ),
      child: Text.rich(
        TextSpan(
          children: [
            WidgetSpan(
              alignment: PlaceholderAlignment.middle,
              child: Padding(
                padding: const EdgeInsetsDirectional.only(end: 4.0),
                child: Icon(
                  Icons.event,
                  size: 14.0,
                  color: plain
                      ? theme.colorScheme.onSurface
                      : theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
            TextSpan(
              text: missionDueLabel(context, dueAt, timeZone, startAt: startAt),
            ),
          ],
        ),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: theme.textTheme.labelMedium?.copyWith(
          color: plain
              ? theme.colorScheme.onSurface
              : theme.colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }
}

/// The teacher's note for a Mission, muted with a notes icon and clamped
/// behind its own "Show more" so a long one doesn't push what follows down.
/// Inset so its icon lines up with [MissionDueChip]'s.
class MissionNoteLine extends StatelessWidget {
  final String note;

  /// Centred, for the course page's Mission card, whose statement and date
  /// are; the full plan's sections start at the edge.
  final bool centered;

  const MissionNoteLine({required this.note, this.centered = false, super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: EdgeInsets.zero,
      child: Row(
        mainAxisAlignment: centered
            ? MainAxisAlignment.center
            : MainAxisAlignment.start,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // REVIEW MOCK-UP: no leading icon, and one step under the Can-Do's
          // title in size.
          Flexible(
            fit: centered ? FlexFit.loose : FlexFit.tight,
            child: ExpandableText(
              note,
              maxLines: FluffyThemes.isColumnMode(context) ? 2 : 3,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
