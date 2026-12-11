import 'package:flutter/material.dart';

import 'package:fluffychat/config/app_config.dart';
import 'package:fluffychat/features/dosage/dosage_audio_category.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/analytics_practice_message_widget.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/analytics_practice_session_model.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/grammar_error_example_widget.dart';
import 'package:fluffychat/routes/chat/audio_player.dart';
import 'package:fluffychat/routes/chat/events/audio_playback_speed_controller.dart';
import 'package:fluffychat/routes/chat/toolbar/message_practice/message_audio_card.dart';
import 'package:fluffychat/routes/chat/toolbar/practice_exercises/practice_exercise_model.dart';
import 'package:fluffychat/utils/text_scaler_extension.dart';
import 'package:fluffychat/widgets/matrix.dart';

/// The slot the example message sits in, found by the text-scaling tests.
@visibleForTesting
const exampleMessageSlotKey = ValueKey('practice_example_message_slot');

class AnalyticsPracticeExerciseContent extends StatelessWidget {
  final MultipleChoicePracticeExerciseModel analyticsPracticeExercise;

  final bool showHint;
  final Future<ExampleMessageInfo?> exampleMessage;
  final PangeaAudioFile? audioFile;
  final AudioPlaybackSpeedController playbackSpeedController;

  const AnalyticsPracticeExerciseContent({
    super.key,
    required this.analyticsPracticeExercise,
    required this.showHint,
    required this.exampleMessage,
    required this.playbackSpeedController,
    this.audioFile,
  });

  @override
  Widget build(BuildContext context) {
    final exercise = analyticsPracticeExercise;

    return switch (exercise) {
      GrammarErrorPracticeExerciseModel() => SingleChildScrollView(
        child: GrammarErrorExampleWidget(
          key: ValueKey(
            '${exercise.eventID}_${exercise.errorOffset}_${exercise.errorLength}',
          ),
          analyticsPracticeExercise: exercise,
          showTranslation: showHint,
        ),
      ),
      // The read-aloud item draws its own sentence, with the words filling
      // in as they are heard.
      ReadAloudPracticeExerciseModel() => const SizedBox.shrink(),
      MorphCategoryPracticeExerciseModel() => Center(
        child: AnalyticsPracticeExerciseExampleMessage(
          exampleMessage,
          langCode: exercise.langCode,
          wordHelp: false,
        ),
      ),
      // The message, with who sent it, shows once the item is answered
      // (AnalyticsPracticeExerciseChoices), so the player stands alone.
      VocabAudioPracticeExerciseModel() => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            height: 60.0,
            child: Center(
              child: AudioPlayerWidget(
                null,
                key: ValueKey('audio_${exercise.eventId}'),
                color: Theme.of(context).colorScheme.primary,
                linkColor: Theme.of(context).colorScheme.secondary,
                fontSize: AppConfig.messageFontSize,
                eventId: '${exercise.eventId}_practice',
                roomId: exercise.roomId!,
                senderId: Matrix.of(context).client.userID!,
                matrixFile: audioFile,
                autoplay: true,
                listeningCategory: DosageListeningCategory.practiceAudio,
                playbackSpeedController: playbackSpeedController,
              ),
            ),
          ),
        ],
      ),
      // The example message scales with the device text size, so the slot it
      // sits in has to grow with it — a fixed 100 clips the bubble outright at
      // large text sizes (accessibility.instructions.md, Text scaling). It is
      // a floor, not a fixed height: the bubble's sender name and footer
      // (ExampleMessageBubble) need more room under a long message.
      _ => ConstrainedBox(
        key: exampleMessageSlotKey,
        constraints: BoxConstraints(
          minHeight:
              100.0 *
              MediaQuery.textScalerOf(
                context,
              ).factorAt(AppConfig.messageFontSize),
        ),
        child: Center(
          heightFactor: 1.0,
          child: AnalyticsPracticeExerciseExampleMessage(
            exampleMessage,
            langCode: exercise.langCode,
            wordHelp: true,
          ),
        ),
      ),
    };
  }
}
