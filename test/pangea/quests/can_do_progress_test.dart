import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/activity_sessions/activity_media_enum.dart';
import 'package:fluffychat/features/activity_sessions/activity_plan_model.dart';
import 'package:fluffychat/features/activity_sessions/activity_plan_request.dart';
import 'package:fluffychat/features/analytics/construct_type_enum.dart';
import 'package:fluffychat/features/analytics/construct_use_type_enum.dart';
import 'package:fluffychat/features/analytics/constructs_model.dart';
import 'package:fluffychat/features/quests/activity_family.dart';
import 'package:fluffychat/features/quests/can_do_progress.dart';
import 'package:fluffychat/features/quests/mission_xp_cache.dart';
import 'package:fluffychat/features/quests/models/learning_objective_model.dart';
import 'package:fluffychat/features/quests/models/quest_plan_model.dart';
import 'package:fluffychat/features/quests/quest_progression_resolver.dart';
import 'package:fluffychat/features/quests/quests_client_extension.dart';
import 'package:fluffychat/features/quests/repo/quest_repo.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/construct_analytics_details/learning_skills_enum.dart';
import 'package:fluffychat/routes/settings/settings_learning/language_level_type_enum.dart';
import '../get_test_client.dart';

/// A course's Missions as its progress record carries them (client#9643): the
/// ring's XP, the split's parts, and the star.
void main() {
  ActivityPlanModel plan(String id, String lemma) => ActivityPlanModel(
    req: ActivityPlanRequest(
      topic: '',
      mode: '',
      objective: '',
      media: MediaEnum.nan,
      cefrLevel: LanguageLevelTypeEnum.a2,
      languageOfInstructions: 'en',
      targetLanguage: 'es',
      numberOfParticipants: 2,
    ),
    title: '',
    learningObjective: '',
    instructions: '',
    vocab: [Vocab(lemma: lemma, pos: 'noun')],
    activityId: id,
    roles: const {},
  );

  QuestObjectiveGroup group(
    String loId, {
    List<QuestActivity> activities = const [],
    List<QuestActivity> hiddenActivities = const [],
  }) => QuestObjectiveGroup(
    objective: LearningObjective(id: loId, objective: loId),
    activities: activities,
    hiddenActivities: hiddenActivities,
  );

  final outline = QuestOutline(
    quest: QuestPlan(
      id: 'q1',
      name: '',
      description: '',
      targetLanguage: 'es',
      sequence: [
        for (final loId in ['shown', 'hidden'])
          QuestObjectiveStep(
            objective: LearningObjective(id: loId, objective: loId),
            wasMinted: false,
          ),
      ],
    ),
    groups: [
      group(
        'shown',
        activities: [QuestActivity(activityId: 'a1', plan: plan('a1', 'casa'))],
      ),
      group(
        'hidden',
        hiddenActivities: [
          QuestActivity(activityId: 'b1', plan: plan('b1', 'viaje')),
        ],
      ),
    ],
  );

  tearDown(() => MissionXpCache.instance.seed());

  test(
    'every Mission the course carries, with the ring\'s XP and star',
    () async {
      final client = await getTestClient();
      MissionXpCache.instance.seed(
        practiceXpByLemma: {'casa': 1200, 'viaje': 2000},
      );
      final canDos = client.canDoProgress(
        outline,
        xpToComplete: 1000,
        xpByActivity: const {'a1': 150},
        byActivity: const {'a1': MissionXpBreakdown(chat: 100, goals: 50)},
      );

      final shown = canDos['shown']!;
      expect(shown.xp, 1350);
      expect(shown.breakdown.total, shown.xp);
      expect(shown.breakdown.practice, 1200);
      expect(shown.completed, isTrue);

      // Its activity is hidden, so the course page gives it no star, however
      // much XP its words have earned.
      final hidden = canDos['hidden']!;
      expect(hidden.xp, 2000);
      expect(hidden.completed, isFalse);
      await client.dispose();
    },
  );

  test(
    'a recorded completion stays complete after the threshold rises',
    () async {
      final client = await getTestClient();
      final canDos = client.canDoProgress(
        outline,
        xpToComplete: 1000,
        xpByActivity: const {'a1': 150},
        byActivity: const {'a1': MissionXpBreakdown(chat: 100, goals: 50)},
        recorded: {
          'shown': CanDoProgress(
            xp: 150,
            breakdown: const MissionXpBreakdown(chat: 100, goals: 50),
            completed: true,
            firstCompletedAt: DateTime.utc(2026, 10, 20),
            xpToCompleteAtFirstCompletion: 100,
          ),
        },
      );
      expect(canDos['shown']!.xp, 150);
      expect(canDos['shown']!.completed, isTrue);
      await client.dispose();
    },
  );

  test('skills credit the activity\'s family and removed activities', () async {
    final client = await getTestClient();
    Room room(String id) => Room(id: id, client: client);
    MissionXpCache.instance.seed(
      skillXpByRoom: {
        for (final (id, xp) in [('copy', 10), ('gone', 20), ('other', 40)])
          id: {LearningSkillsEnum.writing: xp},
      },
    );
    final credited = QuestObjectiveGroup(
      objective: LearningObjective(id: 'lo', objective: 'lo'),
      activities: [QuestActivity(activityId: 'a1', plan: plan('a1', 'casa'))],
      credit: const CourseCredit(
        family: {'copy': 'a1', 'a1': 'a1', 'gone': 'gone', 'other': 'other'},
        removedByLo: {
          'lo': ['gone'],
        },
      ),
    );
    final skills = client.missionSkillXp(
      credited,
      sessionsByActivity: {
        'copy': [room('copy')],
        'gone': [room('gone')],
        'other': [room('other')],
      },
    );
    expect(skills, {LearningSkillsEnum.writing: 30});
    await client.dispose();
  });

  test('practice by use covers the same rooms and words as practice', () async {
    final client = await getTestClient();
    Room room(String id) => Room(id: id, client: client);
    MissionXpCache.instance.seed(
      practiceXpByLemma: {'casa': 12, 'perro': 50},
      practiceXpByUseByLemma: {
        'casa': {
          ConstructUseTypeEnum.corLM: 14,
          ConstructUseTypeEnum.incLM: -2,
        },
        'perro': {ConstructUseTypeEnum.corLA: 50},
      },
      practiceXpByUseByRoom: {
        'copy': {ConstructUseTypeEnum.corGC: 5},
        'other': {ConstructUseTypeEnum.corWL: 40},
      },
    );
    final credited = QuestObjectiveGroup(
      objective: LearningObjective(id: 'lo', objective: 'lo'),
      activities: [QuestActivity(activityId: 'a1', plan: plan('a1', 'casa'))],
      credit: const CourseCredit(family: {'copy': 'a1', 'a1': 'a1'}),
    );
    final byUse = client.missionPracticeXpByUse(
      credited,
      sessionsByActivity: {
        'copy': [room('copy')],
        'other': [room('other')],
      },
    );
    expect(byUse, {
      ConstructUseTypeEnum.corLM: 14,
      ConstructUseTypeEnum.incLM: -2,
      ConstructUseTypeEnum.corGC: 5,
    });
    expect(CanDoProgress.practiceByUseOf(byUse), {
      'corLM': 14,
      'incLM': -2,
      'corGC': 5,
    });
    await client.dispose();
  });

  test('a posted entry\'s practice by use adds up to its practice', () async {
    final client = await getTestClient();
    OneConstructUse use(
      ConstructUseTypeEnum type,
      int xp,
      String lemma, {
      String? roomId,
    }) => OneConstructUse(
      useType: type,
      lemma: lemma,
      constructType: ConstructTypeEnum.vocab,
      metadata: ConstructUseMetaData(
        roomId: roomId,
        timeStamp: DateTime(2026, 11, 30),
      ),
      category: 'NOUN',
      form: lemma,
      xp: xp,
    );
    // Through the cache's own read: 'perro' nets below zero, so it credits
    // neither the practice nor its split; an in-room use outside any saved
    // session credits neither either.
    MissionXpCache.instance.seedUses([
      use(ConstructUseTypeEnum.corLM, 10, 'casa'),
      use(ConstructUseTypeEnum.incLM, -2, 'casa'),
      use(ConstructUseTypeEnum.corRA, 4, 'casa'),
      use(ConstructUseTypeEnum.pvm, 3, 'casa'),
      use(ConstructUseTypeEnum.corLM, 2, 'perro'),
      use(ConstructUseTypeEnum.incLM, -5, 'perro'),
      use(ConstructUseTypeEnum.corGC, 7, 'casa', roomId: 'unsaved'),
    ]);
    final twoWords = QuestOutline(
      quest: outline.quest,
      groups: [
        group(
          'shown',
          activities: [
            QuestActivity(activityId: 'a1', plan: plan('a1', 'casa')),
            QuestActivity(activityId: 'a2', plan: plan('a2', 'perro')),
          ],
        ),
      ],
    );
    final entry = client.canDoProgress(
      twoWords,
      xpToComplete: 1000,
      xpByActivity: const {},
      byActivity: const {},
    )['shown']!;
    expect(entry.breakdown.practice, 15);
    expect(entry.practiceByUse, {
      'corLM': 10,
      'incLM': -2,
      'corRA': 4,
      'pvm': 3,
    });
    expect(
      entry.practiceByUse!.values.fold<int>(0, (a, b) => a + b),
      entry.breakdown.practice,
    );
    await client.dispose();
  });

  test('practice by use reads the same observation as the breakdown', () async {
    final client = await getTestClient();
    // The writer reads the breakdown, then awaits; the cache moving on
    // meanwhile must not reach the split, or it would no longer add up.
    MissionXpCache.instance.seed(
      practiceXpByUseByRoom: {
        'r1': {ConstructUseTypeEnum.corGC: 9},
      },
    );
    final entry = client.canDoProgress(
      outline,
      xpToComplete: 1000,
      xpByActivity: const {'a1': 5},
      byActivity: const {'a1': MissionXpBreakdown(practice: 5)},
      sessionsByActivity: {
        'a1': [Room(id: 'r1', client: client)],
      },
      practiceXpByUseByRoom: const {
        'r1': {ConstructUseTypeEnum.corGC: 5},
      },
    )['shown']!;
    expect(entry.breakdown.practice, 5);
    expect(entry.practiceByUse, {'corGC': 5});
    await client.dispose();
  });

  test('a posted entry\'s speaking by use splits its speaking, calls apart '
      'from voice messages', () async {
    final client = await getTestClient();
    OneConstructUse spoke(ConstructUseTypeEnum type, int xp) => OneConstructUse(
      useType: type,
      lemma: 'casa',
      constructType: ConstructTypeEnum.vocab,
      metadata: ConstructUseMetaData(
        roomId: 'r1',
        timeStamp: DateTime(2026, 11, 30),
      ),
      category: 'NOUN',
      form: 'casa',
      xp: xp,
    );
    // Through the cache's own read of the uses, as the writer posts it.
    MissionXpCache.instance.seedUses([
      spoke(ConstructUseTypeEnum.pvm, 20),
      spoke(ConstructUseTypeEnum.pvc, 12),
    ]);
    final entry = client.canDoProgress(
      outline,
      xpToComplete: 1000,
      xpByActivity: const {'a1': 32},
      byActivity: const {'a1': MissionXpBreakdown(speaking: 32)},
      sessionsByActivity: {
        'a1': [Room(id: 'r1', client: client)],
      },
    )['shown']!;
    expect(entry.speakingByUse, {'pvm': 20, 'pvc': 12});
    expect(
      entry.speakingByUse!.values.fold<int>(0, (a, b) => a + b),
      entry.breakdown.speaking,
    );
    expect(entry.toJson()['speaking_by_use'], {'pvm': 20, 'pvc': 12});
    // No speaking: the key is left out.
    final silent = client.canDoProgress(
      outline,
      xpToComplete: 1000,
      xpByActivity: const {'a1': 5},
      byActivity: const {'a1': MissionXpBreakdown(practice: 5)},
      sessionsByActivity: {
        'a1': [Room(id: 'r1', client: client)],
      },
      speakingXpByUseByRoom: const {},
    )['shown']!;
    expect(silent.speakingByUse, isNull);
    expect(silent.toJson(), isNot(contains('speaking_by_use')));
    await client.dispose();
  });

  test('below the threshold is not complete', () async {
    final client = await getTestClient();
    final canDos = client.canDoProgress(
      outline,
      xpToComplete: 1000,
      xpByActivity: const {'a1': 150},
      byActivity: const {'a1': MissionXpBreakdown(chat: 100, goals: 50)},
    );
    expect(canDos['shown']!.xp, 150);
    expect(canDos['shown']!.completed, isFalse);
    await client.dispose();
  });
}
