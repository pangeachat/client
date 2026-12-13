import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/pangea/lemmas/lemma.dart';
import 'package:fluffychat/pangea/morphs/morph_features_enum.dart';
import 'package:fluffychat/pangea/morphs/morph_icon.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/analytics_practice_session_model.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/practice_start_grammar_icons.dart';
import 'package:fluffychat/routes/chat/events/models/pangea_token_model.dart';
import 'package:fluffychat/routes/chat/events/models/pangea_token_text_model.dart';
import 'package:fluffychat/routes/chat/toolbar/practice_exercises/practice_exercise_type_enum.dart';
import 'package:fluffychat/routes/chat/toolbar/practice_exercises/practice_target.dart';

const _error = PracticeExerciseTypeEnum.grammarError;
const _name = PracticeExerciseTypeEnum.grammarCategory;

AnalyticsPracticeTarget _target(
  String form,
  PracticeExerciseTypeEnum type, {
  MorphFeaturesEnum feature = MorphFeaturesEnum.Tense,
  String tag = 'Past',
}) => AnalyticsPracticeTarget(
  target: PracticeTarget(
    tokens: [
      PangeaToken(
        text: PangeaTokenText(content: form, offset: 0, length: form.length),
        lemma: Lemma(text: form, saveVocab: true, form: form),
        pos: 'other',
        morph: type == _name ? {feature: tag} : const {},
      ),
    ],
    exerciseType: type,
    morphFeature: type == _name ? feature : null,
  ),
);

List<AnalyticsPracticeTarget> _pool(
  String prefix,
  int n,
  PracticeExerciseTypeEnum type,
) => [for (var i = 0; i < n; i++) _target('$prefix$i', type, tag: 'T$i')];

/// A grammar session's start page tiles share its exercises between grammar
/// names and corrections (practice-exercises.instructions.md, "Start page").
void main() {
  AnalyticsPracticeSessionModel grammar(
    Map<PracticeExerciseTypeEnum, List<AnalyticsPracticeTarget>> pools,
    Set<PracticeExerciseTypeEnum> types,
  ) => AnalyticsPracticeSessionModel.grammar(
    pools: pools,
    types: types,
    userL1: 'en',
    userL2: 'es',
  );

  List<PracticeExerciseTypeEnum> typesOf(AnalyticsPracticeSessionModel s) => [
    for (final t in s.practiceTargets) t.target.exerciseType,
  ];

  group('dealing', () {
    test('both on: the types take turns, corrections first', () {
      final s = grammar(
        {_error: _pool('e', 15, _error), _name: _pool('n', 15, _name)},
        {_error, _name},
      );

      expect(s.practiceTargets.length, 15);
      final planned = typesOf(s).take(10);
      expect(planned.where((t) => t == _error).length, 5);
      expect(planned.where((t) => t == _name).length, 5);
      expect(typesOf(s).take(4), [_error, _name, _error, _name]);
    });

    test('a short pool leaves its turns to the other', () {
      final s = grammar(
        {_error: _pool('e', 2, _error), _name: _pool('n', 15, _name)},
        {_error, _name},
      );

      expect(s.practiceTargets.length, 15);
      expect(typesOf(s).where((t) => t == _error).length, 2);
      expect(typesOf(s).where((t) => t == _name).length, 13);
    });

    test('a type turned off is left out', () {
      final s = grammar(
        {_error: _pool('e', 15, _error), _name: _pool('n', 15, _name)},
        {_name},
      );

      expect(typesOf(s).toSet(), {_name});
      expect(s.grammarTypes, {_name});
    });

    test('a type with nothing to practice is unavailable', () {
      final s = grammar(
        {_error: const [], _name: _pool('n', 15, _name)},
        {_error, _name},
      );

      expect(s.availableGrammarTypes, {_name});
      expect(s.grammarTypes, {_name});
    });

    test('a choice with nothing behind it falls back to what there is', () {
      final s = grammar(
        {_error: const [], _name: _pool('n', 15, _name)},
        {_error},
      );

      expect(s.grammarTypes, {_name});
      expect(typesOf(s).toSet(), {_name});
    });

    test('changing the tiles keeps the same targets', () {
      final pools = {
        _error: _pool('e', 15, _error),
        _name: _pool('n', 15, _name),
      };
      final s = grammar(pools, {_error});
      final both = s.withGrammarTypes({_error, _name});

      expect(both.grammarTypes, {_error, _name});
      expect(
        both.practiceTargets.every(
          (t) => pools.values.any((pool) => pool.contains(t)),
        ),
        isTrue,
      );
    });
  });

  group('icon row', () {
    test('each grammar value once, corrections without an icon', () {
      final points = [
        _target('fui', _name, tag: 'Past').target,
        _target('error', _error).target,
        _target('era', _name, tag: 'Past').target,
        _target(
          'casas',
          _name,
          feature: MorphFeaturesEnum.Number,
          tag: 'Plur',
        ).target,
      ];

      expect(PracticeStartGrammarIcons.valuesOf(points), [
        (MorphFeaturesEnum.Tense, 'Past'),
        (MorphFeaturesEnum.Number, 'Plur'),
      ]);
    });

    testWidgets('offline shows the built-in icons and requests none', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: PracticeStartGrammarIcons(
            points: [
              _target('fui', _name, tag: 'Past').target,
              _target(
                'casas',
                _name,
                feature: MorphFeaturesEnum.Number,
                tag: 'Plur',
              ).target,
            ],
            offline: true,
          ),
        ),
      );

      expect(find.byType(MorphIcon), findsNothing);
      expect(find.byIcon(MorphFeaturesEnum.Tense.fallbackIcon), findsOneWidget);
      expect(
        find.byIcon(MorphFeaturesEnum.Number.fallbackIcon),
        findsOneWidget,
      );
    });
  });
}
