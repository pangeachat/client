import 'package:async/async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart' hide Result;

import 'package:fluffychat/features/connection_status/connection_status_controller.dart';
import 'package:fluffychat/features/course_plans/courses/course_missions_event.dart';
import 'package:fluffychat/features/course_plans/courses/course_plan_event.dart';
import 'package:fluffychat/features/quests/models/learning_objective_model.dart';
import 'package:fluffychat/features/quests/models/quest_plan_model.dart';
import 'package:fluffychat/features/quests/repo/quest_repo.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';
import 'package:fluffychat/routes/world/activity_course_resolver.dart';
import 'activity_session_fixtures.dart';
import 'courses/course_missions_fixtures.dart';
import 'get_test_client.dart';

/// source_course_id must be a genuinely-pinned course, never an arbitrary pick.
/// When an activity is opened without a selected course, it is attributed to a
/// matching course only when the match is UNAMBIGUOUS (exactly one).
void main() {
  late Client client;

  setUp(() async {
    client = await getTestClient();
  });
  tearDown(() async {
    await client.dispose();
  });

  Room room(String id) => Room(id: id, client: client);

  test('pins only when exactly one course matches; a tie is unscoped', () {
    expect(
      ActivityCourseResolver.unambiguousCourseId((
        matches: const [],
        complete: true,
      )),
      isNull,
      reason: 'no match → unscoped',
    );
    expect(
      ActivityCourseResolver.unambiguousCourseId((
        matches: [room('!c1:example.org')],
        complete: true,
      )),
      '!c1:example.org',
      reason: 'exactly one match, set complete → that course',
    );
    expect(
      ActivityCourseResolver.unambiguousCourseId((
        matches: [room('!c1:example.org'), room('!c2:example.org')],
        complete: true,
      )),
      isNull,
      reason: 'ambiguous → unscoped, never an arbitrary firstOrNull pick',
    );
  });

  test('a lone match from an INCOMPLETE set is not pinned', () {
    // Another joined course failed to resolve its quest, so this single
    // surviving match might not actually be unique — do not pin it.
    expect(
      ActivityCourseResolver.unambiguousCourseId((
        matches: [room('!c1:example.org')],
        complete: false,
      )),
      isNull,
      reason:
          'a lone survivor of a batch with an unresolved course must stay '
          'unscoped — it could mis-attribute source_course_id',
    );
  });

  /// A course lists an activity exactly when its course page shows it: its own
  /// Can-Do list, else its pins, else the plan's selection, else every activity
  /// of the Can-Do (client#9848).
  group('listsActivity', () {
    QuestOutline outline() => QuestOutline(
      quest: const QuestPlan(
        id: 'q1',
        name: '',
        description: '',
        targetLanguage: 'es',
        sequence: [
          QuestObjectiveStep(
            objective: LearningObjective(id: 'lo-1', objective: ''),
            wasMinted: false,
            activityIds: ['a2'],
          ),
          QuestObjectiveStep(
            objective: LearningObjective(id: 'lo-2', objective: ''),
            wasMinted: false,
          ),
        ],
      ),
      groups: [
        _group('lo-1', ['a1', 'a2']),
        _group('lo-2', ['b1', 'b2']),
      ],
      addedGroups: [
        _group('lo-3', ['c1']),
      ],
    );

    bool lists(
      String activityId, [
      CourseListRules rules = CourseListRules.none,
    ]) => ActivityCourseResolver.listsActivity(outline(), rules, activityId);

    test('no course: the plan\'s selection, else every activity', () {
      expect(lists('a2'), isTrue);
      expect(lists('a1'), isFalse, reason: 'the plan selects only a2');
      expect(lists('b1'), isTrue, reason: 'lo-2 selects none, so all show');
      expect(lists('c1'), isFalse, reason: 'only a course list adds lo-3');
      expect(lists('z9'), isFalse);
    });

    test('a course with no list it can read lists nothing, never the '
        'quest\'s (#9828)', () {
      for (final problem in CourseListProblem.values) {
        final rules = CourseListRules.unreadable(problem);
        for (final id in ['a1', 'a2', 'b1', 'b2', 'c1']) {
          expect(lists(id, rules), isFalse, reason: '$problem: $id');
        }
      }
    });

    test('its own list: only what it lists, a Can-Do it added included', () {
      final rules = CourseListRules(
        missions: CourseMissionsEvent.tryParse(
          copyContent({
            'lo-2': ['b2'],
            'lo-3': ['c1'],
          }),
        ),
      );
      expect(lists('b2', rules), isTrue);
      expect(lists('c1', rules), isTrue, reason: 'a Can-Do the teacher added');
      expect(lists('b1', rules), isFalse, reason: 'left out of its Can-Do');
      expect(lists('a1', rules), isFalse, reason: 'its Can-Do was removed');
      expect(lists('a2', rules), isFalse);
    });

    test('a Can-Do its list left with nothing lists its quest entry\'s, so a '
        'session started from one is this course\'s (#9988)', () {
      final rules = CourseListRules(
        missions: CourseMissionsEvent.tryParse(
          copyContent({
            'lo-1': [],
            'lo-2': ['gone'],
          }),
        ),
      );
      expect(lists('a2', rules), isTrue, reason: 'the entry selects a2');
      expect(lists('a1', rules), isFalse);
      expect(lists('b1', rules), isTrue, reason: 'lo-2 selects none');
      expect(lists('b2', rules), isTrue);
    });
  });

  /// The joined courses a session started from the map is shared into, and
  /// the one a map launch names: those whose course page shows the activity.
  group('matchingCourseSpaces', () {
    late List<String?> outlineScopes;

    setUp(() {
      QuestRepo.resetOutlineCacheForTest();
      QuestRepo.debugDisplayL1 = 'en';
      outlineScopes = [];
      QuestRepo.debugBuildOutline = (questId, {courseRoomId}) async {
        outlineScopes.add(courseRoomId);
        if (questId == 'q-broken') return Result.error('boom');
        if (questId == 'q-throws') throw StateError('outline bug');
        return Result.value(
          QuestOutline(
            quest: QuestPlan(
              id: questId,
              name: '',
              description: '',
              targetLanguage: questId == 'q-fr' ? 'fr' : 'es',
              sequence: const [
                QuestObjectiveStep(
                  objective: LearningObjective(id: 'lo-1', objective: ''),
                  wasMinted: false,
                ),
              ],
            ),
            groups: [
              _group('lo-1', ['a1', 'a2']),
            ],
          ),
        );
      };
    });
    tearDown(() {
      QuestRepo.debugBuildOutline = null;
      QuestRepo.debugDisplayL1 = null;
      QuestRepo.resetOutlineCacheForTest();
    });

    /// A joined course on [questId]. Its own list gives lo-1 the quest
    /// entry's activities unless [list] says otherwise; null [list] is a
    /// course with no list of its own.
    Room course(
      String id, {
      String questId = 'q1',
      Map<String, List<String>>? list = const {'lo-1': []},
    }) {
      final space = Room(id: id, client: client, membership: Membership.join);
      putState(space, EventTypes.RoomCreate, {
        'type': RoomCreationTypes.mSpace,
      });
      putPowerLevels(space);
      putState(
        space,
        PangeaEventTypes.coursePlan,
        CoursePlanEvent(uuid: questId, l2: 'es').toJson(),
      );
      if (list != null) putCopy(space, list);
      client.rooms.add(space);
      return space;
    }

    Future<CourseMatches> match(String activityId) =>
        ActivityCourseResolver.matchingCourseSpaces(client, activityId, 'es');

    test('two courses sharing a Can-Do: only the one that shows the activity '
        'gets its session', () async {
      final pinned = course(
        '!pinned:fakeServer.notExisting',
        list: {
          'lo-1': ['a1'],
        },
      );
      final listed = course(
        '!listed:fakeServer.notExisting',
        list: {
          'lo-1': ['a2'],
        },
      );

      final a1 = await match('a1');
      expect(a1.matches, [pinned]);
      expect(a1.complete, isTrue);
      expect(ActivityCourseResolver.unambiguousCourseId(a1), pinned.id);
      expect((await match('a2')).matches, [listed]);
      // Each course's outline is read as its course page reads it.
      expect(outlineScopes.toSet(), {pinned.id, listed.id});
    });

    test('a device known to be offline asks nothing and stays unscoped '
        '(#9883)', () async {
      final status = ConnectionStatusController.instance.status;
      final before = status.value;
      addTearDown(() => status.value = before);
      course('!offline:fakeServer.notExisting');
      status.value = ConnectionStatus.offline;

      final matches = await match('a1');
      expect(outlineScopes, isEmpty);
      expect(matches.complete, isFalse);
    });

    test('a course with no list of its own never matches, never its quest\'s, '
        'and leaves the set incomplete: what it will list is unknown '
        '(#9828)', () async {
      final shown = course('!shown:fakeServer.notExisting');
      course('!nolist:fakeServer.notExisting', list: null);
      final matches = await match('a1');
      expect(matches.matches, [shown]);
      expect(matches.complete, isFalse);
      expect(ActivityCourseResolver.unambiguousCourseId(matches), isNull);
      expect(outlineScopes, [shown.id], reason: 'its quest is never read');
    });

    test('a course in another language never matches', () async {
      course('!fr:fakeServer.notExisting', questId: 'q-fr');
      final matches = await match('a1');
      expect(matches.matches, isEmpty);
      expect(matches.complete, isTrue);
    });

    test('a course whose outline fails leaves the set incomplete', () async {
      final shown = course('!shown:fakeServer.notExisting');
      course('!broken:fakeServer.notExisting', questId: 'q-broken');
      final matches = await match('a1');
      expect(matches.matches, [shown]);
      expect(matches.complete, isFalse);
      expect(ActivityCourseResolver.unambiguousCourseId(matches), isNull);
    });

    test('a course whose outline throws is reported, once per course and '
        'error type, and leaves the set incomplete', () async {
      ErrorHandler.resetReportedOnceKeysForTest();
      addTearDown(ErrorHandler.resetReportedOnceKeysForTest);
      final shown = course('!shown:fakeServer.notExisting');
      course('!throws:fakeServer.notExisting', questId: 'q-throws');
      final matches = await match('a1');
      expect(matches.matches, [shown]);
      expect(matches.complete, isFalse);
      expect(
        ErrorHandler.reportedOnceKeysForTest,
        contains(
          'activity-course-resolver:!throws:fakeServer.notExisting:StateError',
        ),
      );
    });
  });
}

QuestObjectiveGroup _group(String loId, List<String> activityIds) =>
    QuestObjectiveGroup(
      objective: LearningObjective(id: loId, objective: ''),
      activities: [
        for (final id in activityIds)
          QuestActivity(
            activityId: id,
            plan: twoRoleActivityPlan(activityId: id),
          ),
      ],
    );
