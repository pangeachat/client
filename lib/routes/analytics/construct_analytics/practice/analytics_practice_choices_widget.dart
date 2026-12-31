import 'package:flutter/material.dart';

import 'package:fluffychat/features/analytics/construct_type_enum.dart';
import 'package:fluffychat/pangea/common/widgets/balanced_wrap.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/analytics_practice_choice_card_widget.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/analytics_practice_data_service.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/analytics_practice_ui_controller.dart';
import 'package:fluffychat/routes/chat/toolbar/practice_exercises/practice_exercise_model.dart';
import 'package:fluffychat/routes/chat/toolbar/practice_exercises/practice_exercise_type_enum.dart';

class AnalyticsPracticeExerciseChoices extends StatelessWidget {
  static const double _emojiChoiceSize = 80.0;

  final MultipleChoicePracticeExerciseModel analyticsPracticeExercise;
  final List<AnalyticsPracticeChoice> choices;
  final ConstructTypeEnum type;

  final bool isComplete;
  final bool showHint;
  final Function(String) onSelectChoice;

  /// Choices already picked in this exercise, held by the session rather than
  /// the cards, so reopening the panel mid-exercise restores them (#8309).
  final Set<String> selectedChoices;

  const AnalyticsPracticeExerciseChoices({
    super.key,
    required this.analyticsPracticeExercise,
    required this.choices,
    required this.type,
    required this.isComplete,
    required this.showHint,
    required this.onSelectChoice,
    required this.selectedChoices,
  });

  @override
  Widget build(BuildContext context) {
    if (analyticsPracticeExercise.exerciseType ==
        PracticeExerciseTypeEnum.lemmaAudio) {
      // The choices stay after the item is answered, showing what was
      // picked; the message's words appear in its bubble above
      // (ListeningTranscript).
      return Padding(
        padding: const EdgeInsets.all(16.0),
        child: BalancedWrap(
          spacing: 8.0,
          runSpacing: 8.0,
          children: choices
              .map(
                (choice) => AnalyticsPracticeExerciseChoiceCard(
                  analyticsPracticeExercise: analyticsPracticeExercise,
                  targetId: AnalyticsPracticeUiController.getChoiceTargetId(
                    choice.choiceId,
                    type,
                  ),
                  choiceId: choice.choiceId,
                  onPressed: () => onSelectChoice(choice.choiceId),
                  cardHeight: 48.0,
                  showHint: showHint,
                  choiceText: choice.choiceText,
                  choiceEmoji: choice.choiceEmoji,
                  enabled: !isComplete,
                  isSelected: selectedChoices.contains(choice.choiceId),
                  shrinkWrap: true,
                ),
              )
              .toList(),
        ),
      );
    }

    if (analyticsPracticeExercise.exerciseType ==
        PracticeExerciseTypeEnum.lemmaEmoji) {
      // Squares side by side, not stretched to the panel's width.
      return BalancedWrap(
        spacing: 16.0,
        runSpacing: 16.0,
        children: [
          for (final choice in choices)
            SizedBox(
              width: _emojiChoiceSize,
              child: AnalyticsPracticeExerciseChoiceCard(
                analyticsPracticeExercise: analyticsPracticeExercise,
                targetId: AnalyticsPracticeUiController.getChoiceTargetId(
                  choice.choiceId,
                  type,
                ),
                choiceId: choice.choiceId,
                onPressed: () => onSelectChoice(choice.choiceId),
                cardHeight: _emojiChoiceSize,
                showHint: showHint,
                choiceText: choice.choiceText,
                choiceEmoji: choice.choiceEmoji,
                enabled: !isComplete,
                isSelected: selectedChoices.contains(choice.choiceId),
              ),
            ),
        ],
      );
    }

    return Column(
      spacing: 8.0,
      mainAxisAlignment: MainAxisAlignment.center,
      children: choices
          .map(
            (choice) => AnalyticsPracticeExerciseChoiceCard(
              analyticsPracticeExercise: analyticsPracticeExercise,
              targetId: AnalyticsPracticeUiController.getChoiceTargetId(
                choice.choiceId,
                type,
              ),
              choiceId: choice.choiceId,
              onPressed: () => onSelectChoice(choice.choiceId),
              cardHeight: 60.0,
              showHint: showHint,
              choiceText: choice.choiceText,
              choiceEmoji: choice.choiceEmoji,
              enabled: !isComplete,
              isSelected: selectedChoices.contains(choice.choiceId),
            ),
          )
          .toList(),
    );
  }
}
