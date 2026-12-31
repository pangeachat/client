import 'package:flutter/material.dart';

import 'package:fluffychat/config/app_config.dart';
import 'package:fluffychat/features/dosage/dosage_audio_category.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/analytics_practice_message_widget.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/analytics_practice_session_model.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/example_message_bubble.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/example_message_words.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/grammar_error_example_widget.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/listening_transcript.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/practice_parts.dart';
import 'package:fluffychat/routes/chat/audio_player.dart';
import 'package:fluffychat/routes/chat/events/audio_playback_speed_controller.dart';
import 'package:fluffychat/routes/chat/toolbar/message_practice/message_audio_card.dart';
import 'package:fluffychat/routes/chat/toolbar/practice_exercises/practice_exercise_model.dart';
import 'package:fluffychat/routes/chat/toolbar/word_card/emoji_hints.dart';
import 'package:fluffychat/utils/text_scaler_extension.dart';
import 'package:fluffychat/widgets/matrix.dart';

/// The slot the example message sits in, found by the text-scaling tests.
@visibleForTesting
const exampleMessageSlotKey = ValueKey('practice_example_message_slot');

/// The unseen copy of a listening item's answered message.
@visibleForTesting
const listeningRoomKey = ValueKey('practice_listening_room');

class AnalyticsPracticeExerciseContent extends StatelessWidget {
  final MultipleChoicePracticeExerciseModel analyticsPracticeExercise;

  final bool showHint;

  /// The practised word's face-down emojis; see [EmojiHints].
  final EmojiHints? emojiHints;
  final Future<ExampleMessageInfo?> exampleMessage;
  final PangeaAudioFile? audioFile;
  final AudioPlaybackSpeedController playbackSpeedController;

  /// Whether the item is answered: a listening item then shows its message's
  /// words under the player.
  final bool isComplete;

  /// A listening item's translation of its message, shown once answered.
  final String? audioTranslation;

  /// Whether the session is offline: its examples open only the word cards
  /// saved on the device.
  final bool offline;

  const AnalyticsPracticeExerciseContent({
    super.key,
    required this.analyticsPracticeExercise,
    required this.showHint,
    this.emojiHints,
    required this.exampleMessage,
    required this.playbackSpeedController,
    required this.isComplete,
    this.audioFile,
    this.audioTranslation,
    this.offline = false,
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
          key: ObjectKey(exercise),
          langCode: exercise.langCode,
          wordHelp: false,
        ),
      ),
      // The message drawn as the chat draws a voice message: who sent it,
      // and the player in the bubble. Its words, which would give the answer
      // away, join the bubble under the player once the item is answered.
      VocabAudioPracticeExerciseModel() => _listeningMessage(
        exercise,
        player: (textColor) => Builder(
          builder: (context) => AudioPlayerWidget(
            null,
            key: ValueKey('audio_${exercise.eventId}'),
            color: textColor,
            linkColor: practiceBubbleLinkColor(context, textColor),
            fontSize: AppConfig.messageFontSize,
            eventId: '${exercise.eventId}_practice',
            roomId: exercise.roomId!,
            senderId: Matrix.of(context).client.userID!,
            matrixFile: audioFile,
            autoplay: true,
            alwaysShowLength: true,
            listeningCategory: DosageListeningCategory.practiceAudio,
            playbackSpeedController: playbackSpeedController,
          ),
        ),
        transcript: (textColor) => OpeningTranscript(
          transcript: isComplete ? _transcript(exercise, textColor) : null,
        ),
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
              // Larger text takes more lines, so a message still loads into
              // room already held for it.
              (practiceHasRoom(context) ? 160.0 : 100.0) *
              MediaQuery.textScalerOf(
                context,
              ).factorAt(AppConfig.messageFontSize),
        ),
        child: Center(
          heightFactor: 1.0,
          child: AnalyticsPracticeExerciseExampleMessage(
            exampleMessage,
            // The last word's message goes with it: a kept one would sit
            // under this word until its own loads.
            key: ObjectKey(exercise),
            langCode: exercise.langCode,
            wordHelp: true,
            offline: offline,
            concealTarget: !isComplete,
            emojiHints: emojiHints,
          ),
        ),
      ),
    };
  }

  /// An unseen copy of a listening item's answered message, whose size
  /// [PracticeParts] holds room for; null for the other exercises.
  Widget? get room => switch (analyticsPracticeExercise) {
    final VocabAudioPracticeExerciseModel exercise => Visibility(
      key: listeningRoomKey,
      visible: false,
      maintainSize: true,
      maintainAnimation: true,
      maintainState: true,
      child: ExcludeFocus(
        child: Center(
          heightFactor: 1.0,
          child: _listeningMessage(
            exercise,
            player: (_) => const SizedBox.shrink(),
            transcript: (textColor) =>
                _transcript(exercise, textColor, holdsRoom: true),
          ),
        ),
      ),
    ),
    _ => null,
  };

  Widget _listeningMessage(
    VocabAudioPracticeExerciseModel exercise, {
    required Widget Function(Color textColor) player,
    required Widget Function(Color textColor) transcript,
  }) => ExampleMessageBubble(
    source: exercise.exampleMessage.source,
    builder: (context, textColor) => Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      // The player is usually wider than the transcript, which then
      // starts at the side its language reads from.
      textDirection: exampleTextDirection(exercise.langCode),
      children: [
        SizedBox(height: 60.0, child: player(textColor)),
        transcript(textColor),
      ],
    ),
  );

  Widget _transcript(
    VocabAudioPracticeExerciseModel exercise,
    Color textColor, {
    bool holdsRoom = false,
  }) => ListeningTranscript(
    example: exercise.exampleMessage,
    langCode: exercise.langCode,
    translation: audioTranslation ?? '',
    showHint: showHint,
    textColor: textColor,
    answerWords: {
      for (final token in exercise.tokens) token.text.content.toLowerCase(),
    },
    holdsRoom: holdsRoom,
  );
}
