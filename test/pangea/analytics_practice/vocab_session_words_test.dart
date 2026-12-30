import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/features/activity_sessions/activity_plan_model.dart';
import 'package:fluffychat/features/analytics/construct_type_enum.dart';
import 'package:fluffychat/features/analytics/construct_use_model.dart';
import 'package:fluffychat/features/analytics/construct_use_type_enum.dart';
import 'package:fluffychat/features/analytics/constructs_model.dart';
import 'package:fluffychat/pangea/lemmas/lemma.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/construct_analytics_details/learning_skills_enum.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/analytics_practice_session_model.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/analytics_practice_session_repo.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/practice_skills_store.dart';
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
  Set<LearningSkillsEnum> skills = PracticeSkillsStore.vocabSkills,
]) => PracticeWord(token: _token(lemma), skills: skills);

AnalyticsPracticeSessionModel _session(
  List<PracticeWord> words,
  Set<LearningSkillsEnum> skills,
) => AnalyticsPracticeSessionModel.vocab(
  words: words,
  skills: skills,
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
        [_ranked('a'), _ranked('b'), _ranked('c')],
        [_ranked('b'), _ranked('d')],
        skillsOf: (_) => PracticeSkillsStore.vocabSkills,
        total: 15,
      );
      expect([for (final w in words) w.token.lemma.text], ['a', 'b', 'd', 'c']);
    });

    test('stops at the session size', () {
      final words = AnalyticsPracticeSessionRepo.rankVocabWords(
        [for (var i = 0; i < 20; i++) _ranked('m$i')],
        [for (var i = 0; i < 20; i++) _ranked('l$i')],
        skillsOf: (_) => PracticeSkillsStore.vocabSkills,
        total: 15,
      );
      expect(words.length, 15);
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
      expect(words.last.skills, {LearningSkillsEnum.reading});
      expect(
        [for (final id in words.last.distractorCandidates) id.lemma],
        ['casa', 'precio'],
      );
    });

    test('keeps its scope when the start page changes the exercise types', () {
      final session = AnalyticsPracticeSessionModel.vocab(
        words: [_word('a')],
        skills: PracticeSkillsStore.vocabSkills,
        userL1: 'en',
        userL2: 'es',
        activityRoomId: 'r1',
        scopeLabel: 'At the fruit market',
      ).withSkills({LearningSkillsEnum.reading});
      expect(session.activityRoomId, 'r1');
      expect(session.scopeLabel, 'At the fruit market');
    });
  });

  group('dealing', () {
    final words = [for (var i = 0; i < 15; i++) _word('w$i')];

    test('every word gets one exercise and the types come out even', () {
      final session = _session(words, PracticeSkillsStore.vocabSkills);

      expect(session.practiceTargets.length, 15);
      expect(_types(session), {
        'lemmaAudio': 5,
        'readAloud': 5,
        'lemmaMeaning': 5,
      });
      expect(session.plannedPoints.length, 10);
    });

    test('the words stay the same whatever the chips', () {
      final all = _session(words, PracticeSkillsStore.vocabSkills);
      for (final skills in [
        {LearningSkillsEnum.reading},
        {LearningSkillsEnum.hearing, LearningSkillsEnum.speaking},
        {LearningSkillsEnum.speaking},
      ]) {
        expect(_lemmas(all.withSkills(skills)), _lemmas(all));
      }
      expect(_types(all.withSkills({LearningSkillsEnum.speaking})), {
        'readAloud': 15,
      });
    });

    test('a word left with no exercise drops out and no spare replaces it', () {
      final mixed = [
        _word('meaningOnly', {LearningSkillsEnum.reading}),
        ...words.skip(1),
      ];
      final session = _session(mixed, {LearningSkillsEnum.hearing});

      expect(_lemmas(session), [for (var i = 1; i < 10; i++) 'w$i']);
      expect(session.practiceTargets.length, 14);
    });

    test('a type no planned word can take is unavailable', () {
      final session = _session([
        for (var i = 0; i < 10; i++) _word('w$i', {LearningSkillsEnum.reading}),
        _word('spare'),
      ], PracticeSkillsStore.vocabSkills);

      expect(session.availableSkills, {LearningSkillsEnum.reading});
      expect(session.skills, {LearningSkillsEnum.reading});
    });

    test('chips none of the words can take fall back to what they can', () {
      final session = _session(
        [
          _word('a', {LearningSkillsEnum.reading}),
        ],
        {LearningSkillsEnum.speaking},
      );

      expect(session.skills, {LearningSkillsEnum.reading});
      expect(_lemmas(session), ['a']);
    });
  });
}
