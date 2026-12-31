import 'package:flutter/material.dart';

import 'package:material_symbols_icons/symbols.dart';

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/morphs/morph_meaning_widget.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/analytics_practice_hint_button_widget.dart';
import 'package:fluffychat/routes/chat/toolbar/practice_exercises/practice_exercise_model.dart';

class AnalyticsPracticeExerciseHintSection extends StatelessWidget {
  final MultipleChoicePracticeExerciseModel analyticsPracticeExercise;
  final VoidCallback onPressed;
  final bool enabled;
  final bool hintPressed;

  const AnalyticsPracticeExerciseHintSection({
    super.key,
    required this.analyticsPracticeExercise,
    required this.onPressed,
    required this.enabled,
    required this.hintPressed,
  });

  @override
  Widget build(BuildContext context) {
    final exercise = analyticsPracticeExercise;

    return switch (exercise) {
      // Named in words, under the choices whose transcriptions it shows
      // (Will, 2026-12-12).
      VocabAudioPracticeExerciseModel() => Padding(
        padding: const EdgeInsets.only(bottom: 8.0),
        child: TextButton.icon(
          onPressed: hintPressed ? null : onPressed,
          // Material's disabled ink is about 2.3:1 on the light surface; once
          // pressed, the label still says what the choices now show.
          style: TextButton.styleFrom(
            disabledForegroundColor: Theme.of(
              context,
            ).colorScheme.onSurfaceVariant,
          ),
          icon: const Icon(Symbols.text_to_speech),
          label: Text(L10n.of(context).showTranscriptions),
        ),
      ),
      MorphPracticeExerciseModel() => Container(
        padding: const EdgeInsets.symmetric(vertical: 16.0),
        constraints: const BoxConstraints(minHeight: 50.0),
        child: AnimatedCrossFade(
          duration: const Duration(milliseconds: 200),
          crossFadeState: hintPressed
              ? CrossFadeState.showSecond
              : CrossFadeState.showFirst,
          firstChild: HintButton(
            icon: Icons.lightbulb_outline,
            onPressed: enabled ? onPressed : () {},
            depressed: !enabled,
            enabled: enabled,
          ),
          secondChild: MorphMeaningWidget(
            feature: exercise.morphFeature.name,
            tag: exercise.multipleChoiceContent.answers.first,
          ),
        ),
      ),
      // An offline exercise has no translation, so it has no hint.
      GrammarErrorPracticeExerciseModel(translation: null) => const SizedBox(),
      GrammarErrorPracticeExerciseModel() => Container(
        padding: const EdgeInsets.symmetric(vertical: 16.0),
        constraints: const BoxConstraints(minHeight: 50.0),
        child: HintButton(
          icon: Icons.lightbulb_outline,
          onPressed: !enabled ? () {} : onPressed,
          depressed: hintPressed || !enabled,
          enabled: enabled,
          showing: hintPressed,
        ),
      ),
      _ => SizedBox(),
    };
  }
}
