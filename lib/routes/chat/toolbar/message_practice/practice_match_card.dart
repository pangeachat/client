import 'package:flutter/material.dart';

import 'package:collection/collection.dart';

import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/widgets/choice_animation.dart';
import 'package:fluffychat/routes/chat/events/audio_playback_speed_controller.dart';
import 'package:fluffychat/routes/chat/toolbar/message_practice/message_audio_card.dart';
import 'package:fluffychat/routes/chat/toolbar/message_practice/message_practice_mode_enum.dart';
import 'package:fluffychat/routes/chat/toolbar/message_practice/practice_controller.dart';
import 'package:fluffychat/routes/chat/toolbar/message_practice/practice_match_item.dart';
import 'package:fluffychat/routes/chat/toolbar/practice_exercises/practice_exercise_choice.dart';
import 'package:fluffychat/routes/chat/toolbar/practice_exercises/practice_exercise_model.dart';

class MatchActivityCard extends StatelessWidget {
  final MatchPracticeExerciseModel currentActivity;
  final PracticeController controller;
  final AudioPlaybackSpeedController playbackSpeedController;

  const MatchActivityCard({
    super.key,
    required this.currentActivity,
    required this.controller,
    required this.playbackSpeedController,
  });

  Widget choiceDisplayContent(
    BuildContext context,
    String choice,
    double? fontSize,
  ) {
    switch (currentActivity) {
      case EmojiPracticeExerciseModel():
      case LemmaMeaningPracticeExerciseModel():
        return Padding(
          padding: const EdgeInsets.all(8),
          child: Text(
            choice,
            style: TextStyle(fontSize: fontSize),
            textAlign: TextAlign.center,
          ),
        );
      case WordListeningPracticeExerciseModel():
        return Padding(
          padding: const EdgeInsets.all(8),
          child: Icon(Icons.volume_up, size: fontSize),
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    // A short screen gets the phone's answer size: the larger one did not
    // fit a short laptop window (#10024).
    final largeAnswers =
        FluffyThemes.isColumnMode(context) &&
        !FluffyThemes.isShortScreen(context);
    double fontSize =
        (largeAnswers
            ? Theme.of(context).textTheme.titleLarge?.fontSize
            : Theme.of(context).textTheme.titleMedium?.fontSize) ??
        26;

    final mode = controller.practiceMode;
    if (mode == MessagePracticeMode.listening ||
        mode == MessagePracticeMode.wordEmoji) {
      fontSize = fontSize * 1.5;
    }

    final selectedChoice = controller.selectedChoice;
    final selectedSlotToken = controller.selectedSlotToken;
    final theme = Theme.of(context);
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      mainAxisSize: MainAxisSize.max,
      spacing: 8.0,
      children: [
        if (mode == MessagePracticeMode.listening)
          MessageAudioCard(
            messageEvent: controller.pangeaMessageEvent,
            playbackSpeedController: playbackSpeedController,
          ),
        // Until a blank is chosen there is nothing here to pick up: the
        // exercise starts on the message, in every mode.
        if (selectedSlotToken == null)
          Text(
            L10n.of(context).practiceTapABlank,
            style: theme.textTheme.bodyMedium,
            textAlign: TextAlign.center,
          )
        else ...[
          Text(
            mode.prompt(context, selectedSlotToken.text.content),
            style: theme.textTheme.bodyLarge?.copyWith(
              fontWeight: FontWeight.bold,
            ),
            textAlign: TextAlign.center,
          ),
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 4.0,
            runSpacing: 4.0,
            // A choice placed on another word has left the tray; the selected
            // word's own answer stays until the learner moves on (#6259).
            children: currentActivity.matchContent.choices
                .where(controller.isChoiceShown)
                .map((PracticeExerciseChoice cf) {
                  final bool? wasCorrect = controller.wasCorrectMatch(cf);
                  return ChoiceAnimationWidget(
                    isSelected: selectedChoice == cf,
                    isCorrect: wasCorrect,
                    child: PracticeMatchItem(
                      token: currentActivity.tokens.firstWhereOrNull(
                        (t) => t.vocabConstructID == cf.form.cId,
                      ),
                      isSelected: selectedChoice == cf,
                      isCorrect: wasCorrect,
                      constructForm: cf,
                      content: choiceDisplayContent(
                        context,
                        cf.choiceContent,
                        fontSize,
                      ),
                      audioContent:
                          currentActivity is WordListeningPracticeExerciseModel
                          ? cf.choiceContent
                          : null,
                      controller: controller,
                      shimmer: controller.showChoiceShimmer,
                      enabled: !controller.isSelectedSlotAnswered,
                      playbackSpeedController: playbackSpeedController,
                    ),
                  );
                })
                .toList(),
          ),
        ],
      ],
    );
  }
}
