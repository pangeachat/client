import 'package:flutter/material.dart';

import 'package:fluffychat/config/app_config.dart';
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
                        if (emojiWords.isNotEmpty)
                          PracticeStartEmojis(
                            words: emojiWords,
                            offline: offline,
                          ),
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
          child: SizedBox(
            width: double.infinity,
            child: ElevatedButton(
              onPressed: onStart,
              child: Text(l10n.start, style: const TextStyle(fontSize: 16.0)),
            ),
          ),
        ),
      ],
    );
  }
}

/// One exercise type on the start page: a tile with its icon over its name,
/// and a check in its corner, so it reads as one of several to turn on and
/// off. A type the session has no words for is dimmed and cannot be turned
/// on (practice-exercises.instructions.md, "Start page").
class PracticeSkillTile extends StatelessWidget {
  final LearningSkillsEnum skill;
  final bool selected;

  /// Null when the type cannot be changed.
  final ValueChanged<bool>? onChanged;

  const PracticeSkillTile({
    required this.skill,
    required this.selected,
    required this.onChanged,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final enabled = onChanged != null;
    final on = selected && enabled;
    final radius = BorderRadius.circular(AppConfig.borderRadius);
    final foreground = on ? scheme.onPrimaryContainer : scheme.onSurface;
    return Semantics(
      checked: on,
      enabled: enabled,
      label: skill.tooltip(context),
      excludeSemantics: true,
      child: Opacity(
        opacity: enabled ? 1.0 : 0.4,
        child: Material(
          color: on ? scheme.primaryContainer : scheme.surfaceContainerHigh,
          shape: RoundedRectangleBorder(
            borderRadius: radius,
            side: BorderSide(
              color: on ? scheme.primary : scheme.outlineVariant,
              width: 2.0,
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
                        Icon(skill.icon, size: 32.0, color: foreground),
                        Text(
                          skill.tooltip(context),
                          textAlign: TextAlign.center,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleSmall?.copyWith(
                            color: foreground,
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
                    on ? Icons.check_circle : Icons.circle_outlined,
                    size: 20.0,
                    color: on ? scheme.onPrimaryContainer : scheme.outline,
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
