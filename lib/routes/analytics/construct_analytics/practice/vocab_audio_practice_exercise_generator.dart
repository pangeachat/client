import 'package:flutter/foundation.dart';

import 'package:fluffychat/features/analytics/construct_identifier.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/analytics_practice_session_model.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/example_message_util.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/vocab_meaning_practice_exercise_generator.dart';
import 'package:fluffychat/routes/chat/events/models/pangea_token_model.dart';
import 'package:fluffychat/routes/chat/toolbar/practice_exercises/lemma_practice_exercise_generator.dart';
import 'package:fluffychat/routes/chat/toolbar/practice_exercises/message_practice_exercise_request.dart';
import 'package:fluffychat/routes/chat/toolbar/practice_exercises/multiple_choice_practice_exercise_model.dart';
import 'package:fluffychat/routes/chat/toolbar/practice_exercises/practice_exercise_model.dart';
import 'package:fluffychat/routes/chat/toolbar/practice_exercises/practice_exercise_type_enum.dart';
import 'package:fluffychat/routes/chat/toolbar/practice_exercises/practice_target.dart';
import 'package:fluffychat/widgets/matrix.dart';

class VocabAudioPracticeExerciseGenerator {
  static Future<MessagePracticeExerciseResponse> get(
    MessagePracticeExerciseRequest req,
  ) async {
    final token = req.target.tokens.first;

    // The audio example message is resolved HERE (in the eager background
    // queue), not at selection — resolving it during selection blocked first
    // paint on N serial event fetches (#7702). If it can't be resolved, fall
    // back to a meaning exercise for the same lemma so the slot isn't lost.
    final audioExample =
        req.audioExampleMessage ?? await resolveAudioExample(req);
    if (audioExample == null) {
      return VocabMeaningPracticeExerciseGenerator.get(asMeaningRequest(req));
    }

    // Find the matching token in the audio example message to get the correct form
    final matchingToken = audioExample.tokens.firstWhere(
      (t) => t.lemma.text.toLowerCase() == token.lemma.text.toLowerCase(),
      orElse: () => token,
    );
    final PangeaToken targetToken = matchingToken;

    final Set<String> answers = {};
    final List<PangeaToken> answerTokens = [targetToken];

    // Select additional answer words
    final List<PangeaToken> potentialAnswers = [];

    for (final t in audioExample.tokens) {
      if (t != targetToken &&
          t.lemma.saveVocab &&
          t.text.content.trim().isNotEmpty) {
        potentialAnswers.add(t);
      }
    }

    // Shuffle and select up to 3 additional answer words
    potentialAnswers.shuffle();
    final otherAnswerTokens = potentialAnswers.take(3).toList();

    answerTokens.addAll(otherAnswerTokens);
    answers.addAll(answerTokens.map((t) => t.text.content.toLowerCase()));

    final choices =
        await LemmaPracticeExerciseGenerator.lemmaPracticeExerciseDistractors(
          targetToken,
          maxChoices: 20,
          language: req.userL2.split('-').first,
        );
    final wrongChoices = wrongChoicesFrom(
      choices,
      answers: answers,
      spokenTokens: audioExample.spokenTokens,
    );
    final choicesList = wrongChoices.map((c) => c.lemma).toList();

    final allChoices = [...choicesList, ...answers];
    allChoices.shuffle();

    return MessagePracticeExerciseResponse(
      exercise: VocabAudioPracticeExerciseModel(
        tokens: answerTokens,
        langCode: req.userL2,
        multipleChoiceContent: MultipleChoicePracticeExercise(
          choices: allChoices.toSet(),
          answers: answers,
        ),
        roomId: audioExample.roomId,
        eventId: audioExample.eventId,
        exampleMessage: audioExample.exampleMessage,
        wrongChoiceCategories: {
          for (final c in wrongChoices) c.lemma: c.category,
        },
      ),
    );
  }

  /// Up to four of [candidates] that are neither an answer nor heard in the
  /// message.
  @visibleForTesting
  static List<ConstructIdentifier> wrongChoicesFrom(
    Iterable<ConstructIdentifier> candidates, {
    required Set<String> answers,
    required List<PangeaToken> spokenTokens,
  }) {
    final forms = _words(spokenTokens.map((t) => t.text.content));
    final lemmas = _words(spokenTokens.map((t) => t.lemma.text));
    return candidates
        .where((c) {
          final words = _words([c.lemma]);
          return !answers.contains(c.lemma.toLowerCase()) &&
              !_containsRun(forms, words) &&
              !_containsRun(lemmas, words);
        })
        .take(4)
        .toList();
  }

  /// The single words of [texts], in order. One token can hold a whole
  /// expression ("Por qué"), and the tokenizer does not always join the same
  /// one, so words are compared rather than tokens.
  static List<String> _words(Iterable<String> texts) => [
    for (final text in texts)
      ...text.toLowerCase().split(RegExp(r'\s+')).where((w) => w.isNotEmpty),
  ];

  /// Whether [run] appears in [words], unbroken and in order.
  static bool _containsRun(List<String> words, List<String> run) {
    for (var start = 0; start + run.length <= words.length; start++) {
      if (listEquals(words.sublist(start, start + run.length), run)) {
        return true;
      }
    }
    return false;
  }

  /// Resolve the audio example message for [req]'s lemma at generation time
  /// (off the selection critical path, #7702). Looks the construct up from
  /// local analytics, then finds an audio-capable example message. Null when
  /// no usable example exists — the caller falls back to a meaning exercise.
  static Future<AudioExampleMessage?> resolveAudioExample(
    MessagePracticeExerciseRequest req, {
    int maxContextChars = ExampleMessageUtil.defaultMaxContextChars,
  }) async {
    final id = req.target.tokens.first.vocabConstructID;
    final l2 = req.userL2.split('-').first;
    final constructs = await MatrixState
        .pangeaController
        .matrixState
        .analyticsDataService
        .getConstructUses([id], l2);
    final construct = constructs[id];
    if (construct == null) return null;
    return ExampleMessageUtil.getAudioExampleMessage(
      construct,
      noBold: true,
      maxContextChars: maxContextChars,
    );
  }

  /// A meaning-exercise request for the same lemma, used when an audio example
  /// can't be resolved. Meaning has no example-message dependency.
  static MessagePracticeExerciseRequest asMeaningRequest(
    MessagePracticeExerciseRequest req,
  ) => MessagePracticeExerciseRequest(
    userL1: req.userL1,
    userL2: req.userL2,
    exerciseQualityFeedback: null,
    target: PracticeTarget(
      tokens: req.target.tokens,
      exerciseType: PracticeExerciseTypeEnum.lemmaMeaning,
    ),
  );
}
