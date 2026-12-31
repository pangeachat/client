import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/features/analytics/construct_type_enum.dart';
import 'package:fluffychat/features/analytics/construct_use_type_enum.dart';
import 'package:fluffychat/features/analytics/constructs_model.dart';
import 'package:fluffychat/features/analytics/xp_values.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/analytics_practice_session_model.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/practice_session_xp.dart';

/// The completion view shows the XP that counted, and in Objective practice
/// what its Mission gained, read back the way the Mission meters read XP
/// (#9633).
void main() {
  final session = DateTime(2026, 10, 23, 12);

  OneConstructUse use(
    String lemma,
    int xp, {
    ConstructUseTypeEnum? type,
    DateTime? at,
  }) => OneConstructUse(
    useType:
        type ??
        (xp > 0 ? ConstructUseTypeEnum.corLM : ConstructUseTypeEnum.incLM),
    lemma: lemma,
    constructType: ConstructTypeEnum.vocab,
    metadata: ConstructUseMetaData(roomId: null, timeStamp: at ?? session),
    category: 'NOUN',
    form: lemma,
    xp: xp,
  );

  group('PracticeSessionXp.measure', () {
    test('leaves out XP the flower cap kept from counting', () {
      final casa = use('casa', 5);
      final flowered = use('familia', 5, at: session.add(_second));
      // getUses drops the use past familia's cap.
      final xp = PracticeSessionXp.measure(
        sessionUses: [casa, flowered],
        learnerUses: [casa],
      );
      expect(xp.counted, 5);
      expect(xp.missionGain, isNull);
    });

    test('counts none of the learner\'s other uses', () {
      final casa = use('casa', 5);
      final xp = PracticeSessionXp.measure(
        sessionUses: [casa],
        learnerUses: [
          use('casa', 20, at: session.subtract(const Duration(days: 1))),
          casa,
          use('perro', 3, type: ConstructUseTypeEnum.wa),
        ],
      );
      expect(xp.counted, 5);
    });

    test('matches a use to the millisecond the store keeps', () {
      final answered = use(
        'casa',
        5,
        at: DateTime(2026, 10, 23, 12, 0, 0, 7, 456),
      );
      final stored = use('casa', 5, at: DateTime(2026, 10, 23, 12, 0, 0, 7));
      expect(
        PracticeSessionXp.measure(
          sessionUses: [answered],
          learnerUses: [stored],
        ).counted,
        5,
      );
    });

    test('two bonuses that look alike are each counted once', () {
      final bonus = use('casa', 1, type: ConstructUseTypeEnum.bonus);
      expect(
        PracticeSessionXp.measure(
          sessionUses: [bonus, bonus],
          learnerUses: [bonus, bonus, bonus],
        ).counted,
        2,
      );
    });

    test('a Mission gains its own words, not the rest of a read-aloud '
        'sentence', () {
      final casa = use('casa', 5);
      final heard = use('perro', 4, type: ConstructUseTypeEnum.pvm);
      final xp = PracticeSessionXp.measure(
        sessionUses: [casa, heard],
        learnerUses: [casa, heard],
        missionLemmas: {'casa', 'familia'},
      );
      expect(xp.counted, 9);
      expect(xp.missionGain, 5);
    });

    test('a Mission gains what lifts a word above zero (#9607)', () {
      final earlier = session.subtract(const Duration(days: 1));
      final casa = use('casa', 5);
      final xp = PracticeSessionXp.measure(
        sessionUses: [casa],
        learnerUses: [
          for (var i = 0; i < 3; i++) use('casa', -1, at: earlier),
          casa,
        ],
        missionLemmas: {'casa'},
      );
      expect(xp.counted, 5);
      expect(xp.missionGain, 2);
    });
  });

  group('where the XP came from', () {
    OneConstructUse hint(String lemma) =>
        use(lemma, -1, type: ConstructUseTypeEnum.hint);
    OneConstructUse bonus(String lemma) =>
        use(lemma, 1, type: ConstructUseTypeEnum.bonus);

    PracticeSessionXp measure(
      List<OneConstructUse> uses, {
      bool accuracy = false,
      bool speed = false,
      List<OneConstructUse> missed = const [],
      List<OneConstructUse> earlier = const [],
    }) => PracticeSessionXp.measure(
      sessionUses: uses,
      learnerUses: [...earlier, ...uses],
      accuracyBonus: accuracy,
      speedBonus: speed,
      missedUses: missed,
    );

    test('a perfect session earns all that was possible', () {
      final xp = measure(
        [
          use('casa', 5),
          use('perro', 5),
          for (var i = 0; i < 2; i++) ...[bonus('casa'), bonus('perro')],
        ],
        accuracy: true,
        speed: true,
      );
      expect(xp.right[ConstructUseTypeEnum.corLM], (count: 2, xp: 10));
      expect(xp.accuracyBonus, 2);
      expect(xp.speedBonus, 2);
      expect(xp.counted, 14);
      expect(xp.possible, 14);
    });

    test('a wrong answer, a hint and a missed bonus each show', () {
      final xp = measure([
        use('casa', 5),
        use('perro', -1),
        use('perro', 5),
        hint('casa'),
        bonus('casa'),
        bonus('perro'),
      ], speed: true);
      expect(xp.right[ConstructUseTypeEnum.corLM], (count: 2, xp: 10));
      expect(xp.wrongAnswers, (count: 1, xp: -1));
      expect(xp.hints, (count: 1, xp: -1));
      expect(xp.accuracyBonus, 0);
      expect(xp.speedBonus, 2);
      expect(xp.counted, 10);
      expect(xp.possible, 14);
    });

    test('right answers are split by the kind of exercise', () {
      final xp = measure([
        use('casa', 5),
        use('perro', 5),
        use('gato', 5, type: ConstructUseTypeEnum.corLA),
        use('sol', 3, type: ConstructUseTypeEnum.em),
      ]);
      expect(xp.right, {
        ConstructUseTypeEnum.corLM: (count: 2, xp: 10),
        ConstructUseTypeEnum.corLA: (count: 1, xp: 5),
        ConstructUseTypeEnum.em: (count: 1, xp: 3),
      });
      expect(xp.counted, 18);
    });

    test('a right answer past its word\'s cap is counted and adds no XP', () {
      final casa = use('casa', 5);
      final xp = PracticeSessionXp.measure(
        sessionUses: [casa, use('familia', 5)],
        learnerUses: [casa],
      );
      expect(xp.right[ConstructUseTypeEnum.corLM], (count: 2, xp: 5));
    });

    test('a missed read counts toward what was possible', () {
      final xp = measure(
        [use('casa', 5), bonus('casa')],
        speed: true,
        missed: [use('perro', 5)],
      );
      expect(xp.counted, 6);
      // casa 5 and two bonuses, perro 5 and two bonuses.
      expect(xp.possible, 14);
    });

    test('a word at its cap could have paid nothing more', () {
      final full = [
        use(
          'casa',
          kXpForFlower,
          type: ConstructUseTypeEnum.wa,
          at: session.subtract(const Duration(days: 1)),
        ),
      ];
      final xp = measure([], missed: [use('casa', 5)], earlier: full);
      expect(xp.possible, 0);
    });

    List<OneConstructUse> casaAt(int xp) => [
      use(
        'casa',
        xp,
        type: ConstructUseTypeEnum.wa,
        at: session.subtract(const Duration(days: 1)),
      ),
    ];

    test('a missed read that would cross the cap leaves no room for its '
        'bonuses', () {
      final xp = measure(
        [],
        missed: [use('casa', 5)],
        earlier: casaAt(kXpForFlower - 1),
      );
      expect(xp.possible, 5);
    });

    test(
      'a perfect session that crosses the cap reaches what was possible',
      () {
        final answer = use('casa', 5);
        final xp = PracticeSessionXp.measure(
          sessionUses: [answer, bonus('casa'), bonus('casa')],
          // getUses drops the bonuses past the cap.
          learnerUses: [...casaAt(kXpForFlower - 1), answer],
          accuracyBonus: true,
          speedBonus: true,
        );
        expect(xp.counted, 5);
        expect(xp.possible, 5);
      },
    );

    test('a hint that made room under the cap does not raise what was '
        'possible', () {
      final xp = measure(
        [hint('casa'), use('casa', 1), bonus('casa')],
        speed: true,
        earlier: casaAt(kXpForFlower - 1),
      );
      expect(xp.counted, 1);
      expect(xp.possible, 1);
    });

    test('a blocked word could never have paid, answered or missed', () {
      final casa = use('casa', 5);
      final xp = PracticeSessionXp.measure(
        sessionUses: [casa, use('perro', 5)],
        learnerUses: [casa],
        missedUses: [use('perro', 4, type: ConstructUseTypeEnum.pvm)],
        blocked: {use('perro', 5).identifier},
      );
      expect(xp.possible, 7);
    });
  });

  group('hints in a session', () {
    test(
      'are recorded without touching accuracy, the tally or the bonuses',
      () {
        final model = AnalyticsPracticeSessionModel(
          type: ConstructTypeEnum.vocab,
          practiceTargets: const [],
          userL1: 'en',
          userL2: 'es',
        );
        model.addHint(use('casa', -1, type: ConstructUseTypeEnum.hint));
        model.submitAnswer([use('casa', 5)]);
        expect(model.state.accuracy, 100);
        expect(model.state.answeredXp, 5);
        model.finishSession();
        expect(model.state.bonusUses, hasLength(2));
        expect(
          AnalyticsPracticeSessionState.fromJson(
            model.state.toJson(),
          ).recordedUses.map((u) => u.useType),
          contains(ConstructUseTypeEnum.hint),
        );
      },
    );
  });

  group('session bonus uses', () {
    AnalyticsPracticeSessionModel finished() {
      final model = AnalyticsPracticeSessionModel(
        type: ConstructTypeEnum.vocab,
        practiceTargets: const [],
        userL1: 'en',
        userL2: 'es',
      );
      model.submitAnswer([use('casa', 5), use('familia', -1)]);
      model.finishSession();
      return model;
    }

    test('are fixed when the session finishes', () {
      final model = finished();
      final recorded = model.state.bonusUses;
      // Accuracy is under 100% and the clock is at zero: the speed bonus
      // only, one per correct answer.
      expect(recorded, hasLength(1));
      expect(identical(model.state.bonusUses, recorded), isTrue);
      expect(model.state.recordedUses, hasLength(3));
    });

    test('survive a save and restore with their timestamps', () {
      final model = finished();
      final restored = AnalyticsPracticeSessionState.fromJson(
        model.state.toJson(),
      );
      expect(
        restored.bonusUses.single.timeStamp.isAtSameMomentAs(
          model.state.bonusUses.single.timeStamp,
        ),
        isTrue,
      );
    });
  });
}

const _second = Duration(seconds: 1);
