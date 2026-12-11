import 'package:flutter/material.dart';

import 'package:fluffychat/config/app_config.dart';
import 'package:fluffychat/features/dosage/dosage_audio_category.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/analytics_practice_message_widget.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/analytics_practice_session_model.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/example_message_source_header.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/grammar_error_example_widget.dart';
import 'package:fluffychat/routes/chat/audio_player.dart';
import 'package:fluffychat/routes/chat/events/audio_playback_speed_controller.dart';
import 'package:fluffychat/routes/chat/toolbar/message_practice/message_audio_card.dart';
import 'package:fluffychat/routes/chat/toolbar/practice_exercises/practice_exercise_model.dart';
import 'package:fluffychat/utils/text_scaler_extension.dart';
import 'package:fluffychat/widgets/matrix.dart';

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
      MorphCategoryPracticeExerciseModel() => _withSource(
        Center(
          child: AnalyticsPracticeExerciseExampleMessage(
            exampleMessage,
            langCode: exercise.langCode,
          ),
        ),
      ),
      VocabAudioPracticeExerciseModel() => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (exercise.exampleMessage.source case final source?)
            ExampleMessageSourceHeader(source),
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
      // large text sizes (accessibility.instructions.md, Text scaling).
      _ => _withSource(
        SizedBox(
          height:
              100.0 *
              MediaQuery.textScalerOf(
                context,
              ).factorAt(AppConfig.messageFontSize),
          child: Center(
            child: AnalyticsPracticeExerciseExampleMessage(
              exampleMessage,
              langCode: exercise.langCode,
            ),
          ),
        ),
      ),
    };
  }

  /// The example's source header above [child], outside the slot the
  /// example sits in, so the slot keeps the height its text size gives it.
  Widget _withSource(Widget child) => FutureBuilder<ExampleMessageInfo?>(
    future: exampleMessage,
    builder: (context, snapshot) {
      final source = snapshot.data?.source;
      if (source == null) return child;
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [ExampleMessageSourceHeader(source), child],
      );
    },
  );
}
