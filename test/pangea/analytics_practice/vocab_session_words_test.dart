import 'dart:math';

import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/features/activity_sessions/activity_plan_model.dart';
import 'package:fluffychat/features/analytics/construct_type_enum.dart';
import 'package:fluffychat/features/analytics/construct_use_model.dart';
import 'package:fluffychat/features/analytics/construct_use_type_enum.dart';
import 'package:fluffychat/features/analytics/constructs_model.dart';
import 'package:fluffychat/pangea/lemmas/lemma.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/analytics_practice_session_model.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/analytics_practice_session_repo.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/practice_skills_store.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/vocab_extra_target_generator.dart';
import 'package:fluffychat/routes/chat/events/models/pangea_token_model.dart';
import 'package:fluffychat/routes/chat/events/models/pangea_token_text_model.dart';
import 'package:fluffychat/routes/chat/toolbar/practice_exercises/practice_exercise_type_enum.dart';
import 'package:fluffychat/routes/chat/toolbar/practice_exercises/practice_target.dart';

PangeaToken _token(String lemma) => PangeaToken(
  text: PangeaTokenText(content: lemma, offset: 0, length: lemma.length),
  lemma: Lemma(text: lemma, saveVocab: true, form: lemma),
  pos: 'NOUN',
  morph: const {},
);

AnalyticsPracticeTarget _ranked(String lemma) => AnalyticsPracticeTarget(
  target: PracticeTarget(
    tokens: [_token(lemma)],
    exerciseType: PracticeExerciseTypeEnum.lemmaMeaning,
  ),
);

PracticeWord _word(
  String lemma, [
  Set<PracticeExerciseTypeEnum> vocabTypes = PracticeSkillsStore.vocabTypes,
]) => PracticeWord(token: _token(lemma), types: vocabTypes);

AnalyticsPracticeSessionModel _session(
  List<PracticeWord> words,
  Set<PracticeExerciseTypeEnum> vocabTypes, {
  int size = 10,
}) => AnalyticsPracticeSessionModel.vocab(
  size: size,
  words: words,
  vocabTypes: vocabTypes,
  userL1: 'en',
  userL2: 'es',
);

List<String> _lemmas(AnalyticsPracticeSessionModel session) => [
  for (final point in session.plannedPoints) point.tokens.first.lemma.text,
];

Map<String, int> _types(AnalyticsPracticeSessionModel session) {
  final counts = <String, int>{};
  for (final t in session.practiceTargets) {
    final name = t.target.exerciseType.name;
    counts[name] = (counts[name] ?? 0) + 1;
  }
  return counts;
}

