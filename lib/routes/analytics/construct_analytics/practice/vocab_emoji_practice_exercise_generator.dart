import 'package:flutter/foundation.dart';

import 'package:async/async.dart';

import 'package:fluffychat/pangea/common/utils/strip_emojis.dart';
import 'package:fluffychat/pangea/lemmas/lemma_info_response.dart';
import 'package:fluffychat/routes/chat/toolbar/practice_exercises/message_practice_exercise_request.dart';
import 'package:fluffychat/routes/chat/toolbar/practice_exercises/multiple_choice_practice_exercise_model.dart';
import 'package:fluffychat/routes/chat/toolbar/practice_exercises/practice_exercise_model.dart';

/// A word has too little content for its exercise. A normal state, or already
/// reported by the fetch that failed, so it is not reported.
class NoExerciseContentException implements Exception {
  /// Why the content could not be fetched; null when there is none to fetch.
  final Object? fetchError;

  const NoExerciseContentException([this.fetchError]);
}

/// Builds an emoji choice exercise: the word, and the emojis its word card
/// offers. Any of them is a good answer; the learner is choosing their own.
class VocabEmojiPracticeExerciseGenerator {
  static Future<MessagePracticeExerciseResponse> get(
    MessagePracticeExerciseRequest req,
  ) async {
    final word = req.target.tokens.first.vocabConstructID;
    final emojis = choices(await word.getLemmaInfo(const {}));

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

  /// The emojis to choose between in a word's dictionary entry. With fewer
  /// than two it throws, and a spare takes the word's place.
  @visibleForTesting
  static Set<String> choices(Result<LemmaInfoResponse> info) {
    // The dictionary repo reports a failed fetch itself.
    if (info.asError case final failed?) {
      throw NoExerciseContentException(failed.error);
    }
    final emojis = pictures(info.asValue!.value.emoji);
    if (emojis.length < 2) throw const NoExerciseContentException();
    return emojis;
  }

  /// [emojis] without the plain characters some dictionary entries hold in
  /// place of an emoji, such as "~" for "tilde".
  @visibleForTesting
  static Set<String> pictures(Iterable<String> emojis) => {
    for (final emoji in emojis)
      if (emoji.trim().isNotEmpty && stripEmojis(emoji).trim().isEmpty) emoji,
  };
}
