import 'package:flutter/material.dart';

import 'package:material_symbols_icons/symbols.dart';

import 'package:fluffychat/config/app_config.dart';
import 'package:fluffychat/config/pangea_colors.dart';
import 'package:fluffychat/features/analytics/construct_identifier.dart';
import 'package:fluffychat/features/analytics/construct_type_enum.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/construct_analytics_details/learning_skills_enum.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/analytics_practice_session_model.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/practice_skills_store.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/practice_start_emojis.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/practice_start_grammar_icons.dart';
import 'package:fluffychat/routes/chat/toolbar/practice_exercises/practice_exercise_type_enum.dart';

/// What a fresh practice session shows before its clock starts: how many
/// words or grammar points it practices, those words' emojis or those grammar
/// points' icons, the exercise-type tiles, and one big Start. See
/// practice-exercises.instructions.md, "Start page".
class PracticeStartPage extends StatelessWidget {
  final ConstructTypeEnum type;
  final int count;

  /// The words whose emojis the row shows; empty for grammar.
  final List<ConstructIdentifier> emojiWords;
  final bool offline;

  /// Whether the session practices one course goal's or one activity
  /// session's words. Those the learner has not used practice meanings only.
  final bool scoped;

  /// The exercise types on, and those the session has words for.
  final Set<LearningSkillsEnum> skills;
  final Set<LearningSkillsEnum> availableSkills;
  final ValueChanged<Set<LearningSkillsEnum>> onSkillsChanged;

  /// The grammar points whose icons the row shows; empty for vocab.
  final List<AnalyticsPracticeTarget> grammarPoints;

  /// The grammar exercise types on, and those the session has material for.
  final Set<PracticeExerciseTypeEnum> grammarTypes;
  final Set<PracticeExerciseTypeEnum> availableGrammarTypes;
  final ValueChanged<Set<PracticeExerciseTypeEnum>>? onGrammarTypesChanged;
  final VoidCallback onStart;

  const PracticeStartPage({
    required this.type,
    required this.count,
    required this.emojiWords,
    required this.offline,
    this.scoped = false,
    required this.skills,
    required this.availableSkills,
    required this.onSkillsChanged,
    this.grammarPoints = const [],
    this.grammarTypes = const {},
    this.availableGrammarTypes = const {},
    this.onGrammarTypesChanged,
    required this.onStart,
    super.key,
  });

  /// At least one type stays on.
  static void _toggle<T>(
    Set<T> current,
    T type,
    bool on,
    ValueChanged<Set<T>>? onChanged,
  ) {
    final next = {...current};
    on ? next.add(type) : next.remove(type);
    if (next.isEmpty) return;
    onChanged?.call(next);
  }

  /// Why [skill] cannot be turned on, shown on its tile on hover and on tap
  /// (Will, 2026-12-13). Offline offers meaning only, and so does a goal's or
  /// an activity's practice when none of its words can be spoken, since every
  /// word the learner has used can be. Past those, a type is off because every
  /// word that takes it had it in the last 24 hours.
  String _unavailableReason(L10n l10n) => offline
      ? l10n.practiceSkillNeedsConnection
      : scoped && !availableSkills.contains(LearningSkillsEnum.speaking)
      ? l10n.practiceSkillMeaningOnly
      : l10n.practiceSkillPausedToday;

  /// Why a grammar [type] cannot be turned on. Offline, grammar names need
  /// grammar labels saved on this device; otherwise the session found
  /// nothing of that type to practice, whether never met or practiced in the
  /// last 24 hours.
  String _grammarUnavailableReason(L10n l10n, PracticeExerciseTypeEnum type) =>
      offline && type == PracticeExerciseTypeEnum.grammarCategory
      ? l10n.practiceSkillNeedsConnection
      : l10n.practiceGrammarTypeNothingNow;

  static IconData _grammarIcon(PracticeExerciseTypeEnum type) =>
      type == PracticeExerciseTypeEnum.grammarError
      ? PracticeStartGrammarIcons.correctionIcon
      : Symbols.category;

  static String _grammarLabel(L10n l10n, PracticeExerciseTypeEnum type) =>
      type == PracticeExerciseTypeEnum.grammarError
      ? l10n.practiceCorrectionReview
      : l10n.practiceGrammarName;

  /// The session's exercise-type tiles, side by side.
  Widget _typeTiles(BuildContext context, L10n l10n) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 16.0),
    child: Semantics(
      container: true,
      label: l10n.practiceStartExerciseTypes,
      child: Row(
        spacing: 12.0,
        children: type == ConstructTypeEnum.vocab
            ? [
                for (final skill in PracticeSkillsStore.vocabSkills)
                  Expanded(
                    child: PracticeSkillTile(
                      icon: skill.icon,
                      // Reading practice asks what a word means, so its
                      // tile says Meaning (Will, 2026-12-13); the others
                      // keep their skill names.
                      label: skill == LearningSkillsEnum.reading
                          ? l10n.meaning
                          : skill.tooltip(context),
                      selected: skills.contains(skill),
                      onChanged: availableSkills.contains(skill)
                          ? (on) => _toggle(skills, skill, on, onSkillsChanged)
                          : null,
                      unavailableReason: _unavailableReason(l10n),
                    ),
                  ),
              ]
            : [
                for (final grammarType in PracticeSkillsStore.grammarTypes)
                  Expanded(
                    child: PracticeSkillTile(
                      icon: _grammarIcon(grammarType),
                      label: _grammarLabel(l10n, grammarType),
                      selected: grammarTypes.contains(grammarType),
                      onChanged:
                          availableGrammarTypes.contains(grammarType) &&
                              onGrammarTypesChanged != null
                          ? (on) => _toggle(
                              grammarTypes,
                              grammarType,
                              on,
                              onGrammarTypesChanged,
                            )
                          : null,
                      unavailableReason: _grammarUnavailableReason(
                        l10n,
                        grammarType,
                      ),
                    ),
                  ),
              ],
      ),
    ),
  );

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
                        // Always there, at one height, so a tile change
                        // never moves the page (Will, 2026-12-14).
                        if (type == ConstructTypeEnum.vocab)
                          PracticeStartEmojis(
                            words: emojiWords,
                            offline: offline,
                          )
                        else
                          PracticeStartGrammarIcons(
                            points: grammarPoints,
                            offline: offline,
                          ),
                      ],
                    ),
                    _typeTiles(context, l10n),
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
  final IconData icon;
  final String label;
  final bool selected;

  /// Null when the type cannot be changed.
  final ValueChanged<bool>? onChanged;

  /// Why the type cannot be turned on, read only while [onChanged] is null.
  final String unavailableReason;

  const PracticeSkillTile({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onChanged,
    required this.unavailableReason,
    super.key,
  });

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
      label: label,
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
                        Icon(icon, size: 32.0, color: scheme.onSurfaceVariant),
                        Text(
                          label,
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
