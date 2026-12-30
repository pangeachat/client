import 'package:flutter/material.dart';

import 'package:material_symbols_icons/symbols.dart';

import 'package:fluffychat/features/analytics/xp_values.dart';
import 'package:fluffychat/features/quests/quest_progression_resolver.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/widgets/translating_title.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/construct_analytics_details/learning_skills_enum.dart';
import 'package:fluffychat/routes/courses/course_objectives/mission_star.dart';
import 'package:fluffychat/routes/courses/course_objectives/mission_xp_ring.dart';

/// The top of the page: the learner's stars and the statement, then the ring of
/// XP toward what the course asks for, with what's left to the first star and
/// where the XP came from — conversation (goals named within it) and practice,
/// the same two golds as every Mission meter — then the same XP by skill
/// (#9559).
class ObjectiveHero extends StatelessWidget {
  final String statement;

  /// [statement] is still the original and its translation is on its way.
  final bool translating;
  final MissionProgress? progress;

  /// The learner's stars for it, whatever the course asks for (#10087).
  final int stars;

  /// The most XP the learner has had on it, which is what stars count.
  final int bestXp;

  /// The Mission's XP by the skill it exercised; goals are in none of them.
  final Map<LearningSkillsEnum, int> skillXp;

  const ObjectiveHero({
    required this.statement,
    this.translating = false,
    required this.progress,
    required this.stars,
    required this.bestXp,
    required this.skillXp,
    super.key,
  });

  /// The four skills, in the order a teacher lists them. XP no skill claims,
  /// such as a practice bonus, is in the total and has no tile.
  static const List<LearningSkillsEnum> _skills = [
    LearningSkillsEnum.speaking,
    LearningSkillsEnum.hearing,
    LearningSkillsEnum.writing,
    LearningSkillsEnum.reading,
  ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final l10n = L10n.of(context);
    final palette = MissionRingPalette.of(context);
    final progress = this.progress;
    final breakdown = progress?.breakdown ?? MissionXpBreakdown.zero;
    // A star comes every [kXpPerStar] without limit, so the ring counts
    // toward the next one and starts over at each.
    final towardNext = (bestXp - stars * kXpPerStar).clamp(0, kXpPerStar);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 20.0,
      children: [
        // The Can-Dos list's row, a size up: the ring and star, then the
        // Can-Do over its count toward the next star.
        Row(
          spacing: 16.0,
          children: [
            Semantics(
              label: MissionStar.labelFor(stars, l10n),
              child: ExcludeSemantics(
                child: MissionXpRing(
                  size: 76.0,
                  strokeWidth: 9.0,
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
                    size: 46.0,
                    countOnStar: true,
                  ),
                ),
              ),
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 4.0,
                children: [
                  TranslatingTitle(
                    statement,
                    translating: translating,
                    style: theme.textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w800,
                      height: 1.15,
                    ),
                  ),
                  if (progress != null)
                    Text(
                      l10n.xpToNextStar(towardNext, kXpPerStar),
                      style: theme.textTheme.labelLarge?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
        // Everything earned on the Can-Do, apart from the ring's count toward
        // the next star: by where it was earned, then by skill.
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 8.0,
          children: [
            Row(
              spacing: 8.0,
              children: [
                Expanded(
                  child: _XpTile(
                    icon: Icons.forum_outlined,
                    name: l10n.missionConversation,
                    xp: breakdown.conversation,
                  ),
                ),
                Expanded(
                  child: _XpTile(
                    icon: Symbols.fitness_center,
                    name: l10n.practice,
                    xp: breakdown.practice,
                  ),
                ),
              ],
            ),
            Row(
              spacing: 8.0,
              children: [
                for (final skill in _skills)
                  Expanded(
                    child: _XpTile(
                      icon: skill.icon,
                      name: skill.tooltip(context),
                      xp: skillXp[skill] ?? 0,
                    ),
                  ),
              ],
            ),
          ],
        ),
      ],
    );
  }
}

/// One share of the Can-Do's XP: its icon, its name and the number, on a
/// quiet tile.
class _XpTile extends StatelessWidget {
  final IconData icon;
  final String name;
  final int xp;

  const _XpTile({required this.icon, required this.name, required this.xp});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final l10n = L10n.of(context);
    final amount = l10n.xpAmount(xp);
    return Semantics(
      label: '$name, $amount',
      child: ExcludeSemantics(
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: scheme.surfaceContainerHigh,
            borderRadius: const BorderRadius.all(Radius.circular(12.0)),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: 6.0,
              vertical: 10.0,
            ),
            child: Column(
              spacing: 4.0,
              children: [
                Icon(icon, size: 20.0, color: scheme.onSurfaceVariant),
                Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: scheme.onSurfaceVariant,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                Text(
                  amount,
                  maxLines: 1,
                  style: theme.textTheme.labelLarge?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