/// A vocab session picks its words once; the start page's chips only decide
/// which exercise each gets (practice-exercises.instructions.md, "Start
/// page").
void main() {
  group('rankVocabWords', () {
    test('the meaning and listening rankings take turns, each word once', () {
      final words = AnalyticsPracticeSessionRepo.rankVocabWords(
        [
          [_ranked('a'), _ranked('b'), _ranked('c')],
          [_ranked('b'), _ranked('d')],
        ],
        typesOf: (_) => PracticeSkillsStore.vocabTypes,
        total: 15,
      );
      expect([for (final w in words) w.token.lemma.text], ['a', 'b', 'd', 'c']);
    });

    test('stops at the session size', () {
      final words = AnalyticsPracticeSessionRepo.rankVocabWords(
        [
          [for (var i = 0; i < 20; i++) _ranked('m$i')],
          [for (var i = 0; i < 20; i++) _ranked('l$i')],
        ],
        typesOf: (_) => PracticeSkillsStore.vocabTypes,
        total: 15,
      );
      expect(words.length, 15);
    });

    test('leaves out words already picked', () {
      final words = AnalyticsPracticeSessionRepo.rankVocabWords(
        [
          [_ranked('a'), _ranked('b')],
        ],
        typesOf: (_) => PracticeSkillsStore.vocabTypes,
        except: {_token('a').vocabConstructID},
      );
      expect([for (final w in words) w.token.lemma.text], ['b']);
    });
  });

  group('picking from the ranking', () {
    test('favours the top however long the list, and loses nothing', () {
      final ranked = [for (var i = 0; i < 2000; i++) i];
      final random = Random(1);
      var weakest = 0;
      for (var i = 0; i < 200; i++) {
        final order = AnalyticsPracticeSessionRepo.pickByRank(
          ranked,
          isSuppressed: (_) => false,
          random: random,
        );
        expect(order.toSet().length, ranked.length);
        final session = order.take(10);
        if (session.contains(0)) weakest++;
        expect(session.every((n) => n < 200), isTrue);
      }
      expect(weakest, greaterThan(160));
    });

    test('words written correctly with help come last, however ranked', () {
      ConstructUses used(String lemma, ConstructUseTypeEnum lastUse) =>
          ConstructUses(
            lemma: lemma,
            constructType: ConstructTypeEnum.vocab,
            category: 'NOUN',
            uses: [
              OneConstructUse(
                useType: lastUse,
                lemma: lemma,
                constructType: ConstructTypeEnum.vocab,
                metadata: ConstructUseMetaData(
                  roomId: 'r1',
                  timeStamp: DateTime.utc(2026, 12),
                ),
                category: 'NOUN',
                form: lemma,
                xp: lastUse.pointValue,
              ),
            ],
          );
      final words = [for (var i = 0; i < 40; i++) _word('w$i')];
      final constructs = [
        for (var i = 0; i < 40; i++)
          used(
            'w$i',
            i == 2 || i == 10
                ? ConstructUseTypeEnum.wa
                : ConstructUseTypeEnum.ta,
          ),
      ];
      for (var i = 0; i < 20; i++) {
        final order = AnalyticsPracticeSessionRepo.pickVocabWords(
          words,
          constructs,
        );
        expect(order.length, 40);
        expect(
          [for (final w in order.skip(38)) w.token.lemma.text],
          ['w2', 'w10'],
        );
      }
    });
  });

  // #10060: practice of a finished activity session's words.
  group('a finished activity session', () {
    ConstructUses word(
      Map<ConstructUseTypeEnum, String?> roomByUse, {
      String? practiceId,
    }) => ConstructUses(
      lemma: 'casa',
      constructType: ConstructTypeEnum.vocab,
      category: 'noun',
      uses: [
        for (final MapEntry(key: type, value: roomId) in roomByUse.entries)
          OneConstructUse(
            useType: type,
            lemma: 'casa',
            constructType: ConstructTypeEnum.vocab,
            metadata: ConstructUseMetaData(
              roomId: roomId,
              timeStamp: DateTime.utc(2026, 12),
              sessionId: practiceId,
            ),
            category: 'noun',
            form: 'casa',
            xp: type.pointValue,
          ),
      ],
    );
    bool used(Map<ConstructUseTypeEnum, String?> roomByUse) =>
        AnalyticsPracticeSessionRepo.usedInSession(word(roomByUse), 'r1');

    test('takes the words used or looked up in its room', () {
      expect(used({ConstructUseTypeEnum.wa: 'r1'}), isTrue);
      expect(used({ConstructUseTypeEnum.click: 'r1'}), isTrue);
      expect(used({ConstructUseTypeEnum.wa: 'r2'}), isFalse);
      expect(used({ConstructUseTypeEnum.corLM: null}), isFalse);
    });

    test('not those only heard there', () {
      expect(
        used({ConstructUseTypeEnum.hrd: 'r1', ConstructUseTypeEnum.wa: 'r2'}),
        isFalse,
      );
    });

    test(
      'nor those a practice of it recorded, from another chat\'s message',
      () {
        final practised = word({
          ConstructUseTypeEnum.corLA: 'r1',
          ConstructUseTypeEnum.pvm: 'r1',
        }, practiceId: 'p1');
        expect(
          AnalyticsPracticeSessionRepo.usedInSession(practised, 'r1'),
          isFalse,
        );
      },
    );

    test("the activity's other words follow, meaning only, without repeats, "
        'set phrases or paused words', () {
      final words = [_word('Casa')];
      AnalyticsPracticeSessionRepo.addPlanWords(
        words,
        [
          Vocab(lemma: 'casa', pos: 'noun'),
          Vocab(lemma: 'fresa', pos: 'noun'),
          Vocab(lemma: 'por favor', pos: 'phrase'),
          Vocab(lemma: 'precio', pos: 'noun'),
        ],
        except: {'precio'},
      );
      expect([for (final w in words) w.token.lemma.text], ['Casa', 'fresa']);
      expect(words.last.types, {PracticeExerciseTypeEnum.lemmaMeaning});
      expect(
        [for (final id in words.last.distractorCandidates) id.lemma],
        ['casa', 'precio'],
      );
    });

    test('keeps its scope when the start page changes the exercise types', () {
      final session = AnalyticsPracticeSessionModel.vocab(
        words: [_word('a')],
        vocabTypes: PracticeSkillsStore.vocabTypes,
        userL1: 'en',
        userL2: 'es',
        activityRoomId: 'r1',
        scopeLabel: 'At the fruit market',
      ).withVocabTypes({PracticeExerciseTypeEnum.lemmaMeaning});
      expect(session.activityRoomId, 'r1');
      expect(session.scopeLabel, 'At the fruit market');
    });
  });

  group('dealing', () {
    final words = [for (var i = 0; i < 15; i++) _word('w$i')];

    test('every word gets one exercise and the types come out even', () {
      final session = _session(words, PracticeSkillsStore.vocabTypes);

      expect(session.practiceTargets.length, 15);
      expect(_types(session), {
        'lemmaAudio': 4,
        'readAloud': 4,
        'lemmaEmoji': 4,
        'lemmaMeaning': 3,
      });
      expect(session.plannedPoints.length, 10);
    });

    test('words every type suits stay the same whatever the chips', () {
      final all = _session(words, PracticeSkillsStore.vocabTypes);
      for (final vocabTypes in [
        {PracticeExerciseTypeEnum.lemmaMeaning},
        {
          PracticeExerciseTypeEnum.lemmaAudio,
          PracticeExerciseTypeEnum.readAloud,
        },
        {PracticeExerciseTypeEnum.readAloud},
      ]) {
        expect(_lemmas(all.withVocabTypes(vocabTypes)), _lemmas(all));
      }
      expect(_types(all.withVocabTypes({PracticeExerciseTypeEnum.readAloud})), {
        'readAloud': 15,
      });
    });

    // Will, 2026-12-30.
    test('the next word that suits the types takes the place of one that '
        'does not', () {
      final session = _session(
        [
          _word('meaningOnly', {PracticeExerciseTypeEnum.lemmaMeaning}),
          ...words,
        ],
        {PracticeExerciseTypeEnum.lemmaAudio},
      );
      expect(_lemmas(session), [for (var i = 0; i < 10; i++) 'w$i']);
    });

    test('a session is as long as asked, or as there are suited words', () {
      final many = [for (var i = 0; i < 30; i++) _word('w$i')];
      final session = _session(many, PracticeSkillsStore.vocabTypes, size: 7);
      expect(_lemmas(session).length, 7);
      expect(session.practiceTargets.length, 14);
      expect(session.maxSize, 30);
      expect(
        _session([
          for (var i = 0; i < 70; i++) _word('w$i'),
        ], PracticeSkillsStore.vocabTypes).maxSize,
        50,
      );

      final longer = session.withSize(20);
      expect(_lemmas(longer).length, 20);
      expect(_lemmas(longer).take(7), _lemmas(session));

      final few = _session(many.take(6).toList(), {
        PracticeExerciseTypeEnum.readAloud,
      }, size: 20);
      expect(few.maxSize, 6);
      expect(few.plannedSize, 6);
      expect(_lemmas(few).length, 6);
    });

    test('the size asked for comes back when the types have the words', () {
      final session = _session(
        [
          for (var i = 0; i < 12; i++)
            _word('w$i', {
              PracticeExerciseTypeEnum.lemmaMeaning,
              if (i < 4) PracticeExerciseTypeEnum.lemmaEmoji,
            }),
        ],
        {PracticeExerciseTypeEnum.lemmaMeaning},
        size: 12,
      );
      final emoji = session.withVocabTypes({
        PracticeExerciseTypeEnum.lemmaEmoji,
      });
      expect(emoji.plannedSize, 4);
      expect(
        emoji.withVocabTypes({
          PracticeExerciseTypeEnum.lemmaMeaning,
        }).plannedSize,
        12,
      );
    });

    test('a session longer than the default finishes at its own length', () {
      final session = _session(
        [for (var i = 0; i < 30; i++) _word('w$i')],
        {PracticeExerciseTypeEnum.lemmaMeaning},
        size: 20,
      );
      for (var i = 0; i < 19; i++) {
        session.completeExercise();
      }
      expect(session.isComplete, isFalse);
      session.completeExercise();
      expect(session.isComplete, isTrue);
    });

    test('the most XP is every answer and both bonuses', () {
      int xp(PracticeExerciseTypeEnum type, {int size = 10}) =>
          _session(words, {type}, size: size).maxXp;
      // 5 and 2 bonuses; 3 and 2.
      expect(xp(PracticeExerciseTypeEnum.lemmaMeaning), 70);
      expect(xp(PracticeExerciseTypeEnum.lemmaMeaning, size: 5), 35);
      expect(xp(PracticeExerciseTypeEnum.lemmaEmoji), 50);
      // Four words heard; the word and seven others read.
      expect(xp(PracticeExerciseTypeEnum.lemmaAudio), 280);
      expect(xp(PracticeExerciseTypeEnum.readAloud), 490);
    });

    test('extra words need a message and to be able to take the type', () {
      ConstructUses seen(String lemma, {bool inMessage = true}) =>
          ConstructUses(
            lemma: lemma,
            constructType: ConstructTypeEnum.vocab,
            category: 'noun',
            uses: [
              OneConstructUse(
                useType: ConstructUseTypeEnum.ga,
                lemma: lemma,
                constructType: ConstructTypeEnum.vocab,
                metadata: ConstructUseMetaData(
                  roomId: inMessage ? 'r' : null,
                  eventId: inMessage ? 'e' : null,
                  timeStamp: DateTime.utc(2026, 12),
                ),
                category: 'noun',
                form: lemma,
                xp: 1,
              ),
            ],
          );
      final targets = VocabExtraTargetGenerator.get(
        [seen('casa'), seen('perro'), seen('pan', inMessage: false)],
        PracticeExerciseTypeEnum.lemmaEmoji,
        canTake: (construct) => construct.lemma != 'perro',
      );
      expect(
        [for (final t in targets) t.target.tokens.first.lemma.text],
        ['casa'],
      );
    });

    test('a type no word can take is unavailable', () {
      final session = _session([
        for (var i = 0; i < 10; i++)
          _word('w$i', {PracticeExerciseTypeEnum.lemmaMeaning}),
      ], PracticeSkillsStore.vocabTypes);

      expect(session.availableVocabTypes, {
        PracticeExerciseTypeEnum.lemmaMeaning,
      });
      expect(session.vocabTypes, {PracticeExerciseTypeEnum.lemmaMeaning});
    });

    test('chips none of the words can take fall back to what they can', () {
      final session = _session(
        [
          _word('a', {PracticeExerciseTypeEnum.lemmaMeaning}),
        ],
        {PracticeExerciseTypeEnum.readAloud},
      );

      expect(session.vocabTypes, {PracticeExerciseTypeEnum.lemmaMeaning});
      expect(_lemmas(session), ['a']);
    });
  });
}
