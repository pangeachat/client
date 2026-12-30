import 'package:flutter/material.dart';

import 'package:go_router/go_router.dart';
import 'package:shimmer/shimmer.dart';

import 'package:fluffychat/features/analytics/xp_values.dart';
import 'package:fluffychat/features/navigation/workspace_nav.dart';
import 'package:fluffychat/features/quests/quest_progression_resolver.dart';
import 'package:fluffychat/features/quests/repo/quest_repo.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/widgets/translating_title.dart';
import 'package:fluffychat/routes/courses/course_objectives/mission_star.dart';
import 'package:fluffychat/routes/courses/course_objectives/mission_xp_ring.dart';

/// One can-do as a self-contained unit (#9420): a gold ring of its XP over the
/// course's threshold with the learner's stars for it inside, the statement
/// and that XP. A
/// tap opens its detail page beside the list, as a word opens from the vocab
/// list; Practice is the detail page's main action (#9559).
class MissionTile extends StatelessWidget {
  final QuestObjectiveGroup group;
  final MissionProgress? progress;

  /// The learner's stars for it, whatever the course asks for (#10087).
  final int stars;

  /// The most XP the learner has had on it, which is what stars count.
  final int bestXp;

  /// The course this tile's numbers come from, so its detail page shows the
  /// same course (#9559).
  final String courseId;
  final bool selected;

  const MissionTile({
    required this.group,
    required this.progress,
    required this.stars,
    required this.bestXp,
    required this.courseId,
    required this.selected,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final l10n = L10n.of(context);
    final palette = MissionRingPalette.of(context);
    final radius = BorderRadius.circular(20.0);
    // A star comes every [kXpPerStar] and the ring starts over, so the row
    // counts toward the next one, not toward what a course asks for.
    final towardNext = (bestXp - stars * kXpPerStar).clamp(0, kXpPerStar);

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6.0),
      child: Semantics(
        button: true,
        selected: selected,
        label: [
          group.objective.objective,
          if (group.translating) l10n.translatingLabel,
          l10n.xpToNextStar(towardNext, kXpPerStar),
          ?MissionStar.labelFor(stars, l10n),
        ].join(', '),
        child: Material(
          color: scheme.surface,
          shape: RoundedRectangleBorder(
            borderRadius: radius,
            side: BorderSide(
              color: selected ? scheme.primary : scheme.outlineVariant,
              width: selected ? 2.0 : 1.5,
            ),
          ),
          child: InkWell(
            borderRadius: radius,
            onTap: () => context.go(
              WorkspaceNav.openObjectiveDetail(
                GoRouterState.of(context).uri,
                group.objective.id,
                courseId: courseId,
              ),
            ),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12.0, 12.0, 4.0, 12.0),
              child: Row(
                spacing: 12.0,
                children: [
                  ExcludeSemantics(
                    child: MissionXpRing(
                      size: 60.0,
                      strokeWidth: 7.0,
                      trackColor: palette.track,
                      gapColor: scheme.surface,
                      segments: [
                        MissionXpRingSegment(
                          fraction: towardNext / kXpPerStar,
                          color: palette.conversation,
                        ),
                      ],
                      child: MissionStar(
                        stars: stars,
                        size: 38.0,
                        countOnStar: true,
                      ),
                    ),
                  ),
                  Expanded(
                    child: ExcludeSemantics(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        spacing: 4.0,
                        children: [
                          TranslatingTitle(
                            group.objective.objective,
                            translating: group.translating,
                            maxLines: 3,
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          Text(
                            l10n.xpToNextStar(towardNext, kXpPerStar),
                            style: theme.textTheme.labelMedium?.copyWith(
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  ExcludeSemantics(
                    child: Icon(
                      Icons.chevron_right_rounded,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A [MissionTile] before its Can-Do is known: the same card, ring and two
/// lines at the loaded row's size, shimmering, so the list that lands takes
/// each row's place without moving anything.
class MissionTileSkeleton extends StatelessWidget {
  const MissionTileSkeleton({super.key});

  /// Enough rows to fill a tall panel; how many Can-Dos there are is not
  /// known until they load.
  static const int rows = 8;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final scaler = MediaQuery.textScalerOf(context);
    final color = scheme.surfaceContainerHigh;
    Widget line(TextStyle? style, double widthFactor) => SizedBox(
      // The line's own height, so the two lines stand where the text will.
      height: scaler.scale((style?.fontSize ?? 14.0) * (style?.height ?? 1.4)),
      child: FractionallySizedBox(
        widthFactor: widthFactor,
        alignment: AlignmentDirectional.centerStart,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 3.0),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: color,
              borderRadius: BorderRadius.circular(4.0),
            ),
          ),
        ),
      ),
    );

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6.0),
      child: Material(
        color: scheme.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20.0),
          side: BorderSide(color: scheme.outlineVariant, width: 1.5),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12.0, 12.0, 4.0, 12.0),
          child: Shimmer.fromColors(
            baseColor: color,
            highlightColor: scheme.surfaceContainerHighest,
            child: Row(
              spacing: 12.0,
              children: [
                Container(
                  width: 60.0,
                  height: 60.0,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(color: color, width: 7.0),
                  ),
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 4.0,
                    children: [
                      line(theme.textTheme.titleSmall, 0.7),
                      line(theme.textTheme.labelMedium, 0.4),
                    ],
                  ),
                ),
                // The chevron's own width, so the lines end where they will.
                const SizedBox(width: 24.0),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
