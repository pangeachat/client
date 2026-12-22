import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/activity_sessions/activity_media_enum.dart';
import 'package:fluffychat/features/activity_sessions/activity_plan_model.dart';
import 'package:fluffychat/features/activity_sessions/activity_plan_request.dart';
import 'package:fluffychat/features/analytics/construct_type_enum.dart';
import 'package:fluffychat/features/analytics/construct_use_type_enum.dart';
import 'package:fluffychat/features/analytics/constructs_model.dart';
import 'package:fluffychat/features/quests/can_do_progress.dart';
import 'package:fluffychat/features/quests/can_do_stars.dart';
import 'package:fluffychat/features/quests/can_do_totals.dart';
import 'package:fluffychat/features/quests/lo_progression.dart';
import 'package:fluffychat/features/quests/mission_xp_cache.dart';
import 'package:fluffychat/features/quests/models/learning_objective_model.dart';
import 'package:fluffychat/features/quests/models/quest_plan_model.dart';
import 'package:fluffychat/features/quests/quests_client_extension.dart';
import 'package:fluffychat/features/quests/repo/quest_repo.dart';
import 'package:fluffychat/features/quests/session_xp.dart';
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

  /// The course's outline, asking for [xpToComplete].
  CourseLoOutline courseOf(QuestOutline outline, {int xpToComplete = 1000}) {
    final course = outline.toCourseLoOutline();
    return CourseLoOutline(
      courseId: course.courseId,
      orderedLoIds: course.orderedLoIds,
      activityIdsByLo: course.activityIdsByLo,
      lemmasByLo: course.lemmasByLo,
      credit: course.credit,
      xpToComplete: xpToComplete,
    );
  }

  SessionXp session(String activityId, String roomId, {int goalXp = 0}) =>
      SessionXp(
        activityId: activityId,
        roomId: roomId,
        goalXp: goalXp,
        goalsAt: null,
      );

  /// The entries the app posts for [course], a course room holding
  /// [childRoomIds], when the learner's counted sessions are [sessions].
  Future<Map<String, CanDoProgress>> post(
    CourseLoOutline course, {
    List<SessionXp> sessions = const [],
    List<String> childRoomIds = const [],
    CanDoStars stars = CanDoStars.none,
  }) async {
    final client = await getTestClient();
    addTearDown(client.dispose);
    final room = Room(id: '!course:example.org', client: client);
    void setState(String type, Map<String, Object?> content, String key) =>
        room.setState(
          StrippedStateEvent(
            type: type,
            content: content,
            senderId: '@teacher:example.org',
            stateKey: key,
          ),
        );
    setState(EventTypes.RoomCreate, {'type': RoomCreationTypes.mSpace}, '');
    for (final id in childRoomIds) {
      setState(EventTypes.SpaceChild, {
        'via': ['example.org'],
      }, id);
    }
    final cache = MissionXpCache.instance;
    return client.canDoProgress(
      course,
      course: room,
      totals: CanDoTotals.of(
        sessions: sessions,
        courses: [course],
        chatXpByRoom: cache.chatXpByRoom,
        speakingXpByRoom: cache.speakingXpByRoom,
        practiceXpByRoom: cache.practiceXpByRoom,
        practiceXpByLemma: cache.practiceXpByLemma,
      ),
      stars: stars,
    );
  }

  OneConstructUse use(
    ConstructUseTypeEnum type,
    int xp, {
    String lemma = 'casa',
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

  tearDown(() => MissionXpCache.instance.seed());

  test('every Mission the course carries, with its total and parts', () async {
    MissionXpCache.instance.seedUses([
      use(ConstructUseTypeEnum.wa, 100, roomId: 'r1'),
      use(ConstructUseTypeEnum.corLM, 1200),
      use(ConstructUseTypeEnum.corLM, 2000, lemma: 'viaje'),
    ]);
    final canDos = await post(
      courseOf(outline),
      sessions: [session('a1', 'r1', goalXp: 50)],
      childRoomIds: ['r1'],
    );

    final shown = canDos['shown']!;
    expect(shown.xp, 1350);
    expect(shown.breakdown.chat, 100);
    expect(shown.breakdown.goals, 50);
    expect(shown.breakdown.practice, 1200);
    expect(shown.bestXp, 1350);
    expect(shown.elsewhereXp, 0);
    expect(shown.completed, isTrue);

    // The course shows no activity for it, and the learner's XP on it is
    // still theirs.
    expect(canDos['hidden']!.xp, 2000);
  });

  test('completed is the best XP against the number asked for now', () async {
    final stars = CanDoStars(const {
      'shown': CanDoBest(bestXp: 1500, stars: 1),
    });
    Future<CanDoProgress> at(int number) async => (await post(
      courseOf(outline, xpToComplete: number),
      sessions: [session('a1', 'r1', goalXp: 150)],
      childRoomIds: ['r1'],
      stars: stars,
    ))['shown']!;

    final reached = await at(1500);
    expect((reached.xp, reached.bestXp, reached.completed), (150, 1500, true));
    final raised = await at(2000);
    expect((raised.xp, raised.bestXp, raised.completed), (150, 1500, false));
  });

  test('the message and goal XP from outside the course is reported', () async {
    MissionXpCache.instance.seedUses([
      use(ConstructUseTypeEnum.wa, 100, roomId: 'here'),
      use(ConstructUseTypeEnum.wa, 30, roomId: 'outside'),
      use(ConstructUseTypeEnum.corLM, 7, roomId: 'outside'),
    ]);
    final entry = (await post(
      courseOf(outline),
      sessions: [session('a1', 'here'), session('a1', 'outside', goalXp: 50)],
      childRoomIds: ['here'],
    ))['shown']!;
    expect(entry.xp, 187);
    expect(entry.elsewhereXp, 80);
    expect(entry.toJson()['elsewhere_xp'], 80);
  });

  test('skills, practice and speaking by use cover the same sessions and '
      'words as the total', () async {
    // Through the cache's own read: 'perro' nets below zero, so it credits
    // neither the practice nor its split; an in-room use outside any counted
    // session credits neither either.
    MissionXpCache.instance.seedUses([
      use(ConstructUseTypeEnum.corLM, 10),
      use(ConstructUseTypeEnum.incLM, -2),
      use(ConstructUseTypeEnum.corRA, 4),
      use(ConstructUseTypeEnum.corGC, 5, roomId: 'r1'),
      use(ConstructUseTypeEnum.pvm, 20, roomId: 'r1'),
      use(ConstructUseTypeEnum.pvc, 12, roomId: 'r1'),
      use(ConstructUseTypeEnum.corLM, 2, lemma: 'perro'),
      use(ConstructUseTypeEnum.incLM, -5, lemma: 'perro'),
      use(ConstructUseTypeEnum.corGC, 7, roomId: 'uncounted'),
    ]);
    final entry = (await post(
      courseOf(
        QuestOutline(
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
        ),
      ),
      sessions: [session('a1', 'r1')],
    ))['shown']!;

    expect(entry.breakdown.practice, 17);
    expect(entry.practiceByUse, {
      'corLM': 10,
      'incLM': -2,
      'corRA': 4,
      'corGC': 5,
    });
    expect(entry.breakdown.speaking, 32);
    expect(entry.speakingByUse, {'pvm': 20, 'pvc': 12});
    expect(entry.toJson()['speaking_by_use'], {'pvm': 20, 'pvc': 12});
    expect(entry.skills!.values.fold<int>(0, (a, b) => a + b), entry.xp);
  });

  test('an entry with no speaking leaves it out', () async {
    MissionXpCache.instance.seedUses([use(ConstructUseTypeEnum.corLM, 5)]);
    final entry = (await post(courseOf(outline)))['shown']!;
    expect(entry.speakingByUse, isNull);
    expect(entry.toJson(), isNot(contains('speaking_by_use')));
    expect(entry.completed, isFalse);
  });
}
