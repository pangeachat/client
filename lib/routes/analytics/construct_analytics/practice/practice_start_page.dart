import 'dart:math';

import 'package:flutter/material.dart';

import 'package:collection/collection.dart';
import 'package:material_symbols_icons/symbols.dart';

import 'package:fluffychat/config/app_config.dart';
import 'package:fluffychat/config/pangea_colors.dart';
import 'package:fluffychat/features/analytics/construct_identifier.dart';
import 'package:fluffychat/features/analytics/construct_type_enum.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/construct_analytics_details/learning_skills_enum.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/analytics_practice_constants.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/analytics_practice_session_model.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/practice_skills_store.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/practice_start_emojis.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/practice_start_grammar_icons.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/practice_start_settled.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/practice_timer_widget.dart';
import 'package:fluffychat/routes/chat/toolbar/practice_exercises/practice_exercise_type_enum.dart';

/// What a fresh practice session shows before its clock starts: how many
/// words or grammar points it practices, those words' emojis or those grammar
/// points' icons, the exercise-type tiles, and one big Start. See
/// practice-exercises.instructions.md, "Start page".
class PracticeStartPage extends StatelessWidget {
  final ConstructTypeEnum type;
  final int count;

  /// The slider's place and end, and the most XP a session that long can pay.
  /// [onSizeChanged] follows the slider; [onSizeChosen] is where it was left.
  final int size;
  final int maxSize;
  final int maxXp;

  /// The time goal: the longest it can take and still earn the speed bonus,
  /// which the XP goal, [maxXp], counts on.
  final int secondsForBonus;
  final ValueChanged<int> onSizeChanged;
  final ValueChanged<int> onSizeChosen;

  /// The words whose emojis the row shows; empty for grammar.
  final List<ConstructIdentifier> emojiWords;
  final bool offline;

  /// Whether the session practices one course goal's or one activity
  /// session's words. Those the learner has not used practice meanings only.
  final bool scoped;

  /// The exercise types on, and those the session has words for.
  final Set<PracticeExerciseTypeEnum> vocabTypes;
  final Set<PracticeExerciseTypeEnum> availableVocabTypes;
  final ValueChanged<Set<PracticeExerciseTypeEnum>> onVocabTypesChanged;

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
    required this.size,
    required this.maxSize,
    required this.maxXp,
    required this.secondsForBonus,
    required this.onSizeChanged,
    required this.onSizeChosen,
    required this.emojiWords,
    required this.offline,
    this.scoped = false,
    required this.vocabTypes,
    required this.availableVocabTypes,
    required this.onVocabTypesChanged,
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

  /// Why a vocab type cannot be turned on, shown on its tile on hover and tap
  /// (Will, 2026-12-13). Offline offers meaning only, and so does a goal's or
  /// an activity's practice when none of its words can be spoken, since every
  /// word the learner has used can be. Past those, emoji choice is off because
  /// every word has an emoji, and the others because every word that takes them
  /// had them in the last 24 hours.
  String _unavailableReason(L10n l10n, PracticeExerciseTypeEnum type) => offline
      ? l10n.practiceSkillNeedsConnection
      : scoped &&
            !availableVocabTypes.contains(PracticeExerciseTypeEnum.readAloud)
      ? l10n.practiceSkillMeaningOnly
      : type == PracticeExerciseTypeEnum.lemmaEmoji
      ? l10n.practiceEmojiAllChosen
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

  /// Icons and names are the skills' own, except that Meaning's tile is named
  /// for what it asks (Will, 2026-12-13) and emoji choice is no skill.
  static IconData _vocabIcon(PracticeExerciseTypeEnum type) => switch (type) {
    PracticeExerciseTypeEnum.lemmaEmoji => Icons.emoji_emotions_outlined,
    PracticeExerciseTypeEnum.lemmaAudio => LearningSkillsEnum.hearing.icon,
    PracticeExerciseTypeEnum.readAloud => LearningSkillsEnum.speaking.icon,
    _ => LearningSkillsEnum.reading.icon,
  };

  static String _vocabLabel(L10n l10n, PracticeExerciseTypeEnum type) =>
      switch (type) {
        PracticeExerciseTypeEnum.lemmaEmoji => l10n.practiceEmojiChoice,
        PracticeExerciseTypeEnum.lemmaAudio => l10n.listeningExercisesTooltip,
        PracticeExerciseTypeEnum.readAloud => l10n.speakingExercisesTooltip,
        _ => l10n.meaning,
      };

