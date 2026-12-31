import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/features/analytics/construct_type_enum.dart';
import 'package:fluffychat/features/analytics/construct_use_model.dart';
import 'package:fluffychat/features/analytics/construct_use_type_enum.dart';
import 'package:fluffychat/features/analytics/constructs_model.dart';
import 'package:fluffychat/pangea/lemmas/lemma.dart';
import 'package:fluffychat/pangea/morphs/morph_features_enum.dart';
import 'package:fluffychat/pangea/morphs/morph_icon.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/analytics_practice_session_model.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/analytics_practice_session_repo.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/practice_start_grammar_icons.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/practice_start_icon_lines.dart';
import 'package:fluffychat/routes/chat/choreographer/choreo_record_model.dart';
import 'package:fluffychat/routes/chat/choreographer/igc/pangea_match_model.dart';
import 'package:fluffychat/routes/chat/choreographer/igc/pangea_match_status_enum.dart';
import 'package:fluffychat/routes/chat/choreographer/igc/replacement_type_enum.dart';
import 'package:fluffychat/routes/chat/choreographer/igc/span_choice_type_enum.dart';
import 'package:fluffychat/routes/chat/choreographer/igc/span_data_model.dart';
import 'package:fluffychat/routes/chat/events/models/pangea_token_model.dart';
import 'package:fluffychat/routes/chat/events/models/pangea_token_text_model.dart';
import 'package:fluffychat/routes/chat/toolbar/practice_exercises/message_practice_exercise_request.dart';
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

/// A correction exercise built on an accepted fix of [kind].
AnalyticsPracticeTarget _correction(ReplacementTypeEnum kind) {
  final record = ChoreoRecordModel(
    originalText: 'la libro',
    choreoSteps: [],
    openMatches: [],
  );
  record.addRecord('el libro', match: _match(kind));
  return AnalyticsPracticeTarget(
    target: _target('el', _error).target,
    grammarErrorInfo: GrammarErrorRequestInfo(
      choreo: record,
      stepIndex: 0,
      eventID: r'$event',
      translation: null,
      sentText: 'el libro',
    ),
  );
}

