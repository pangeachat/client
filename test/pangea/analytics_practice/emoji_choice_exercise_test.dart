import 'package:flutter/material.dart';

import 'package:async/async.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/features/analytics/construct_type_enum.dart';
import 'package:fluffychat/features/analytics/construct_use_type_enum.dart';
import 'package:fluffychat/pangea/lemmas/lemma.dart';
import 'package:fluffychat/pangea/lemmas/lemma_info_response.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/analytics_practice_choices_widget.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/analytics_practice_data_service.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/analytics_practice_notifier.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/choice_cards/emoji_choice_card.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/vocab_emoji_practice_exercise_generator.dart';
import 'package:fluffychat/routes/chat/events/models/pangea_token_model.dart';
import 'package:fluffychat/routes/chat/events/models/pangea_token_text_model.dart';
import 'package:fluffychat/routes/chat/toolbar/practice_exercises/multiple_choice_practice_exercise_model.dart';
import 'package:fluffychat/routes/chat/toolbar/practice_exercises/practice_exercise_model.dart';

const _emojis = {'🐶', '🐕', '🦴'};

VocabEmojiPracticeExerciseModel _exercise() => VocabEmojiPracticeExerciseModel(
  tokens: [
    PangeaToken(
      text: PangeaTokenText(content: 'perro', offset: 0, length: 5),
      lemma: Lemma(text: 'perro', saveVocab: true, form: 'perro'),
      pos: 'noun',
      morph: const {},
    ),
  ],
  langCode: 'es',
  multipleChoiceContent: MultipleChoicePracticeExercise(
    choices: _emojis,
    answers: _emojis,
  ),
);

/// Emoji choice in vocab practice: the learner gives a word an emoji.
void main() {
  test('offers pictures, never a plain character stored as an emoji', () {
    expect(
      VocabEmojiPracticeExerciseGenerator.pictures([
        '~',
        '☀️',
        '',
        '👨‍👩‍👧',
        '🇪🇸',
        '1️⃣',
        'a',
      ]),
      {'☀️', '👨‍👩‍👧', '🇪🇸', '1️⃣'},
    );
  });

  test('tells a word with no emojis from a failed look-up', () {
    Matcher noContent(Object? fetchError) => throwsA(
      isA<NoExerciseContentException>().having(
        (e) => e.fetchError,
        'fetchError',
        fetchError,
      ),
    );
    LemmaInfoResponse entry(List<String> emoji) =>
        LemmaInfoResponse(emoji: emoji, meaning: 'dog');

    expect(
      VocabEmojiPracticeExerciseGenerator.choices(
        Result.value(entry(['🐶', '🐕'])),
      ),
      {'🐶', '🐕'},
    );
    expect(
      () => VocabEmojiPracticeExerciseGenerator.choices(
        Result.value(entry(['🐶', '~'])),
      ),
      noContent(null),
    );
    expect(
      () => VocabEmojiPracticeExerciseGenerator.choices(
        Result.error('unreachable'),
      ),
      noContent('unreachable'),
    );
  });

  test("every emoji records the word card's emoji use, for the word", () {
    final exercise = _exercise();
    for (final emoji in _emojis) {
      final use = exercise.constructUses(emoji).single;
      expect(use.useType, ConstructUseTypeEnum.em);
      expect(use.xp, ConstructUseTypeEnum.em.pointValue);
      expect(use.lemma, 'perro');
    }
  });

  test('one pick, whichever it is, finishes the exercise', () {
    for (final emoji in _emojis) {
      final notifier = AnalyticsPracticeNotifier();
      expect(notifier.exerciseComplete(_exercise()), isFalse);
      notifier.selectChoice(emoji);
      expect(notifier.exerciseComplete(_exercise()), isTrue);
    }
  });

  test('survives a round trip through JSON', () {
    final read = PracticeExerciseModel.fromJson({
      ..._exercise().toJson(),
      'tgt_constructs': const [],
    });
    expect(read, isA<VocabEmojiPracticeExerciseModel>());
    expect(
      (read as VocabEmojiPracticeExerciseModel).multipleChoiceContent.choices,
      _emojis,
    );
  });

  testWidgets('shows each emoji, and a picked one is not marked right or '
      'wrong', (tester) async {
    final exercise = _exercise();
    final data = AnalyticsPracticeDataService();
    await data.prefetchExerciseInfo(exercise);
    final picked = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AnalyticsPracticeExerciseChoices(
            analyticsPracticeExercise: exercise,
            choices: data.filteredChoices(exercise, ConstructTypeEnum.vocab),
            type: ConstructTypeEnum.vocab,
            isComplete: false,
            showHint: false,
            onSelectChoice: picked.add,
            selectedChoices: const {},
          ),
        ),
      ),
    );
    for (final emoji in _emojis) {
      expect(find.text(emoji), findsOneWidget);
    }

    await tester.tap(find.text('🐕'));
    await tester.pumpAndSettle();
    expect(picked, ['🐕']);
    final theme = Theme.of(tester.element(find.text('🐕')));
    final fills = [
      for (final box in tester.widgetList<Container>(find.byType(Container)))
        if (box.decoration case final BoxDecoration d) d.color,
    ];
    expect(fills, contains(EmojiChoiceCard.pickedFill(theme)));
    expect(tester.takeException(), isNull);
  });

  testWidgets('four emojis split two and two on a phone', (tester) async {
    const emojis = {'🐶', '🐕', '🦴', '🐾'};
    final exercise = VocabEmojiPracticeExerciseModel(
      tokens: _exercise().tokens,
      langCode: 'es',
      multipleChoiceContent: MultipleChoicePracticeExercise(
        choices: emojis,
        answers: emojis,
      ),
    );
    final data = AnalyticsPracticeDataService();
    await data.prefetchExerciseInfo(exercise);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 343,
              child: AnalyticsPracticeExerciseChoices(
                analyticsPracticeExercise: exercise,
                choices: data.filteredChoices(
                  exercise,
                  ConstructTypeEnum.vocab,
                ),
                type: ConstructTypeEnum.vocab,
                isComplete: false,
                showHint: false,
                onSelectChoice: (_) {},
                selectedChoices: const {},
              ),
            ),
          ),
        ),
      ),
    );
    final rows = <double, int>{};
    for (final emoji in emojis) {
      final y = tester.getCenter(find.text(emoji)).dy;
      rows[y] = (rows[y] ?? 0) + 1;
    }
    expect(rows.values, [2, 2]);
    expect(tester.takeException(), isNull);
  });
}