  /// How many exercises to practise, in steps of ten and then all there are,
  /// over the goals for them: the time that earns the speed bonus, and the most
  /// XP they can pay (Will, 2026-12-30). With no more than one step to offer,
  /// it is dimmed.
  Widget _sizeSlider(ThemeData theme, L10n l10n) {
    const step = AnalyticsPracticeConstants.groupSizeStep;
    final steps = (maxSize / step).ceil();
    final adjustable = steps > 1;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16.0),
      child: MergeSemantics(
        child: Semantics(
          label: l10n.practiceSizeSlider,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Slider(
                min: adjustable ? 1.0 : 0.0,
                max: adjustable ? steps.toDouble() : 1.0,
                divisions: adjustable ? steps - 1 : null,
                value: adjustable
                    ? (size / step).ceil().clamp(1, steps).toDouble()
                    : 1.0,
                semanticFormatterCallback: (value) => adjustable
                    ? '${min(value.round() * step, maxSize)}'
                    : '$count',
                onChanged: adjustable
                    ? (value) => onSizeChanged(value.round() * step)
                    : null,
                onChangeEnd: (value) => onSizeChosen(value.round() * step),
              ),
              Wrap(
                alignment: WrapAlignment.center,
                spacing: 24.0,
                children: [
                  _goal(
                    theme,
                    icon: Icons.alarm,
                    iconLabel: l10n.time,
                    text: PracticeTimerWidget.formatTime(secondsForBonus),
                    color: theme.colorScheme.onSurface,
                  ),
                  _goal(
                    theme,
                    icon: Symbols.trophy,
                    text: l10n.xpAmount(maxXp),
                    color: theme.pangea.gold,
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  static Widget _goal(
    ThemeData theme, {
    required IconData icon,
    String? iconLabel,
    required String text,
    required Color color,
  }) => Row(
    mainAxisSize: MainAxisSize.min,
    spacing: 6.0,
    children: [
      Icon(icon, size: 24.0, color: color, semanticLabel: iconLabel),
      Text(
        text,
        style: theme.textTheme.titleMedium?.copyWith(
          color: color,
          fontWeight: FontWeight.bold,
        ),
      ),
    ],
  );

  static const double _tileSpacing = 12.0;

  /// The narrowest a tile can be and still show its name in full.
  static const double _minTileWidth = 120.0;

  /// The session's exercise-type tiles, side by side, or two to a line where
  /// one line would cut their names short.
  Widget _typeTiles(BuildContext context, L10n l10n) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 16.0),
    child: Semantics(
      container: true,
      label: l10n.practiceStartExerciseTypes,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final tiles = _tiles(l10n);
          final width =
              (constraints.maxWidth - _tileSpacing * (tiles.length - 1)) /
              tiles.length;
          final perLine =
              tiles.length > 2 &&
                  width < MediaQuery.textScalerOf(context).scale(_minTileWidth)
              ? 2
              : tiles.length;
          return Column(
            mainAxisSize: MainAxisSize.min,
            spacing: _tileSpacing,
            children: [
              for (final line in tiles.slices(perLine))
                Row(
                  spacing: _tileSpacing,
                  children: [for (final tile in line) Expanded(child: tile)],
                ),
            ],
          );
        },
      ),
    ),
  );

  List<PracticeSkillTile> _tiles(L10n l10n) => type == ConstructTypeEnum.vocab
      ? [
          for (final vocabType in PracticeSkillsStore.vocabTypes)
            PracticeSkillTile(
              icon: _vocabIcon(vocabType),
              label: _vocabLabel(l10n, vocabType),
              selected: vocabTypes.contains(vocabType),
              onChanged: availableVocabTypes.contains(vocabType)
                  ? (on) =>
                        _toggle(vocabTypes, vocabType, on, onVocabTypesChanged)
                  : null,
              unavailableReason: _unavailableReason(l10n, vocabType),
            ),
        ]
      : [
          for (final grammarType in PracticeSkillsStore.grammarTypes)
            PracticeSkillTile(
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
              unavailableReason: _grammarUnavailableReason(l10n, grammarType),
            ),
        ];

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
                  // The least there is between them once the page scrolls.
                  spacing: 16.0,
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
                          PracticeStartSettled(
                            items: emojiWords,
                            builder: (words) => PracticeStartEmojis(
                              words: words,
                              offline: offline,
                            ),
                          )
                        else
                          PracticeStartSettled(
                            items: grammarPoints,
                            builder: (points) => PracticeStartGrammarIcons(
                              points: points,
                              offline: offline,
                            ),
                          ),
                      ],
                    ),
                    _sizeSlider(theme, l10n),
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
          // colour, taller and with the practice mark: it is the page's one
          // action (Will, 2026-12-13 and 2026-12-30).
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
              icon: const Icon(Symbols.fitness_center, size: 24.0),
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
    // Merged with the ink's own tap and focus. A tile a browser cannot focus
    // leaves its focus on the slider, which drops it when it dims.
    final tile = MergeSemantics(
      child: Semantics(
        checked: on,
        enabled: enabled,
        label: label,
        hint: enabled ? null : unavailableReason,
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
              child: ExcludeSemantics(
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
                              icon,
                              size: 32.0,
                              color: scheme.onSurfaceVariant,
                            ),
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
