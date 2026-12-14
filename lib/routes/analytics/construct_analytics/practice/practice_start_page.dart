import 'package:flutter/material.dart';

import 'package:fluffychat/config/app_config.dart';
import 'package:fluffychat/config/pangea_colors.dart';
import 'package:fluffychat/features/analytics/construct_identifier.dart';
import 'package:fluffychat/features/analytics/construct_type_enum.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/construct_analytics_details/learning_skills_enum.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/practice_skills_store.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/practice_start_emojis.dart';

/// What a fresh practice session shows before its clock starts: how many
/// words or grammar points it practices, those words' emojis, the
/// exercise-type chips for vocab, and one big Start. See
/// practice-exercises.instructions.md, "Start page".
class PracticeStartPage extends StatelessWidget {
  final ConstructTypeEnum type;
  final int count;

  /// The words whose emojis the row shows; empty for grammar.
  final List<ConstructIdentifier> emojiWords;
  final bool offline;

  /// Whether the session practices one course goal's words, which practice
  /// meanings only.
  final bool goalPractice;

  /// The exercise types on, and those the session has words for.
  final Set<LearningSkillsEnum> skills;
  final Set<LearningSkillsEnum> availableSkills;
  final ValueChanged<Set<LearningSkillsEnum>> onSkillsChanged;
  final VoidCallback onStart;

  const PracticeStartPage({
    required this.type,
    required this.count,
    required this.emojiWords,
    required this.offline,
    this.goalPractice = false,
    required this.skills,
    required this.availableSkills,
    required this.onSkillsChanged,
    required this.onStart,
    super.key,
  });

  /// At least one type stays on.
  void _toggle(LearningSkillsEnum skill, bool on) {
    final next = {...skills};
    on ? next.add(skill) : next.remove(skill);
    if (next.isEmpty) return;
    onSkillsChanged(next);
  }

  /// Why [skill] cannot be turned on, shown on its tile on hover and on tap
  /// (Will, 2026-12-13). Offline and goal practice offer meaning only; past
  /// those, a type is off because every word had it in the last 24 hours.
  String _unavailableReason(L10n l10n) => offline
      ? l10n.practiceSkillNeedsConnection
      : goalPractice
      ? l10n.practiceSkillMeaningOnly
      : l10n.practiceSkillPausedToday;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = L10n.of(context);
    // The words and the exercise types share the height evenly, so the page
    // fills a tall panel instead of bunching in its middle; a panel too short
    // for them scrolls. Start sits at the foot, full width, where an
    // exercise keeps its Continue (Will, 2026-12-13).
    return Column(
      children: [
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) => SingleChildScrollView(
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  minWidth: constraints.maxWidth,
                  minHeight: constraints.maxHeight,
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        MergeSemantics(
                          child: Column(
                            spacing: 4.0,
                            children: [
                              Text(
                                '$count',
                                style: theme.textTheme.displayLarge?.copyWith(
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                              Text(
                                type == ConstructTypeEnum.vocab
                                    ? l10n.practiceStartWordCount(count)
                                    : l10n.practiceStartGrammarCount(count),
                                textAlign: TextAlign.center,
                                style: theme.textTheme.titleMedium?.copyWith(
                                  color: theme.colorScheme.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        ),
                        // Below the count, which they illustrate (Will,
                        // 2026-12-13).
                        if (emojiWords.isNotEmpty)
                          PracticeStartEmojis(
                            words: emojiWords,
                            offline: offline,
                          ),
                      ],
                    ),
                    if (type == ConstructTypeEnum.vocab)
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16.0),
                        child: Semantics(
                          container: true,
                          label: l10n.practiceStartExerciseTypes,
                          child: Row(
                            spacing: 12.0,
                            children: [
                              for (final skill
                                  in PracticeSkillsStore.vocabSkills)
                                Expanded(
                                  child: PracticeSkillTile(
                                    skill: skill,
                                    selected: skills.contains(skill),
                                    onChanged: availableSkills.contains(skill)
                                        ? (on) => _toggle(skill, on)
                                        : null,
                                    unavailableReason: _unavailableReason(l10n),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.all(16.0),
          // Full width like an exercise's Continue, but filled in the primary
          // colour, taller and with a play mark: it is the page's one action
          // (Will, 2026-12-13).
          child: SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: onStart,
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(56.0),
                textStyle: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.bold,
                ),
                elevation: 3.0,
              ),
              icon: const Icon(Icons.play_arrow_rounded, size: 28.0),
              label: Text(l10n.start),
            ),
          ),
        ),
      ],
    );
  }
}

/// One exercise type on the start page: a tile with its icon over its name,
/// and a check in its corner, so it reads as one of several to turn on and
/// off. Its colours are the dashboard's course access cards: the page behind
/// it, a hairline edge, and success green when on (Will, 2026-12-13). A type the session has no words for is dimmed and cannot be turned
/// on (practice-exercises.instructions.md, "Start page").
class PracticeSkillTile extends StatelessWidget {
  final LearningSkillsEnum skill;
  final bool selected;

  /// Null when the type cannot be changed.
  final ValueChanged<bool>? onChanged;

  /// Why the type cannot be turned on, read only while [onChanged] is null.
  final String unavailableReason;

  const PracticeSkillTile({
    required this.skill,
    required this.selected,
    required this.onChanged,
    required this.unavailableReason,
    super.key,
  });

  /// The type's name here. Reading practice asks what a word means, so its
  /// tile says Meaning (Will, 2026-12-13); the others keep their skill names.
  String _label(BuildContext context) => skill == LearningSkillsEnum.reading
      ? L10n.of(context).meaning
      : skill.tooltip(context);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final enabled = onChanged != null;
    final on = selected && enabled;
    final radius = BorderRadius.circular(AppConfig.borderRadius);
    final success = theme.pangea.successGraphic;
    final tile = Semantics(
      checked: on,
      enabled: enabled,
      label: _label(context),
      hint: enabled ? null : unavailableReason,
      // The children's own tap is excluded with them, so the toggle is
      // given here for screen readers.
      onTap: enabled ? () => onChanged!(!selected) : null,
      excludeSemantics: true,
      child: Opacity(
        opacity: enabled ? 1.0 : 0.5,
        child: Material(
          color: scheme.surface,
          shape: RoundedRectangleBorder(
            borderRadius: radius,
            side: BorderSide(
              color: on ? success : scheme.outlineVariant,
              width: on ? 1.5 : 1.0,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: enabled ? () => onChanged!(!selected) : null,
            child: Stack(
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(
                    vertical: 16.0,
                    horizontal: 8.0,
                  ),
                  child: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      spacing: 8.0,
                      children: [
                        Icon(
                          skill.icon,
                          size: 32.0,
                          color: scheme.onSurfaceVariant,
                        ),
                        Text(
                          _label(context),
                          textAlign: TextAlign.center,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleSmall?.copyWith(
                            color: scheme.onSurface,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                Positioned(
                  top: 6.0,
                  right: 6.0,
                  child: Icon(
                    on ? Icons.check_circle_outline : Icons.circle_outlined,
                    size: 20.0,
                    color: on ? success : scheme.outlineVariant,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (enabled) return tile;
    // A dimmed type says why on hover, and on a tap, which a phone has no
    // hover for.
    return Tooltip(
      message: unavailableReason,
      triggerMode: TooltipTriggerMode.tap,
      child: tile,
    );
  }
}