PangeaMatch _match(ReplacementTypeEnum kind) => PangeaMatch(
  match: SpanData(
    message: null,
    shortMessage: null,
    choices: [
      SpanChoice(
        value: 'el',
        type: SpanChoiceTypeEnum.suggestion,
        selected: true,
      ),
      SpanChoice(value: 'los', type: SpanChoiceTypeEnum.distractor),
    ],
    offset: 0,
    length: 2,
    fullText: 'el libro',
    type: kind,
    rule: null,
  ),
  status: PangeaMatchStatusEnum.accepted,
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

  group('weakest grammar first', () {
    final ranked = _pool('n', 55, _name);
    List<String> forms(Iterable<AnalyticsPracticeTarget> targets) => [
      for (final t in targets) t.target.tokens.first.text.content,
    ];
    ConstructUses tense(String tag, ConstructUseTypeEnum lastUse) =>
        ConstructUses(
          lemma: tag,
          constructType: ConstructTypeEnum.morph,
          category: 'Tense',
          uses: [
            OneConstructUse(
              useType: lastUse,
              lemma: tag,
              constructType: ConstructTypeEnum.morph,
              metadata: ConstructUseMetaData(
                roomId: 'r1',
                timeStamp: DateTime.utc(2026, 12),
              ),
              category: 'Tense',
              form: tag,
              xp: lastUse.pointValue,
            ),
          ],
        );

    test('a session of 10 is drawn from the 15 weakest', () {
      final weakest = forms(ranked.take(15));
      for (var i = 0; i < 20; i++) {
        final session = grammar(
          {_name: AnalyticsPracticeSessionRepo.weakestFirst(ranked, const [])},
          {_name},
        );
        expect(weakest, containsAll(forms(session.practiceTargets.take(10))));
      }
    });

    test('a longer session goes on to the next weakest, in order', () {
      final pool = forms(
        AnalyticsPracticeSessionRepo.weakestFirst(ranked, const []),
      );
      expect(pool.take(15), unorderedEquals(forms(ranked.take(15))));
      expect(pool.skip(15), forms(ranked.skip(15)));
    });

    test('sessions vary', () {
      final orders = {
        for (var i = 0; i < 20; i++)
          forms(
            AnalyticsPracticeSessionRepo.weakestFirst(ranked, const []),
          ).join(','),
      };
      expect(orders.length, greaterThan(1));
    });

    test('grammar the learner writes correctly with help comes last', () {
      final few = _pool('n', 6, _name);
      final constructs = [
        for (var i = 0; i < 3; i++) tense('T$i', ConstructUseTypeEnum.ga),
        for (var i = 3; i < 6; i++) tense('T$i', ConstructUseTypeEnum.wa),
      ];
      for (var i = 0; i < 20; i++) {
        final pool = forms(
          AnalyticsPracticeSessionRepo.weakestFirst(few, constructs),
        );
        expect(pool.take(3), unorderedEquals(['n0', 'n1', 'n2']));
        expect(pool.skip(3), ['n3', 'n4', 'n5']);
      }
    });
  });

  group('dealing', () {
    test('both on: the types take turns, corrections first', () {
      final s = grammar(
        {_error: _pool('e', 15, _error), _name: _pool('n', 15, _name)},
        {_error, _name},
      );

      expect(s.practiceTargets.length, 20);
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

      expect(s.practiceTargets.length, 17);
      expect(typesOf(s).where((t) => t == _error).length, 2);
      expect(typesOf(s).where((t) => t == _name).length, 15);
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
    test('one icon per exercise, in order', () {
      final points = [
        _target('fui', _name, tag: 'Past'),
        _correction(ReplacementTypeEnum.genderAgreement),
        _target('casas', _name, feature: MorphFeaturesEnum.Number, tag: 'Plur'),
        _correction(ReplacementTypeEnum.genderAgreement),
        _correction(ReplacementTypeEnum.wordOrder),
      ];

      expect(PracticeStartGrammarIcons.valuesOf(points), [
        (MorphFeaturesEnum.Tense, 'Past'),
        (MorphFeaturesEnum.Gender, null),
        (MorphFeaturesEnum.Number, 'Plur'),
        (MorphFeaturesEnum.Gender, null),
        (null, null),
      ]);
    });

    test('lines are about equal, longer first', () {
      expect(PracticeStartIconLines.lineLengths(0, 9), isEmpty);
      expect(PracticeStartIconLines.lineLengths(6, 9), [6]);
      expect(PracticeStartIconLines.lineLengths(10, 9), [5, 5]);
      expect(PracticeStartIconLines.lineLengths(9, 5), [5, 4]);
      expect(PracticeStartIconLines.lineLengths(10, 3), [3, 3, 2, 2]);
      expect(PracticeStartIconLines.lineLengths(4, 0), [1, 1, 1, 1]);
    });

    testWidgets('a correction with no area shows the Correction review icon', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: PracticeStartGrammarIcons(
            points: [_correction(ReplacementTypeEnum.wordOrder)],
            offline: true,
          ),
        ),
      );

      expect(
        find.byIcon(PracticeStartGrammarIcons.correctionIcon),
        findsOneWidget,
      );
    });

    testWidgets('offline shows the built-in icons and requests none', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: PracticeStartGrammarIcons(
            points: [
              _target('fui', _name, tag: 'Past'),
              _target(
                'casas',
                _name,
                feature: MorphFeaturesEnum.Number,
                tag: 'Plur',
              ),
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

  group('correction review', () {
    test('takes grammar fixes, not translation fixes', () {
      ChoreoRecordStepModel step(ReplacementTypeEnum kind) {
        final record = ChoreoRecordModel(
          originalText: 'la libro',
          choreoSteps: [],
          openMatches: [],
        );
        record.addRecord('el libro', match: _match(kind));
        return record.choreoSteps.single;
      }

      expect(
        step(ReplacementTypeEnum.genderAgreement).isGrammarErrorPracticeTarget,
        isTrue,
      );
      expect(
        step(ReplacementTypeEnum.translation).isGrammarErrorPracticeTarget,
        isFalse,
      );
    });
  });
}
