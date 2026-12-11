import 'package:flutter/material.dart';

import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/features/analytics/construct_type_enum.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/analytics_practice_choice_card_widget.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/analytics_practice_data_service.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/analytics_practice_session_model.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/example_message_bubble.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/example_message_words.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/analytics_practice_ui_controller.dart';
import 'package:fluffychat/routes/chat/events/phonetic_transcription/phonetic_transcription_widget.dart';
import 'package:fluffychat/routes/chat/toolbar/practice_exercises/practice_exercise_model.dart';
import 'package:fluffychat/routes/chat/toolbar/practice_exercises/practice_exercise_type_enum.dart';
import 'package:fluffychat/widgets/matrix.dart';

class AnalyticsPracticeExerciseChoices extends StatelessWidget {
  final MultipleChoicePracticeExerciseModel analyticsPracticeExercise;
  final List<AnalyticsPracticeChoice> choices;
  final ConstructTypeEnum type;

  final bool isComplete;
  final bool showHint;
  final Function(String) onSelectChoice;

  /// Choices already picked in this exercise, held by the session rather than
  /// the cards, so reopening the panel mid-exercise restores them (#8309).
  final Set<String> selectedChoices;

  final ExampleMessageInfo? audioExample;
  final String? audioTranslation;

  const AnalyticsPracticeExerciseChoices({
    super.key,
    required this.analyticsPracticeExercise,
    required this.choices,
    required this.type,
    required this.isComplete,
    required this.showHint,
    required this.onSelectChoice,
    required this.selectedChoices,
    this.audioExample,
    this.audioTranslation,
  });

  @override
  Widget build(BuildContext context) {
    if (analyticsPracticeExercise.exerciseType ==
        PracticeExerciseTypeEnum.lemmaAudio) {
      // For audio activities, use AnimatedSwitcher to fade between choices and example message
      return AnimatedSwitcher(
        duration: const Duration(milliseconds: 500),
        child: isComplete
            ? _AudioCompletionWidget(
                key: const ValueKey('completion'),
                showHint: showHint,
                example:
                    audioExample ??
                    const ExampleMessageInfo(exampleMessage: []),
                langCode: analyticsPracticeExercise.langCode,
                translation: audioTranslation ?? "",
              )
            : Padding(
                key: const ValueKey('choices'),
                padding: const EdgeInsets.all(16.0),
                child: Wrap(
                  alignment: WrapAlignment.center,
                  spacing: 8.0,
                  runSpacing: 8.0,
                  children: choices
                      .map(
                        (choice) => AnalyticsPracticeExerciseChoiceCard(
                          analyticsPracticeExercise: analyticsPracticeExercise,
                          targetId:
                              AnalyticsPracticeUiController.getChoiceTargetId(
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
              ),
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

class _AudioCompletionWidget extends StatelessWidget {
  final ExampleMessageInfo example;
  final String langCode;
  final String translation;
  final bool showHint;

  const _AudioCompletionWidget({
    super.key,
    required this.example,
    required this.langCode,
    required this.translation,
    required this.showHint,
  });

  String _extractTextFromSpans(List<InlineSpan> spans) => spans
      .map((s) => s is TextSpan ? s.text : null)
      .whereType<String>()
      .join();

  @override
  Widget build(BuildContext context) {
    final exampleMessage = example.exampleMessage;
    if (exampleMessage.isEmpty) {
      return const SizedBox(height: 100.0);
    }

    final exampleText = _extractTextFromSpans(exampleMessage);
    final textStyle = FluffyThemes.isColumnMode(context)
        ? Theme.of(context).textTheme.titleMedium
        : Theme.of(context).textTheme.titleSmall;

    return Padding(
      padding: const EdgeInsets.all(16.0),
      child: ExampleMessageBubble(
        source: example.source,
        builder: (context, textColor) => Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AnimatedSize(
              duration: FluffyThemes.animationDuration,
              alignment: Alignment.topCenter,
              child: showHint
                  ? Padding(
                      padding: const EdgeInsets.only(bottom: 8.0),
                      child: PhoneticTranscriptionWidget(
                        text: exampleText,
                        pos: 'other',
                        textLanguage:
                            MatrixState.pangeaController.userController.userL2!,
                        // Analytics practice is not in a room, and `textOnly`
                        // renders no audio control here in any case.
                        roomId: null,
                        textOnly: true,
                        style: textStyle?.copyWith(
                          color: textColor,
                          fontStyle: FontStyle.italic,
                        ),
                        maxLines: 2,
                      ),
                    )
                  : const SizedBox.shrink(),
            ),
            // Main example message
            ExampleMessageWords(
              info: example,
              langCode: langCode,
              wordHelp: true,
              style: textStyle?.copyWith(color: textColor),
            ),
            Padding(
              padding: const EdgeInsets.only(top: 8.0),
              child: Text(
                translation,
                style: textStyle?.copyWith(
                  color: textColor,
                  fontStyle: FontStyle.italic,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
