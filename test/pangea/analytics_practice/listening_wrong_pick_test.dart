import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/pangea/lemmas/lemma.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/analytics_practice_session_model.dart';
import 'package:fluffychat/routes/chat/events/models/pangea_token_model.dart';
import 'package:fluffychat/routes/chat/events/models/pangea_token_text_model.dart';
import 'package:fluffychat/routes/chat/toolbar/practice_exercises/multiple_choice_practice_exercise_model.dart';
import 'package:fluffychat/routes/chat/toolbar/practice_exercises/practice_exercise_model.dart';

PangeaToken _token(String text) => PangeaToken(
  text: PangeaTokenText(content: text, offset: 0, length: text.length),
  lemma: Lemma(text: text, saveVocab: true, form: text),
  pos: 'VERB',
  morph: const {},
);

VocabAudioPracticeExerciseModel _exercise({
  Map<String, String> wrongChoiceCategories = const {'걷다': 'VERB'},
}) => VocabAudioPracticeExerciseModel(
  tokens: [_token('따라')],
  langCode: 'ko',
  multipleChoiceContent: MultipleChoicePracticeExercise(
    choices: {'따라', '걷다'},
    answers: {'따라'},
  ),
  exampleMessage: const ExampleMessageInfo(exampleMessage: []),
  wrongChoiceCategories: wrongChoiceCategories,
);

/// A wrong pick in the listening exercise costs the word the learner picked,
/// not the one they missed (Will, 2026-12-13).
void main() {
  test('a wrong pick loses XP on the picked word', () {
    final uses = _exercise().constructUses('걷다');
    expect(uses, hasLength(1));
    expect(uses.single.lemma, '걷다');
    expect(uses.single.category, equalsIgnoringCase('VERB'));
    expect(uses.single.xp, lessThan(0));
  });

  test('a right pick still credits the word heard', () {
    final uses = _exercise().constructUses('따라');
    expect(uses.single.lemma, '따라');
    expect(uses.single.xp, greaterThan(0));
  });

  test(
    "an exercise without its wrong choices' parts of speech charges the target",
    () {
      final uses = _exercise(
        wrongChoiceCategories: const {},
      ).constructUses('걷다');
      expect(uses.single.lemma, '따라');
    },
  );
}
