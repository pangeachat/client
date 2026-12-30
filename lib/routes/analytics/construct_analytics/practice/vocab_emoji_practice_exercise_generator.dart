import 'package:flutter/foundation.dart';

import 'package:fluffychat/pangea/common/utils/strip_emojis.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/vocab_audio_practice_exercise_generator.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/vocab_meaning_practice_exercise_generator.dart';
import 'package:fluffychat/routes/chat/toolbar/practice_exercises/message_practice_exercise_request.dart';
import 'package:fluffychat/routes/chat/toolbar/practice_exercises/multiple_choice_practice_exercise_model.dart';
import 'package:fluffychat/routes/chat/toolbar/practice_exercises/practice_exercise_model.dart';

/// Builds an emoji choice exercise: the word, and the emojis its word card
/// offers. Any of them is a good answer; the learner is choosing their own.
class VocabEmojiPracticeExerciseGenerator {
  static Future<MessagePracticeExerciseResponse> get(
    MessagePracticeExerciseRequest req,
  ) async {
    final word = req.target.tokens.first.vocabConstructID;
    // The dictionary repo reports a failed fetch itself.
    final info = await word.getLemmaInfo(const {});
    final emojis = pictures(info.asValue?.value.emoji ?? const []);
    // Nothing to choose between: ask for the word's meaning instead, so the
    // word keeps its place in the session.
    if (emojis.length < 2) {
      return VocabMeaningPracticeExerciseGenerator.get(
        VocabAudioPracticeExerciseGenerator.asMeaningRequest(req),
      );
    }

    return MessagePracticeExerciseResponse(
      exercise: VocabEmojiPracticeExerciseModel(
        tokens: req.target.tokens,
        langCode: req.userL2,
        multipleChoiceContent: MultipleChoicePracticeExercise(
          choices: emojis,
          answers: emojis,
        ),
      ),
    );
  }

  /// [emojis] without the plain characters some dictionary entries hold in
  /// place of an emoji, such as "~" for "tilde".
  @visibleForTesting
  static Set<String> pictures(Iterable<String> emojis) => {
    for (final emoji in emojis)
      if (emoji.trim().isNotEmpty && stripEmojis(emoji).trim().isEmpty) emoji,
  };
}
