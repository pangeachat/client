import 'package:async/async.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/pangea/lemmas/lemma.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/analytics_practice_constants.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/analytics_practice_session_controller.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/analytics_practice_session_model.dart';
import 'package:fluffychat/routes/chat/events/models/pangea_token_model.dart';
import 'package:fluffychat/routes/chat/events/models/pangea_token_text_model.dart';
import 'package:fluffychat/routes/chat/toolbar/practice_exercises/multiple_choice_practice_exercise_model.dart';
import 'package:fluffychat/routes/chat/toolbar/practice_exercises/practice_exercise_model.dart';
import 'package:fluffychat/routes/chat/toolbar/practice_exercises/practice_exercise_type_enum.dart';

PangeaToken _token(String lemma) => PangeaToken(
  text: PangeaTokenText(content: lemma, offset: 0, length: lemma.length),
  lemma: Lemma(text: lemma, saveVocab: true, form: lemma),
  pos: 'NOUN',
  morph: const {},
);

/// A long session makes its exercises a few at a time (Will, 2026-12-30).
void main() {
  const ahead = AnalyticsPracticeConstants.exercisesAhead;

  test('a session of 50 makes a few ahead and still shows every one', () async {
    final made = <String>[];
    final controller = PracticeSessionController(
      makeExercise: (req, {required messageInfo}) async {
        made.add(req.target.tokens.first.lemma.text);
        return Result.value(
          VocabMeaningPracticeExerciseModel(
            tokens: req.target.tokens,
            langCode: 'es',
            multipleChoiceContent: MultipleChoicePracticeExercise(
              choices: const {'a', 'b'},
              answers: const {'a'},
            ),
          ),
        );
      },
    );
    controller.session = AnalyticsPracticeSessionModel.vocab(
      words: [
        for (var i = 0; i < 70; i++)
          PracticeWord(
            token: _token('w$i'),
            types: const {PracticeExerciseTypeEnum.lemmaMeaning},
          ),
      ],
      vocabTypes: const {PracticeExerciseTypeEnum.lemmaMeaning},
      userL1: 'en',
      userL2: 'es',
      size: 50,
    );

    final shown = <String>[];
    while (!controller.session!.isComplete) {
      final exercise = await controller.getNextExercise(
        (_) async {},
        (_) async {},
      );
      shown.add(exercise!.tokens.first.lemma.text);
      expect(made.length, lessThanOrEqualTo(shown.length + ahead));
      controller.completeExercise();
    }
    expect(shown, [for (var i = 0; i < 50; i++) 'w$i']);
  });
}
