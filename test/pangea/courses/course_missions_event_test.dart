import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:async/async.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';
import 'package:matrix/matrix.dart' hide Result;

import 'package:fluffychat/features/activity_sessions/activity_media_enum.dart';
import 'package:fluffychat/features/activity_sessions/activity_mode.dart';
import 'package:fluffychat/features/activity_sessions/activity_plan_model.dart';
import 'package:fluffychat/features/activity_sessions/activity_plan_request.dart';
import 'package:fluffychat/features/course_plans/courses/can_do_list_not_saved_exception.dart';
import 'package:fluffychat/features/course_plans/courses/course_list_unreadable_exception.dart';
import 'package:fluffychat/features/course_plans/courses/course_missions_event.dart';
import 'package:fluffychat/features/course_plans/courses/course_plan_event.dart';
import 'package:fluffychat/features/course_plans/courses/course_plan_room_extension.dart';
import 'package:fluffychat/features/quests/models/learning_objective_model.dart';
import 'package:fluffychat/features/quests/models/quest_activity_card.dart';
import 'package:fluffychat/features/quests/models/quest_plan_model.dart';
import 'package:fluffychat/features/quests/quest_objectives_loader.dart';
import 'package:fluffychat/features/quests/repo/quest_repo.dart';
import 'package:fluffychat/pangea/common/constants/default_power_level.dart';
import 'package:fluffychat/pangea/common/network/pangea_http_exception.dart';
import 'package:fluffychat/pangea/common/network/rate_limit_pause.dart';
import 'package:fluffychat/pangea/common/utils/async_state.dart';
import 'package:fluffychat/routes/chat/chat_details/teacher_mode_model.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';
import 'package:fluffychat/routes/settings/settings_learning/language_level_type_enum.dart';
import '../activity_session_fixtures.dart';
import '../get_test_client.dart';
import 'course_missions_fixtures.dart';

/// The course's own copy (content-studio.instructions.md): parsed strictly,
/// snapshotted from the shown list at creation, and applied to the
/// course-scoped map's markers.
void main() {
  // ErrorHandler reads the app's lifecycle state for a timeout it reports.
  TestWidgetsFlutterBinding.ensureInitialized();

  group('CourseMissionsEvent.tryParse', () {
    Map<String, dynamic> valid() => copyContent(
      {
        'lo-b': ['b1'],
        'lo-a': ['a1', 'a2'],
      },
      revision: 3,
      timeZone: 'America/New_York',
      notes: {'lo-b': 'Lesson 6'},
      dueAt: {'lo-b': '2026-10-20T21:00:00Z'},
    );

    test('reads a valid copy in its order', () {
      final copy = CourseMissionsEvent.tryParse(valid())!;
      expect(copy.revision, 3);
      expect(copy.timeZone, 'America/New_York');
      expect(copy.missions.map((m) => m.loId), ['lo-b', 'lo-a']);
      expect(copy.missions.first.note, 'Lesson 6');
      expect(copy.missions.first.dueAt, DateTime.utc(2026, 10, 20, 21));
      expect(copy.missions.last.activityIds, ['a1', 'a2']);
    });

    test('round-trips through toJson', () {
      final copy = CourseMissionsEvent.tryParse(valid())!;
      final again = CourseMissionsEvent.tryParse(copy.toJson())!;
      expect(again.toJson(), copy.toJson());
      expect(again.missions.first.dueAt, DateTime.utc(2026, 10, 20, 21));
    });

    final invalid = <String, Map<String, dynamic> Function()>{
      'version 3': () => valid()..['version'] = 3,
      'revision 0': () => valid()..['revision'] = 0,
      'revision as a string': () => valid()..['revision'] = '3',
      'missions missing': () => valid()..remove('missions'),
      'time zone not a string': () => valid()..['time_zone'] = 5,
      'a duplicate Can-Do': () => copyContent({'lo-a': []})
        ..['missions'] = [
          {'lo_id': 'lo-a', 'activity_ids': <String>[]},
          {'lo_id': 'lo-a', 'activity_ids': <String>[]},
        ],
      'a non-string activity id': () =>
          copyContent({'lo-a': []})
            ..['missions'] = [
              {
                'lo_id': 'lo-a',
                'activity_ids': ['a1', 2],
              },
            ],
      'an empty Can-Do id': () => copyContent({'': []}),
      'a 281-character note': () =>
          copyContent({'lo-a': []}, notes: {'lo-a': 'x' * 281}),
      'an unreadable due date': () =>
          copyContent({'lo-a': []}, dueAt: {'lo-a': 'next tuesday'}),
      'a due date with no offset (not an instant)': () =>
          copyContent({'lo-a': []}, dueAt: {'lo-a': '2026-10-20T21:00:00'}),
      'a date-only due date': () =>
          copyContent({'lo-a': []}, dueAt: {'lo-a': '2026-10-20'}),
    };
    for (final entry in invalid.entries) {
      test('rejects ${entry.key}', () {
        expect(CourseMissionsEvent.tryParse(entry.value()), isNull);
      });
    }

    test('accepts a due date with an explicit offset', () {
      expect(
        CourseMissionsEvent.tryParse(
          copyContent(
            {'lo-a': []},
            dueAt: {'lo-a': '2026-10-20T17:00:00-04:00'},
          ),
        )!.missions.single.dueAt,
        DateTime.utc(2026, 10, 20, 21),
      );
    });

    test('accepts a 280-character note', () {
      expect(
        CourseMissionsEvent.tryParse(
          copyContent({'lo-a': []}, notes: {'lo-a': 'x' * 280}),
        ),
        isNotNull,
      );
    });
  });

  group('CourseMissionsEvent.tryParse, version 2 (the trip)', () {
    Map<String, dynamic> trip() => {
      'version': 2,
      'revision': 4,
      'time_zone': 'America/Mexico_City',
      'start_date': '2026-11-02',
      'missions': [
        {
          'lo_id': 'lo-a',
          'activity_ids': ['a1', 'a2'],
          'city': {
            'name': 'Mexico City',
            'lat_e6': 19444400,
            'lng_e6': -99132900,
          },
          'due_at': '2026-11-09T05:59:00Z',
        },
        {
          'lo_id': 'lo-b',
          'activity_ids': ['b1'],
        },
      ],
    };

    test('reads the start date and each Mission\'s city', () {
      final copy = CourseMissionsEvent.tryParse(trip())!;
      expect(copy.isTrip, isTrue);
      expect(copy.isDated, isTrue);
      expect(copy.startDate, DateTime(2026, 11, 2));
      expect(copy.missions.first.city?.name, 'Mexico City');
      expect(copy.missions.first.city?.point, const LatLng(19.4444, -99.1329));
      // A Mission whose pins fall under no listed city has none.
      expect(copy.missions.last.city, isNull);
    });

    test('round-trips through toJson', () {
      final copy = CourseMissionsEvent.tryParse(trip())!;
      final json = copy.toJson();
      expect(json['version'], 2);
      expect(json['start_date'], '2026-11-02');
      expect(CourseMissionsEvent.tryParse(json)!.toJson(), json);
    });

    test('an undated trip has no start date and runs by progress', () {
      final copy = CourseMissionsEvent.tryParse(trip()..remove('start_date'))!;
      expect(copy.isDated, isFalse);
      expect(copy.toJson().containsKey('start_date'), isFalse);
    });

    test('a version 1 record keeps its start date and is still no trip', () {
      final v1 = trip()..['version'] = 1;
      final copy = CourseMissionsEvent.tryParse(v1)!;
      expect(copy.isTrip, isFalse);
      expect(copy.isDated, isFalse);
      expect(copy.startDate, DateTime(2026, 11, 2));
      expect(copy.missions.first.city, isNull);
    });

    test('an unreadable start date does not refuse a version 1 record', () {
      for (final start in ['2026-13-40', 20261102]) {
        final v1 = trip()
          ..['version'] = 1
          ..['start_date'] = start;
        expect(CourseMissionsEvent.tryParse(v1)!.startDate, isNull);
      }
    });

    final invalid = <String, Map<String, dynamic> Function()>{
      'a start date that is not a date': () =>
          trip()..['start_date'] = '2026-11-02T00:00',
      'a start date that is not a string': () =>
          trip()..['start_date'] = 20261102,
      'a start date with no such day': () =>
          trip()..['start_date'] = '2026-13-40',
      'a city with no name': () =>
          trip()..['missions'][0]['city'] = {'lat_e6': 1, 'lng_e6': 1},
      'a city off the globe': () => trip()
        ..['missions'][0]['city'] = {
          'name': 'X',
          'lat_e6': 91000000,
          'lng_e6': 0,
        },
      'a city with a string position': () => trip()
        ..['missions'][0]['city'] = {'name': 'X', 'lat_e6': '1', 'lng_e6': 1},
      'a city with a decimal position (Matrix has no floats)': () => trip()
        ..['missions'][0]['city'] = {'name': 'X', 'lat_e6': 19.4, 'lng_e6': 1},
      'a city that is not a map': () =>
          trip()..['missions'][0]['city'] = 'Paris',
    };
    for (final entry in invalid.entries) {
      test('refuses ${entry.key}', () {
        expect(CourseMissionsEvent.tryParse(entry.value()), isNull);
      });
    }
  });

  group('room.courseMissions', () {
    late Client client;
    late Room room;

    setUp(() async {
      client = await getTestClient();
      room = Room(
        id: '!course:fakeServer.notExisting',
        client: client,
        membership: Membership.join,
      );
      putPowerLevels(room);
    });
    tearDown(() => client.dispose());

    test('counts a copy a course admin sent', () {
      putCopy(room, {
        'lo-a': ['a1'],
      });
      expect(room.courseMissions?.missions.single.loId, 'lo-a');
      expect(room.courseListRules.revision, 1);
    });

    test('counts a copy whose sender lost admin since (client#10313)', () {
      putCopy(room, {
        'lo-a': ['a1'],
      });
      putState(room, EventTypes.RoomPowerLevels, {
        'users': {kTeacher: 0},
      });
      expect(room.courseMissions?.missions.single.loId, 'lo-a');
    });

    test('no copy reads as none', () {
      expect(room.courseMissions, isNull);
    });

    test('an emptied copy is no list at all, as Matrix clears state; a '
        'malformed one is a damaged list', () {
      putState(room, PangeaEventTypes.courseMissions, const {});
      expect(room.courseListRules.problem, CourseListProblem.missing);

      for (final malformed in [
        const {'version': 1, 'revision': 0, 'missions': <Object>[]},
        const {'version': 0},
        const {'version': '2'},
        const {'revision': 1},
      ]) {
        putState(room, PangeaEventTypes.courseMissions, malformed);
        expect(
          room.courseListRules.problem,
          CourseListProblem.damaged,
          reason: '$malformed',
        );
      }
    });

    test('a trip copy that cannot be read is damaged, not a newer format', () {
      putState(room, PangeaEventTypes.courseMissions, {
        ...copyContent({
          'lo-a': ['a1'],
        }),
        'version': CourseMissionsEvent.tripVersion,
        'start_date': 'soon',
      });
      expect(room.courseListRules.problem, CourseListProblem.damaged);
    });

    test('a copy in a newer format is its own problem, never a damaged list '
        '(client#10346)', () {
      putState(room, PangeaEventTypes.courseMissions, {
        ...copyContent({
          'lo-a': ['a1'],
        }),
        'version': CourseMissionsEvent.tripVersion + 1,
      });
      expect(room.courseListRules.problem, CourseListProblem.newerFormat);
      expect(room.courseMissions, isNull);
    });
  });

  test('new course spaces require power level 100 to send the copy', () {
    final events =
        RoomDefaults.defaultSpacePowerLevelsContent()['events'] as Map;
    expect(events[PangeaEventTypes.courseMissions], 100);
  });

  group('CourseMissionsEvent.snapshotOf (creation copy)', () {
    QuestObjectiveGroup group(String lo, List<String> ids) =>
        QuestObjectiveGroup(
          objective: LearningObjective(id: lo, objective: lo),
          activities: [
            for (final id in ids)
              QuestActivity(activityId: id, plan: _plan(id)),
          ],
        );
    QuestObjectiveStep step(String lo, [List<String>? selected]) =>
        QuestObjectiveStep(
          objective: LearningObjective(id: lo, objective: lo),
          wasMinted: false,
          activityIds: selected,
        );
    // lo-2 selects two of its three listed activities; lo-1 selects none;
    // lo-3 selects one the listing no longer returns.
    final outline = QuestOutline(
      quest: QuestPlan(
        id: 'q1',
        name: '',
        description: '',
        targetLanguage: 'es',
        sequence: [
          step('lo-2', ['b2', 'b1']),
          step('lo-1'),
          step('lo-3', ['gone']),
        ],
      ),
      groups: [
        group('lo-2', ['b1', 'b2', 'b3']),
        group('lo-1', ['a1', 'a2']),
        group('lo-3', ['c1']),
      ],
    );

    test('every Can-Do in order with its listed selection, revision 1, no '
        'time zone; one with nothing selected starts empty, not with the '
        'whole listing (#9864)', () {
      final json = CourseMissionsEvent.snapshotOf(outline).toJson();
      expect(json, {
        'version': 1,
        'revision': 1,
        'missions': [
          {
            'lo_id': 'lo-2',
            'activity_ids': ['b2', 'b1'],
          },
          {'lo_id': 'lo-1', 'activity_ids': <String>[]},
          {'lo_id': 'lo-3', 'activity_ids': <String>[]},
        ],
      });
      // And it reads back as a valid copy.
      expect(CourseMissionsEvent.tryParse(json), isNotNull);
    });

    test('pins win over the selection; a stale pin falls to it', () {
      final copy = CourseMissionsEvent.snapshotOf(
        outline,
        pins: {
          'lo-2': ['gone'],
          'lo-1': ['a2'],
          'lo-3': ['c1'],
        },
      );
      expect(
        {for (final m in copy.missions) m.loId: m.activityIds},
        {
          'lo-2': ['b2', 'b1'],
          'lo-1': ['a2'],
          'lo-3': ['c1'],
        },
      );
    });
  });

  /// "Add course plan" on an existing space saves the course's own copy when
  /// the actor is a course admin: the new quest's list is read first, so a
  /// failed read changes nothing, then the plan is written, then the copy.
  group('addCourseToSpace saves the copy (attach to an existing space)', () {
    const self = '@test:fakeServer.notExisting';
    // The one room id the fake homeserver accepts state writes for.
    const spaceId = '!1234:fakeServer.notExisting';
    late _CourseServer server;
    late Client client;

    /// The course rooms each outline read was scoped to (null = unscoped).
    late List<String?> outlineReads;

    /// What the outline read answers; null = a failed read.
    QuestOutline? Function(String? courseRoomId)? answer;

    setUp(() async {
      server = _CourseServer();
      client = await getTestClient(httpClient: server);
      FakeMatrixApi.calledEndpoints.clear();
      server.log.clear();
      QuestRepo.resetOutlineCacheForTest();
      resetCanDoListSavesForTest();
      QuestRepo.debugDisplayL1 = 'en';
      outlineReads = [];
      answer = null;
      QuestRepo.debugBuildOutline = (id, {courseRoomId}) async {
        outlineReads.add(courseRoomId);
        server.log.add('read');
        final outline = answer?.call(courseRoomId);
        return outline == null
            ? Result<QuestOutline>.error('boom')
            : Result.value(outline);
      };
    });
    tearDown(() {
      QuestRepo.debugBuildOutline = null;
      QuestRepo.debugDisplayL1 = null;
      QuestRepo.resetOutlineCacheForTest();
      resetCanDoListSavesForTest();
      client.dispose();
    });

    Room space({required int ownLevel, String? planId = 'q1'}) {
      final room = Room(
        id: spaceId,
        client: client,
        membership: Membership.join,
      );
      putState(room, EventTypes.RoomPowerLevels, {
        'users': {self: ownLevel},
        'events': {'m.space.child': 0},
      }, sender: self);
      // Already on this plan, so only the copy is left to write. Null: a space
      // that is not a course yet.
      if (planId != null) {
        putState(
          room,
          PangeaEventTypes.coursePlan,
          CoursePlanEvent(uuid: planId, l2: 'es').toJson(),
          sender: self,
        );
      }
      putState(room, PangeaEventTypes.teacherMode, {
        'enabled': false,
        'pinned_activities_by_objective': {
          'lo-1': ['a1'],
        },
      }, sender: self);
      client.rooms.add(room);
      return room;
    }

    /// A copy of the old quest's Can-Dos, at revision 3.
    void putOldCopy(Room room) => putState(
      room,
      PangeaEventTypes.courseMissions,
      copyContent({
        'old-lo': ['old-a'],
      }, revision: 3),
      sender: self,
    );

    QuestOutline shown() => QuestOutline(
      quest: const QuestPlan(
        id: 'q1',
        name: '',
        description: '',
        targetLanguage: 'es',
        sequence: [],
      ),
      groups: [
        QuestObjectiveGroup(
          objective: const LearningObjective(id: 'lo-1', objective: ''),
          activities: [
            QuestActivity(activityId: 'a1', plan: _plan('a1')),
            QuestActivity(activityId: 'a2', plan: _plan('a2')),
          ],
        ),
        QuestObjectiveGroup(
          objective: const LearningObjective(id: 'lo-2', objective: ''),
          activities: [QuestActivity(activityId: 'b1', plan: _plan('b1'))],
        ),
      ],
    );

    List<dynamic> copyWrites() => [
      for (final e in FakeMatrixApi.calledEndpoints.entries)
        if (e.key.contains('/state/${PangeaEventTypes.courseMissions}'))
          ...e.value,
    ];

    List<String> planWrites() => [
      for (final k in FakeMatrixApi.calledEndpoints.keys)
        if (k.contains('/state/${PangeaEventTypes.coursePlan}')) k,
    ];

    TypeMatcher<CanDoListNotSavedException> notSaved(
      CanDoListNotSavedReason reason,
    ) => isA<CanDoListNotSavedException>()
        .having((e) => e.save, 'save', CanDoListSave.newPlan)
        .having((e) => e.reason, 'reason', reason)
        .having((e) => e.roomId, 'roomId', spaceId)
        .having((e) => e.questId, 'questId', 'q1');

    test('an admin writes the snapshot, pins applied and a Can-Do with '
        'nothing chosen left empty, revision 1', () async {
      answer = (_) => shown();
      await space(ownLevel: 100).addCourseToSpace('q1', targetLanguage: 'es');
      final writes = copyWrites();
      expect(writes, hasLength(1));
      // Version 1: the homeserver slices it into cities as it lands.
      expect(jsonDecode(writes.single as String), {
        'version': 1,
        'revision': 1,
        'missions': [
          {
            'lo_id': 'lo-1',
            'activity_ids': ['a1'],
          },
          {'lo_id': 'lo-2', 'activity_ids': <String>[]},
        ],
      });
    });

    test('the read asks for what the pins name, so a pinned activity the '
        'listing would leave out is still listed', () async {
      answer = (_) => shown();
      await space(ownLevel: 100).addCourseToSpace('q1', targetLanguage: 'es');
      expect(
        QuestRepo.cachedOutline(
          'q1',
          courseRoomId: spaceId,
          activityIds: {'a1'},
        ),
        isNotNull,
      );
      expect(QuestRepo.cachedOutline('q1', courseRoomId: spaceId), isNull);
    });

    test('a non-admin reads and writes nothing', () async {
      answer = (_) => shown();
      await space(ownLevel: 50).addCourseToSpace('q1', targetLanguage: 'es');
      expect(outlineReads, isEmpty);
      expect(copyWrites(), isEmpty);
    });

    test('the snapshot is the list this course shows its members: read '
        'through the course-scoped listing, so the quest owner\'s private '
        'activities stay in the copy', () async {
      // The plan selects 'p1', a private activity of the quest owner, which
      // the course-scoped read also returns; an unscoped read (a preview)
      // would not.
      const quest = QuestPlan(
        id: 'q1',
        name: '',
        description: '',
        targetLanguage: 'es',
        sequence: [
          QuestObjectiveStep(
            objective: LearningObjective(id: 'lo-2', objective: ''),
            wasMinted: false,
            activityIds: ['b1', 'p1'],
          ),
        ],
      );
      answer = (courseRoomId) {
        final base = shown();
        if (courseRoomId != spaceId) return base;
        return QuestOutline(
          quest: quest,
          groups: [
            base.groups[0],
            QuestObjectiveGroup(
              objective: base.groups[1].objective,
              activities: [
                ...base.groups[1].activities,
                QuestActivity(activityId: 'p1', plan: _plan('p1')),
              ],
            ),
          ],
        );
      };
      await space(ownLevel: 100).addCourseToSpace('q1', targetLanguage: 'es');
      expect(outlineReads, [spaceId]);
      final written = jsonDecode(copyWrites().single as String) as Map;
      expect((written['missions'] as List)[1], {
        'lo_id': 'lo-2',
        'activity_ids': ['b1', 'p1'],
      });
    });

    /// Replaces the plan on [room], answering the plan write's wait-for-sync
    /// the way the server would. Completes as the replace does, error and all.
    Future<void> replacePlan(Room room, {bool withOutline = true}) async {
      answer = withOutline ? (_) => shown() : null;
      final attach = room.addCourseToSpace('q1', targetLanguage: 'es');
      var done = false;
      unawaited(
        attach
            .then<void>((_) {}, onError: (Object _) {})
            .whenComplete(() => done = true),
      );
      for (var i = 0; i < 100 && !done; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
        client.onSync.add(
          SyncUpdate(
            nextBatch: 'plan-$i',
            rooms: RoomsUpdate(join: {spaceId: JoinedRoomUpdate()}),
          ),
        );
        client.onSyncStatus.add(SyncStatusUpdate(SyncStatus.finished));
      }
      await attach;
    }

    test('replacing the plan reads the new quest\'s list first, then writes '
        'the plan, then a fresh copy at the old revision + 1 — never the old '
        'quest\'s copy', () async {
      final room = space(ownLevel: 100, planId: 'q0');
      putOldCopy(room);
      await replacePlan(room);
      expect(server.log, [
        'read',
        'put ${PangeaEventTypes.coursePlan}',
        'put ${PangeaEventTypes.courseMissions}',
      ]);
      final written = jsonDecode(copyWrites().single as String) as Map;
      expect(written['revision'], 4);
      expect(
        [for (final m in written['missions'] as List) (m as Map)['lo_id']],
        ['lo-1', 'lo-2'],
      );
    });

    test('a space\'s first plan makes it a new course: it asks for 2,000 XP on '
        'each Can-Do and keeps its other settings', () async {
      await replacePlan(space(ownLevel: 100, planId: null));
      expect(server.log, [
        'read',
        'put ${PangeaEventTypes.teacherMode}',
        'put ${PangeaEventTypes.coursePlan}',
        'put ${PangeaEventTypes.courseMissions}',
      ]);
      final write = FakeMatrixApi.calledEndpoints.entries
          .singleWhere(
            (e) => e.key.contains('/state/${PangeaEventTypes.teacherMode}'),
          )
          .value
          .single;
      final saved = TeacherModeModel.fromJson(jsonDecode(write as String));
      expect(saved.xpToCompleteObjective, 2000);
      expect(saved.pinnedActivitiesByObjective, {
        'lo-1': ['a1'],
      });
    });

    test('a first plan keeps a number the space already has', () async {
      final room = space(ownLevel: 100, planId: null);
      putState(room, PangeaEventTypes.teacherMode, {
        'enabled': false,
        'xp_to_complete_objective': 5000,
      }, sender: self);
      await replacePlan(room);
      expect(
        server.log,
        isNot(contains('put ${PangeaEventTypes.teacherMode}')),
      );
      expect(planWrites(), isNotEmpty);
    });

    for (final hasOldCopy in [true, false]) {
      test('replacing the plan when the new quest\'s list cannot be read '
          'writes nothing, so the course keeps its quest'
          '${hasOldCopy ? ' and its copy' : ''}, and says so', () async {
        final room = space(ownLevel: 100, planId: 'q0');
        if (hasOldCopy) putOldCopy(room);
        await expectLater(
          replacePlan(room, withOutline: false),
          throwsA(notSaved(CanDoListNotSavedReason.readFailed)),
        );
        expect(server.log, ['read']);
        expect(room.coursePlan?.uuid, 'q0');
        expect(room.courseMissions?.revision, hasOldCopy ? 3 : isNull);
      });
    }

    test('a read that throws is a failed read: nothing is written', () async {
      QuestRepo.debugBuildOutline = (id, {courseRoomId}) async =>
          throw StateError('boom');
      final room = space(ownLevel: 100, planId: 'q0');
      putOldCopy(room);
      await expectLater(
        replacePlan(room),
        throwsA(
          notSaved(
            CanDoListNotSavedReason.readFailed,
          ).having((e) => e.cause, 'cause', isA<StateError>()),
        ),
      );
      expect(planWrites(), isEmpty);
      expect(copyWrites(), isEmpty);
    });

    test('a new quest the CMS says is gone writes nothing and says so, '
        'without trying again', () async {
      QuestRepo.debugBuildOutline = (id, {courseRoomId}) async {
        outlineReads.add(courseRoomId);
        return Result<QuestOutline>.error(MissingQuestException());
      };
      final room = space(ownLevel: 100, planId: 'q0');
      await expectLater(
        replacePlan(room),
        throwsA(notSaved(CanDoListNotSavedReason.questGone)),
      );
      expect(outlineReads, hasLength(1));
      expect(planWrites(), isEmpty);
    });

    test('a copy that fails to save after the plan changed is owed: the next '
        'call saves it, though the plan now matches', () async {
      final room = space(ownLevel: 100, planId: 'q0');
      putOldCopy(room);
      server.refusedStateWrites.add(PangeaEventTypes.courseMissions);
      await expectLater(
        replacePlan(room),
        throwsA(notSaved(CanDoListNotSavedReason.writeFailed)),
      );
      expect(planWrites(), hasLength(1));
      expect(copyWrites(), isEmpty);

      // The new plan arrives by sync; the copy is still the old quest's.
      putState(
        room,
        PangeaEventTypes.coursePlan,
        CoursePlanEvent(uuid: 'q1', l2: 'es').toJson(),
        sender: self,
      );
      server.refusedStateWrites.clear();
      FakeMatrixApi.calledEndpoints.clear();
      await room.addCourseToSpace('q1', targetLanguage: 'es');
      expect(planWrites(), isEmpty);
      final written = jsonDecode(copyWrites().single as String) as Map;
      expect(written['revision'], 4);
      expect(
        [for (final m in written['missions'] as List) (m as Map)['lo_id']],
        ['lo-1', 'lo-2'],
      );

      // Saved, and back from sync: nothing is owed any more.
      putState(
        room,
        PangeaEventTypes.courseMissions,
        Map<String, dynamic>.from(written),
        sender: self,
      );
      outlineReads.clear();
      FakeMatrixApi.calledEndpoints.clear();
      await room.addCourseToSpace('q1', targetLanguage: 'es');
      expect(outlineReads, isEmpty);
      expect(copyWrites(), isEmpty);
    });

    test('a plan write that reached the server but failed on the way back '
        'still owes the copy: the next call saves it', () async {
      final room = space(ownLevel: 100, planId: 'q0');
      putOldCopy(room);
      server.lostAnswerStateWrites.add(PangeaEventTypes.coursePlan);
      await expectLater(replacePlan(room), throwsA(anything));
      expect(planWrites(), hasLength(1));
      expect(copyWrites(), isEmpty);

      // The plan arrives by sync after all.
      putState(
        room,
        PangeaEventTypes.coursePlan,
        CoursePlanEvent(uuid: 'q1', l2: 'es').toJson(),
        sender: self,
      );
      server.lostAnswerStateWrites.clear();
      FakeMatrixApi.calledEndpoints.clear();
      await room.addCourseToSpace('q1', targetLanguage: 'es');
      expect(planWrites(), isEmpty);
      final written = jsonDecode(copyWrites().single as String) as Map;
      expect(written['revision'], 4);
    });

    test('a plan write that never landed owes nothing to the quest the course '
        'is still on', () async {
      final room = space(ownLevel: 100, planId: 'q0');
      putOldCopy(room);
      server.refusedStateWrites.add(PangeaEventTypes.coursePlan);
      await expectLater(replacePlan(room), throwsA(anything));
      server.refusedStateWrites.clear();
      FakeMatrixApi.calledEndpoints.clear();
      outlineReads.clear();
      await room.addCourseToSpace('q0', targetLanguage: 'es');
      expect(outlineReads, isEmpty);
      expect(copyWrites(), isEmpty);
      expect(room.courseMissions?.revision, 3);
    });

    test('an owed copy is not saved over a newer one, such as a Content '
        'Studio publish since the failed save', () async {
      final room = space(ownLevel: 100, planId: 'q0');
      putOldCopy(room);
      server.refusedStateWrites.add(PangeaEventTypes.courseMissions);
      await expectLater(
        replacePlan(room),
        throwsA(notSaved(CanDoListNotSavedReason.writeFailed)),
      );

      putState(
        room,
        PangeaEventTypes.coursePlan,
        CoursePlanEvent(uuid: 'q1', l2: 'es').toJson(),
        sender: self,
      );
      putState(
        room,
        PangeaEventTypes.courseMissions,
        copyContent({
          'lo-2': ['b1'],
        }, revision: 7),
        sender: self,
      );
      server.refusedStateWrites.clear();
      outlineReads.clear();
      FakeMatrixApi.calledEndpoints.clear();
      await room.addCourseToSpace('q1', targetLanguage: 'es');
      expect(outlineReads, isEmpty);
      expect(copyWrites(), isEmpty);
      expect(room.courseMissions?.revision, 7);
    });

    test(
      're-attaching the same plan keeps the copy and reads nothing',
      () async {
        final room = space(ownLevel: 100);
        putState(
          room,
          PangeaEventTypes.courseMissions,
          copyContent({
            'lo-2': ['b1'],
          }),
          sender: self,
        );
        answer = (_) => shown();
        await room.addCourseToSpace('q1', targetLanguage: 'es');
        expect(outlineReads, isEmpty);
        expect(copyWrites(), isEmpty);
      },
    );

    // A course kept on its quest gets a list only in place of none, and the
    // server says whether there is none (client#10346).
    group('on its own quest', () {
      test('a list the server has, which the sync missed, is kept: nothing '
          'is written, and the caller is told', () async {
        answer = (_) => shown();
        server.courseListOnServer = copyContent({
          'lo-1': ['a1'],
        }, revision: 4);
        final room = space(ownLevel: 100);
        expect(await room.addCourseToSpace('q1', targetLanguage: 'es'), isTrue);
        expect(server.courseListReads, 1);
        expect(copyWrites(), isEmpty);
      });

      test('a list emptied on the server is not written over, and the admin '
          'is told it cannot be read', () async {
        answer = (_) => shown();
        server.courseListOnServer = const {};
        final room = space(ownLevel: 100);
        await expectLater(
          room.addCourseToSpace('q1', targetLanguage: 'es'),
          throwsA(notSaved(CanDoListNotSavedReason.listUnreadable)),
        );
        expect(copyWrites(), isEmpty);
      });

      test('an admin by being the creator of a version 12 room, where '
          'creators are in no power-level list, counts as one', () async {
        answer = (_) => shown();
        server.ownLevelOnServer = 0;
        final room = space(ownLevel: 100);
        putState(room, EventTypes.RoomCreate, {
          'type': RoomCreationTypes.mSpace,
          'room_version': '12',
        }, sender: self);
        expect(
          await room.addCourseToSpace('q1', targetLanguage: 'es'),
          isFalse,
        );
        expect(copyWrites(), hasLength(1));
      });

      test('a plan this device has not synced is read from the server: the '
          "course's own quest is not a new one, so the server's list is "
          'kept', () async {
        answer = (_) => shown();
        server.coursePlanOnServer = CoursePlanEvent(
          uuid: 'q1',
          l2: 'es',
        ).toJson();
        server.courseListOnServer = copyContent({
          'lo-1': ['a1'],
        }, revision: 9);
        final room = space(ownLevel: 100, planId: null);
        expect(await room.addCourseToSpace('q1', targetLanguage: 'es'), isTrue);
        expect(copyWrites(), isEmpty);
        // Not a new course either: its settings are left as they are.
        expect(
          server.log,
          isNot(contains('put ${PangeaEventTypes.teacherMode}')),
        );
      });

      test(
        'a synced plan the course has since left is checked against the '
        "server's: the quest the course is now on is not a new one",
        () async {
          answer = (_) => shown();
          server.coursePlanOnServer = CoursePlanEvent(
            uuid: 'q1',
            l2: 'es',
          ).toJson();
          server.courseListOnServer = copyContent({
            'lo-1': ['a1'],
          }, revision: 9);
          final room = space(ownLevel: 100, planId: 'q0');
          expect(
            await room.addCourseToSpace('q1', targetLanguage: 'es'),
            isTrue,
          );
          expect(planWrites(), isEmpty);
          expect(copyWrites(), isEmpty);
        },
      );

      test('a plan the server cannot be asked for changes nothing', () async {
        answer = (_) => shown();
        server.coursePlanReadFails = true;
        final room = space(ownLevel: 100, planId: null);
        await expectLater(
          room.addCourseToSpace('q1', targetLanguage: 'es'),
          throwsA(notSaved(CanDoListNotSavedReason.listUnconfirmed)),
        );
        expect(outlineReads, isEmpty);
        expect(planWrites(), isEmpty);
        expect(copyWrites(), isEmpty);
      });

      // The plan changed and its list failed to save, with no list before:
      // the list is owed, and still only built in place of none.
      Future<Room> owedWithNoList() async {
        answer = (_) => shown();
        final room = space(ownLevel: 100, planId: 'q0');
        server.refusedStateWrites.add(PangeaEventTypes.courseMissions);
        await expectLater(
          room.addCourseToSpace('q1', targetLanguage: 'es'),
          throwsA(notSaved(CanDoListNotSavedReason.writeFailed)),
        );
        putState(
          room,
          PangeaEventTypes.coursePlan,
          CoursePlanEvent(uuid: 'q1', l2: 'es').toJson(),
          sender: self,
        );
        server.refusedStateWrites.clear();
        FakeMatrixApi.calledEndpoints.clear();
        return room;
      }

      test(
        'an owed list is saved once the server says there is none',
        () async {
          final room = await owedWithNoList();
          expect(
            await room.addCourseToSpace('q1', targetLanguage: 'es'),
            isFalse,
          );
          expect(server.courseListReads, 1);
          expect(copyWrites(), hasLength(1));
        },
      );

      test('an owed list is not saved over one the server has, which the '
          'sync missed', () async {
        final room = await owedWithNoList();
        server.courseListOnServer = copyContent({
          'lo-1': ['a1'],
        }, revision: 9);
        expect(await room.addCourseToSpace('q1', targetLanguage: 'es'), isTrue);
        expect(copyWrites(), isEmpty);
      });

      test('an owed list is not saved over a list in a newer format that '
          'arrived since', () async {
        final room = await owedWithNoList();
        putState(room, PangeaEventTypes.courseMissions, const {
          'version': 3,
          'revision': 7,
        }, sender: self);
        await expectLater(
          room.addCourseToSpace('q1', targetLanguage: 'es'),
          throwsA(notSaved(CanDoListNotSavedReason.listNewerFormat)),
        );
        expect(server.courseListReads, 0);
        expect(copyWrites(), isEmpty);
      });

      test('no list on the server, asked right before the write, is saved, '
          'and the caller has nothing to show', () async {
        answer = (_) => shown();
        final room = space(ownLevel: 100);
        expect(
          await room.addCourseToSpace('q1', targetLanguage: 'es'),
          isFalse,
        );
        expect(server.log, containsAllInOrder(['read', 'ask list']));
        expect(copyWrites(), hasLength(1));
      });

      for (final (name, arrange) in <(String, void Function())>[
        ('cannot be asked', () => server.courseListReadFails = true),
        (
          'no longer has this account joined',
          () {
            server.membershipOnServer = 'leave';
          },
        ),
        (
          'no longer has this account as an admin',
          () {
            server.ownLevelOnServer = 50;
          },
        ),
        (
          'cannot say who is an admin',
          () {
            server.memberReadFails = true;
          },
        ),
      ]) {
        test('a server that $name writes nothing and says so', () async {
          answer = (_) => shown();
          arrange();
          final room = space(ownLevel: 100);
          await expectLater(
            room.addCourseToSpace('q1', targetLanguage: 'es'),
            throwsA(notSaved(CanDoListNotSavedReason.listUnconfirmed)),
          );
          expect(copyWrites(), isEmpty);
        });
      }

      for (final (name, content, reason)
          in <(String, Map<String, Object?>, CanDoListNotSavedReason)>[
            (
              'a damaged list',
              const {'version': 1, 'revision': 0},
              CanDoListNotSavedReason.listUnreadable,
            ),
            (
              'a list in a newer format',
              const {'version': 3, 'revision': 7},
              CanDoListNotSavedReason.listNewerFormat,
            ),
          ]) {
        test('$name is not written over, nothing is asked or read, and the '
            'admin is told', () async {
          answer = (_) => shown();
          final room = space(ownLevel: 100);
          putState(
            room,
            PangeaEventTypes.courseMissions,
            content,
            sender: self,
          );
          await expectLater(
            room.addCourseToSpace('q1', targetLanguage: 'es'),
            throwsA(notSaved(reason)),
          );
          expect(outlineReads, isEmpty);
          expect(server.courseListReads, 0);
          expect(copyWrites(), isEmpty);
        });
      }
    });

    test('replacing the plan of a course whose list is in a newer format '
        'changes nothing and says to update', () async {
      answer = (_) => shown();
      final room = space(ownLevel: 100, planId: 'old-quest');
      putState(room, PangeaEventTypes.courseMissions, const {
        'version': 3,
        'revision': 7,
      }, sender: self);
      await expectLater(
        room.addCourseToSpace('q1', targetLanguage: 'es'),
        throwsA(notSaved(CanDoListNotSavedReason.listNewerFormat)),
      );
      expect(outlineReads, isEmpty);
      expect(planWrites(), isEmpty);
      expect(copyWrites(), isEmpty);
    });

    test('a non-admin replacing the plan writes no copy (today)', () async {
      final room = space(ownLevel: 50, planId: 'q0');
      await replacePlan(room);
      expect(outlineReads, isEmpty);
      expect(copyWrites(), isEmpty);
      expect(
        planWrites(),
        isNotEmpty,
        reason: 'the plan itself is still written, as today',
      );
    });
  });

  /// The read a course's own copy is saved from: the course-scoped listing,
  /// tried again when another try can succeed (client#10029).
  group('courseScopedOutline (the copy\'s source)', () {
    QuestOutline outlineFor(String id) => QuestOutline(
      quest: QuestPlan(
        id: id,
        name: '',
        description: '',
        targetLanguage: 'es',
        sequence: const [],
      ),
      groups: const [],
    );

    /// How many reads were sent.
    late int reads;

    /// Answers each read with the next of [answers]; the last one repeats.
    void answerInTurn(List<Result<QuestOutline>> answers) {
      QuestRepo.debugBuildOutline = (id, {courseRoomId}) async =>
          answers[min(reads++, answers.length - 1)];
    }

    PangeaHttpException status(int code) =>
        PangeaHttpException(statusCode: code, method: 'GET', path: '/x');

    setUp(() {
      QuestRepo.resetOutlineCacheForTest();
      QuestRepo.debugDisplayL1 = 'en';
      reads = 0;
    });
    tearDown(() {
      QuestRepo.debugBuildOutline = null;
      QuestRepo.debugDisplayL1 = null;
      QuestRepo.resetOutlineCacheForTest();
    });

    test(
      'reads for the course and joins that course\'s read in flight',
      () async {
        final pending = Completer<Result<QuestOutline>>();
        final scopes = <String?>[];
        QuestRepo.debugBuildOutline = (id, {courseRoomId}) {
          scopes.add(courseRoomId);
          return pending.future;
        };
        final pageLoad = QuestRepo.outline('q1', courseRoomId: '!c:x');
        final snapshot = courseScopedOutline('q1', '!c:x');
        await Future<void>.delayed(const Duration(milliseconds: 20));
        pending.complete(Result.value(outlineFor('q1')));
        expect((await snapshot).asValue?.value.quest.id, 'q1');
        await pageLoad;
        expect(scopes, ['!c:x']);
      },
    );

    test('a slow read is waited on, never sent twice', () {
      fakeAsync((async) {
        final pending = Completer<Result<QuestOutline>>();
        QuestRepo.debugBuildOutline = (id, {courseRoomId}) {
          reads++;
          return pending.future;
        };
        Result<QuestOutline>? result;
        courseScopedOutline('q1', '!c:x').then((r) => result = r);
        async.elapse(courseScopedOutlineWait - const Duration(seconds: 1));
        expect(result, isNull);
        pending.complete(Result.value(outlineFor('q1')));
        async.flushMicrotasks();
        expect(result?.asValue?.value.quest.id, 'q1');
        expect(reads, 1);
      });
    });

    test('a read that never answers fails once its time is up, before a wait '
        'must offer a way to leave', () {
      expect(courseScopedOutlineWait, lessThan(const Duration(seconds: 10)));
      fakeAsync((async) {
        QuestRepo.debugBuildOutline = (id, {courseRoomId}) {
          reads++;
          return Completer<Result<QuestOutline>>().future;
        };
        Result<QuestOutline>? result;
        courseScopedOutline('q1', '!c:x').then((r) => result = r);
        async.elapse(courseScopedOutlineWait - const Duration(milliseconds: 1));
        expect(result, isNull);
        async.elapse(const Duration(milliseconds: 1));
        expect(result?.asError?.error, isA<TimeoutException>());
        expect(reads, 1);
      });
    });

    test('a read still running when time is up is picked up by the next call, '
        'not sent again', () {
      fakeAsync((async) {
        final pending = Completer<Result<QuestOutline>>();
        QuestRepo.debugBuildOutline = (id, {courseRoomId}) {
          reads++;
          return pending.future;
        };
        Result<QuestOutline>? first;
        courseScopedOutline('q1', '!c:x').then((r) => first = r);
        async.elapse(courseScopedOutlineWait);
        expect(first?.asError?.error, isA<TimeoutException>());
        Result<QuestOutline>? second;
        courseScopedOutline('q1', '!c:x').then((r) => second = r);
        async.elapse(const Duration(seconds: 1));
        pending.complete(Result.value(outlineFor('q1')));
        async.flushMicrotasks();
        expect(second?.asValue?.value.quest.id, 'q1');
        expect(reads, 1);
      });
    });

    test('a failure just before time is up is the answer, and no try starts '
        'after it', () {
      fakeAsync((async) {
        // Each read fails 3 s on. The second fails at 7 s, and time is up
        // during the 2 s pause after it, before a third would start at 9 s.
        QuestRepo.debugBuildOutline = (id, {courseRoomId}) async {
          reads++;
          await Future<void>.delayed(const Duration(seconds: 3));
          return Result.error(status(502));
        };
        Result<QuestOutline>? result;
        courseScopedOutline(
          'q1',
          '!c:x',
          wait: const Duration(seconds: 8),
          retryDelay: const Duration(seconds: 1),
        ).then((r) => result = r);
        async.elapse(const Duration(seconds: 8));
        expect(PangeaHttpException.statusCodeOf(result?.asError?.error), 502);
        async.elapse(const Duration(seconds: 10));
        expect(reads, 2);
      });
    });

    test('no connection, then a server error, are tried again after a pause '
        'that doubles each time', () {
      fakeAsync((async) {
        answerInTurn([
          Result.error(http.ClientException('offline')),
          Result.error(status(503)),
          Result.value(outlineFor('q1')),
        ]);
        Result<QuestOutline>? result;
        courseScopedOutline('q1', '!c:x').then((r) => result = r);
        async.elapse(const Duration(milliseconds: 999));
        expect(reads, 1);
        async.elapse(const Duration(milliseconds: 1));
        expect(reads, 2);
        async.elapse(const Duration(milliseconds: 1999));
        expect(reads, 2);
        async.elapse(const Duration(milliseconds: 1));
        expect(reads, 3);
        expect(result?.asValue?.value.quest.id, 'q1');
      });
    });

    test('gives up after the last try, with the last failure', () {
      fakeAsync((async) {
        answerInTurn([Result.error(status(502)), Result.error(status(503))]);
        Result<QuestOutline>? result;
        courseScopedOutline('q1', '!c:x').then((r) => result = r);
        async.elapse(const Duration(seconds: 10));
        expect(reads, 3);
        expect(PangeaHttpException.statusCodeOf(result?.asError?.error), 503);
      });
    });

    final notRetried = <String, Object>{
      'a quest the CMS says is gone': MissingQuestException(),
      'a throttle': status(429),
      'a suppressed read': RateLimitedException(),
      'a refusal': status(403),
      'a missing listing': status(404),
      'a failure with no status': 'boom',
    };
    for (final MapEntry(key: name, value: error) in notRetried.entries) {
      test('$name is returned at once: another try cannot fix it', () async {
        answerInTurn([Result.error(error)]);
        final result = await courseScopedOutline('q1', '!c:x');
        expect(result.asError?.error, same(error));
        expect(reads, 1);
      });
    }

    test(
      'a read that throws is a failed read, never an escaped error',
      () async {
        QuestRepo.debugBuildOutline = (id, {courseRoomId}) async {
          reads++;
          throw StateError('boom');
        };
        final result = await courseScopedOutline('q1', '!c:x');
        expect(result.asError?.error, isA<StateError>());
        expect(reads, 1);
      },
    );
  });

  /// The creator saves the new course's own copy once the space exists. Each
  /// step after creation can call the save again until it succeeds.
  group('writeNewCanDoList (creation)', () {
    const self = '@test:fakeServer.notExisting';
    const spaceId = '!1234:fakeServer.notExisting';
    late _CourseServer server;
    late Client client;
    late List<String?> scopes;

    /// The plan selects `a1` and the quest owner's private `p1`, which only a
    /// read scoped to the course returns.
    QuestOutline outline({bool withPrivate = false}) => QuestOutline(
      quest: const QuestPlan(
        id: 'q1',
        name: '',
        description: '',
        targetLanguage: 'es',
        sequence: [
          QuestObjectiveStep(
            objective: LearningObjective(id: 'lo-1', objective: ''),
            wasMinted: false,
            activityIds: ['a1', 'p1'],
          ),
        ],
      ),
      groups: [
        QuestObjectiveGroup(
          objective: const LearningObjective(id: 'lo-1', objective: ''),
          activities: [
            QuestActivity(activityId: 'a1', plan: _plan('a1')),
            if (withPrivate) QuestActivity(activityId: 'p1', plan: _plan('p1')),
          ],
        ),
      ],
    );

    void answerWithOutline() {
      QuestRepo.debugBuildOutline = (id, {courseRoomId}) async {
        scopes.add(courseRoomId);
        // Only a read scoped to the course carries the owner's private one.
        return Result.value(outline(withPrivate: courseRoomId == spaceId));
      };
    }

    setUp(() async {
      server = _CourseServer();
      client = await getTestClient(httpClient: server);
      FakeMatrixApi.calledEndpoints.clear();
      QuestRepo.resetOutlineCacheForTest();
      resetCanDoListSavesForTest();
      QuestRepo.debugDisplayL1 = 'en';
      scopes = [];
      answerWithOutline();
    });
    tearDown(() {
      QuestRepo.debugBuildOutline = null;
      QuestRepo.debugDisplayL1 = null;
      QuestRepo.resetOutlineCacheForTest();
      resetCanDoListSavesForTest();
      client.dispose();
    });

    Room newSpace({int ownLevel = 100}) {
      final room = Room(
        id: spaceId,
        client: client,
        membership: Membership.join,
      );
      putState(room, EventTypes.RoomPowerLevels, {
        'users': {self: ownLevel},
      }, sender: self);
      putState(
        room,
        PangeaEventTypes.coursePlan,
        CoursePlanEvent(uuid: 'q1', l2: 'es').toJson(),
        sender: self,
      );
      client.rooms.add(room);
      return room;
    }

    List<dynamic> copyWrites() => [
      for (final e in FakeMatrixApi.calledEndpoints.entries)
        if (e.key.contains('/state/${PangeaEventTypes.courseMissions}'))
          ...e.value,
    ];

    TypeMatcher<CanDoListNotSavedException> notSaved(
      CanDoListNotSavedReason reason,
    ) => isA<CanDoListNotSavedException>()
        .having((e) => e.save, 'save', CanDoListSave.newCourse)
        .having((e) => e.reason, 'reason', reason)
        .having((e) => e.roomId, 'roomId', spaceId)
        .having((e) => e.questId, 'questId', 'q1');

    test('writes revision 1 from the course-scoped list, the quest owner\'s '
        'private activity included', () async {
      await newSpace().writeNewCanDoList('q1');
      expect(scopes, [spaceId]);
      expect(jsonDecode(copyWrites().single as String), {
        'version': 1,
        'revision': 1,
        'missions': [
          {
            'lo_id': 'lo-1',
            'activity_ids': ['a1', 'p1'],
          },
        ],
      });
    });

    test('writes from the quest it was created with, before the space\'s '
        'plan event is readable (a just-created space may hold only its '
        'create event)', () async {
      final room = Room(
        id: spaceId,
        client: client,
        membership: Membership.join,
      );
      putState(room, EventTypes.RoomPowerLevels, {
        'users': {self: 100},
      }, sender: self);
      client.rooms.add(room);
      await room.writeNewCanDoList('q1');
      expect(scopes, [spaceId]);
      expect(copyWrites(), hasLength(1));
    });

    test('a failed read writes nothing and says so; the next call tries '
        'again', () async {
      QuestRepo.debugBuildOutline = (id, {courseRoomId}) async =>
          Result<QuestOutline>.error('boom');
      final room = newSpace();
      await expectLater(
        room.writeNewCanDoList('q1'),
        throwsA(notSaved(CanDoListNotSavedReason.readFailed)),
      );
      expect(copyWrites(), isEmpty);

      answerWithOutline();
      await room.writeNewCanDoList('q1');
      expect(copyWrites(), hasLength(1));
    });

    test('a failed write says so; the next call tries again', () async {
      server.refusedStateWrites.add(PangeaEventTypes.courseMissions);
      final room = newSpace();
      await expectLater(
        room.writeNewCanDoList('q1'),
        throwsA(
          notSaved(
            CanDoListNotSavedReason.writeFailed,
          ).having((e) => e.cause, 'cause', isA<MatrixException>()),
        ),
      );
      expect(copyWrites(), isEmpty);

      server.refusedStateWrites.clear();
      await room.writeNewCanDoList('q1');
      expect(copyWrites(), hasLength(1));
    });

    test('calls while a save runs share it, and a call after it succeeded, '
        'before the copy is back from sync, writes nothing more', () async {
      final pending = Completer<Result<QuestOutline>>();
      QuestRepo.debugBuildOutline = (id, {courseRoomId}) => pending.future;
      final room = newSpace();
      final first = room.writeNewCanDoList('q1');
      final second = room.writeNewCanDoList('q1');
      pending.complete(Result.value(outline()));
      await Future.wait([first, second]);
      expect(copyWrites(), hasLength(1));

      await room.writeNewCanDoList('q1');
      expect(copyWrites(), hasLength(1));
    });

    test('calls while a save runs hear the same failure, so its report is '
        'one event', () async {
      final pending = Completer<Result<QuestOutline>>();
      QuestRepo.debugBuildOutline = (id, {courseRoomId}) => pending.future;
      final room = newSpace();
      final failures = <Object>[];
      final first = room.writeNewCanDoList('q1').catchError(failures.add);
      final second = room.writeNewCanDoList('q1').catchError(failures.add);
      pending.complete(Result<QuestOutline>.error('boom'));
      await Future.wait([first, second]);
      expect(failures, hasLength(2));
      expect(failures.first, notSaved(CanDoListNotSavedReason.readFailed));
      expect(identical(failures.first, failures.last), isTrue);
    });

    test('a non-admin\'s call reads and writes nothing, and says so', () async {
      await expectLater(
        newSpace(ownLevel: 50).writeNewCanDoList('q1'),
        throwsA(notSaved(CanDoListNotSavedReason.notAdmin)),
      );
      expect(scopes, isEmpty);
      expect(copyWrites(), isEmpty);
    });

    test('a course that already has a copy reads and writes nothing', () async {
      final room = newSpace();
      putCopy(room, {
        'lo-1': ['a1'],
      }, sender: self);
      await room.writeNewCanDoList('q1');
      expect(scopes, isEmpty);
      expect(copyWrites(), isEmpty);
    });

    test(
      'a course with a list it cannot read reads and writes nothing',
      () async {
        final room = newSpace();
        putState(room, PangeaEventTypes.courseMissions, const {
          'version': 99,
        }, sender: self);
        await room.writeNewCanDoList('q1');
        expect(scopes, isEmpty);
        expect(copyWrites(), isEmpty);
      },
    );

    test('an emptied list is not none: nothing is saved over it, and the '
        'call says so', () async {
      server.courseListOnServer = const {};
      final room = newSpace();
      putState(room, PangeaEventTypes.courseMissions, const {}, sender: self);
      await expectLater(
        room.writeNewCanDoList('q1'),
        throwsA(notSaved(CanDoListNotSavedReason.listUnreadable)),
      );
      expect(copyWrites(), isEmpty);
    });

    test('the server is asked right before the write: a list it has, which '
        'the sync missed, is kept', () async {
      server.courseListOnServer = copyContent({
        'lo-1': ['a1'],
      }, revision: 9);
      await newSpace().writeNewCanDoList('q1');
      expect(server.courseListReads, 1);
      expect(copyWrites(), isEmpty);
    });

    test('a server that cannot be asked saves nothing and says so; the next '
        'call asks again', () async {
      server.courseListReadFails = true;
      final room = newSpace();
      await expectLater(
        room.writeNewCanDoList('q1'),
        throwsA(notSaved(CanDoListNotSavedReason.listUnconfirmed)),
      );
      expect(copyWrites(), isEmpty);

      server.courseListReadFails = false;
      await room.writeNewCanDoList('q1');
      expect(copyWrites(), hasLength(1));
    });

    test('a list that arrives during the read is not written over', () async {
      final pending = Completer<Result<QuestOutline>>();
      QuestRepo.debugBuildOutline = (id, {courseRoomId}) => pending.future;
      final room = newSpace();
      final save = room.writeNewCanDoList('q1');
      putCopy(room, {
        'lo-1': ['a1'],
      }, sender: self);
      pending.complete(Result.value(outline()));
      await save;
      expect(copyWrites(), isEmpty);
    });

    // A course page finds no list: it waits for one, then says the list is
    // not available. For its admin it asks the server directly, and only a
    // server that says there is none asks the admin to confirm the quest,
    // which saves the list; the app never saves it alone (client#9828,
    // pangeachat/.github#1130, client#10346). Real time, with a short wait:
    // the client's requests do not run inside fakeAsync.
    group('course page with no list', () {
      const wait = Duration(milliseconds: 20);
      const quest = QuestPlan(
        id: 'q1',
        name: 'Cafe Spanish',
        description: '',
        targetLanguage: 'es',
        sequence: [],
      );
      setUp(() {
        QuestObjectivesLoader.courseListArrivalWait = wait;
        QuestObjectivesLoader.courseListServerReadWait = wait;
        QuestRepo.debugQuest = (id) async => Result.value(quest);
      });
      tearDown(() {
        QuestObjectivesLoader.courseListArrivalWait =
            QuestObjectivesLoader.planArrivalWait;
        QuestObjectivesLoader.courseListServerReadWait =
            QuestObjectivesLoader.serverReadWait;
        QuestRepo.debugQuest = null;
      });

      /// The loader's state once [loader] leaves loading, or still loading
      /// after a second.
      Future<AsyncState<QuestOutline>> settled(
        QuestObjectivesLoader loader,
      ) async {
        for (var i = 0; i < 50; i++) {
          await Future<void>.delayed(wait);
          if (loader.questLoader.value is! AsyncLoading) break;
        }
        return loader.questLoader.value;
      }

      TypeMatcher<AsyncError> unreadable(
        CourseListProblem problem, {
        bool confirm = false,
      }) => isA<AsyncError>().having(
        (e) => e.error,
        'error',
        isA<CourseListUnreadableException>()
            .having((e) => e.problem, 'problem', problem)
            .having(
              (e) => e.questToConfirm?.id,
              'quest to confirm',
              confirm ? 'q1' : isNull,
            ),
      );

      test("its admin's page waits for the list, asks the server, then asks "
          'the admin to confirm the quest and writes nothing; the confirmed '
          "list shows once it arrives, never the quest's", () async {
        final room = newSpace();
        final loader = QuestObjectivesLoader(client: client);
        addTearDown(loader.dispose);
        unawaited(loader.loadOutline('q1', courseRoomId: spaceId));
        await Future<void>.delayed(Duration.zero);
        expect(server.courseListReads, 0, reason: 'it may still be on its way');

        expect(
          await settled(loader),
          unreadable(CourseListProblem.missing, confirm: true),
        );
        expect(server.courseListReads, 1);
        expect(copyWrites(), isEmpty);

        // The admin confirms: the page's button saves it as "Add a course
        // plan" does. This fake server never sends it back in sync.
        await room.addCourseToSpace('q1', targetLanguage: 'es');
        expect(copyWrites(), hasLength(1));

        putCopy(room, {
          'lo-1': ['a1'],
        }, sender: self);
        final shown = await settled(loader);
        expect(shown, isA<AsyncLoaded<QuestOutline>>());
        expect(
          (shown as AsyncLoaded<QuestOutline>).value.groups.single.activities
              .map((a) => a.activityId),
          ['a1'],
        );
      });

      test('a list emptied on the server is not "no list": the page says it '
          'cannot be read, and offers no rebuild', () async {
        var questReads = 0;
        QuestRepo.debugQuest = (id) async {
          questReads++;
          return Result.value(quest);
        };
        server.courseListOnServer = const {};
        final room = newSpace();
        final loader = QuestObjectivesLoader(client: client);
        addTearDown(loader.dispose);
        unawaited(loader.loadOutline('q1', courseRoomId: spaceId));

        expect(await settled(loader), unreadable(CourseListProblem.damaged));
        expect(questReads, 0);
        await expectLater(
          room.addCourseToSpace('q1', targetLanguage: 'es'),
          throwsA(isA<CanDoListNotSavedException>()),
        );
        expect(copyWrites(), isEmpty);
      });

      for (final (name, arrange) in <(String, void Function())>[
        (
          'does not have this account joined',
          () {
            server.membershipOnServer = 'leave';
          },
        ),
        (
          'does not have this account as an admin',
          () {
            server.ownLevelOnServer = 50;
          },
        ),
        (
          'cannot say who is an admin',
          () {
            server.powerLevelsReadFails = true;
          },
        ),
      ]) {
        test('a server with no list that $name keeps the retry', () async {
          arrange();
          newSpace();
          final loader = QuestObjectivesLoader(client: client);
          addTearDown(loader.dispose);
          unawaited(loader.loadOutline('q1', courseRoomId: spaceId));

          expect(await settled(loader), unreadable(CourseListProblem.missing));
          expect(copyWrites(), isEmpty);
        });
      }

      test('a list saved between the check and the press is kept: the press '
          'asks again and writes nothing', () async {
        final room = newSpace();
        final loader = QuestObjectivesLoader(client: client);
        addTearDown(loader.dispose);
        unawaited(loader.loadOutline('q1', courseRoomId: spaceId));
        expect(
          await settled(loader),
          unreadable(CourseListProblem.missing, confirm: true),
        );

        // A co-admin saves a list this device has not synced.
        server.courseListOnServer = copyContent({
          'lo-1': ['a1'],
        }, revision: 2);
        expect(await room.addCourseToSpace('q1', targetLanguage: 'es'), isTrue);
        expect(server.courseListReads, 2);
        expect(copyWrites(), isEmpty);

        // The page loads again, as the button does: the list is on its way.
        loader.retryLoad();
        expect(await settled(loader), unreadable(CourseListProblem.missing));
      });

      test('a list on the server that the sync missed keeps the retry, asks '
          'nothing and writes nothing', () async {
        server.courseListOnServer = copyContent({
          'lo-1': ['a1'],
        });
        newSpace();
        final loader = QuestObjectivesLoader(client: client);
        addTearDown(loader.dispose);
        unawaited(loader.loadOutline('q1', courseRoomId: spaceId));

        expect(await settled(loader), unreadable(CourseListProblem.missing));
        expect(copyWrites(), isEmpty);
      });

      test('a server that cannot be asked keeps the retry; the retry asks '
          'again at once', () async {
        server.courseListReadFails = true;
        newSpace();
        final loader = QuestObjectivesLoader(client: client);
        addTearDown(loader.dispose);
        unawaited(loader.loadOutline('q1', courseRoomId: spaceId));

        expect(await settled(loader), unreadable(CourseListProblem.missing));
        expect(server.courseListReads, 1);

        server.courseListReadFails = false;
        loader.retryLoad();
        expect(
          await settled(loader),
          unreadable(CourseListProblem.missing, confirm: true),
        );
        expect(server.courseListReads, 2);
        expect(copyWrites(), isEmpty);
      });

      test('a server that never answers ends the wait with the retry, and '
          'writes nothing', () async {
        server.courseListReadHangs = true;
        newSpace();
        final loader = QuestObjectivesLoader(client: client);
        addTearDown(loader.dispose);
        unawaited(loader.loadOutline('q1', courseRoomId: spaceId));

        expect(await settled(loader), unreadable(CourseListProblem.missing));
        expect(server.courseListReads, 1);
        expect(copyWrites(), isEmpty);
      });

      test('a quest that is gone asks its admin to choose another', () async {
        QuestRepo.debugQuest = (id) async =>
            Result<QuestPlan>.error(MissingQuestException());
        newSpace();
        final loader = QuestObjectivesLoader(client: client);
        addTearDown(loader.dispose);
        unawaited(loader.loadOutline('q1', courseRoomId: spaceId));

        expect(
          await settled(loader),
          isA<AsyncError>().having(
            (e) => e.error,
            'error',
            isA<MissingQuestException>(),
          ),
        );
        expect(copyWrites(), isEmpty);
      });

      test('a quest that cannot be read keeps the retry', () async {
        QuestRepo.debugQuest = (id) async => Result<QuestPlan>.error('boom');
        newSpace();
        final loader = QuestObjectivesLoader(client: client);
        addTearDown(loader.dispose);
        unawaited(loader.loadOutline('q1', courseRoomId: spaceId));

        expect(await settled(loader), unreadable(CourseListProblem.missing));
        expect(copyWrites(), isEmpty);
      });

      for (final (problem, content)
          in <(CourseListProblem, Map<String, Object?>)>[
            (CourseListProblem.damaged, const {'version': 1, 'revision': 0}),
            (
              CourseListProblem.newerFormat,
              const {'version': 3, 'revision': 7},
            ),
          ]) {
        test('a ${problem.name} list that arrives during the wait is shown '
            'as that to its admin: the server and the quest are not asked, '
            'and confirming the quest writes nothing over it', () async {
          var questReads = 0;
          QuestRepo.debugQuest = (id) async {
            questReads++;
            return Result.value(quest);
          };
          final room = newSpace();
          final loader = QuestObjectivesLoader(client: client);
          addTearDown(loader.dispose);
          unawaited(loader.loadOutline('q1', courseRoomId: spaceId));
          await Future<void>.delayed(Duration.zero);

          putState(
            room,
            PangeaEventTypes.courseMissions,
            content,
            sender: self,
          );
          expect(await settled(loader), unreadable(problem));
          loader.retryLoad();
          expect(await settled(loader), unreadable(problem));
          expect(server.courseListReads, 0);
          expect(questReads, 0);
          expect(scopes, isEmpty);

          await expectLater(
            room.addCourseToSpace('q1', targetLanguage: 'es'),
            throwsA(isA<CanDoListNotSavedException>()),
          );
          expect(copyWrites(), isEmpty);
        });
      }

      test("a member's page asks nothing and never reads the quest; its "
          'retry says so at once', () async {
        var questReads = 0;
        QuestRepo.debugQuest = (id) async {
          questReads++;
          return Result.value(quest);
        };
        newSpace(ownLevel: 0);
        final loader = QuestObjectivesLoader(client: client);
        addTearDown(loader.dispose);
        unawaited(loader.loadOutline('q1', courseRoomId: spaceId));

        expect(await settled(loader), unreadable(CourseListProblem.missing));
        loader.retryLoad();
        expect(loader.questLoader.value, unreadable(CourseListProblem.missing));
        await Future<void>.delayed(wait * 3);
        expect(server.log, isEmpty);
        expect(server.courseListReads, 0);
        expect(questReads, 0);
        expect(scopes, isEmpty);
      });
    });
  });

  group('restrictCardsForCourse (course-scoped map markers)', () {
    QuestActivityCard card(String id, List<String> los) =>
        QuestActivityCard.fromJson({
          'res': {
            'plan': {'activity_id': id},
          },
          'learningObjectiveRefs': los,
        });
    final cards = [
      card('a1', ['lo-a']),
      card('a2', ['lo-a']),
      card('b1', ['lo-b']),
      card('c1', ['lo-c']),
    ];
    List<String> ids(List<QuestActivityCard> cs) =>
        cs.map((c) => c.activityId).toList();

    test("a copy keeps only each listed Can-Do's activities", () {
      final copy = CourseMissionsEvent.tryParse(
        copyContent({
          'lo-b': ['b1'],
          'lo-a': ['a2'],
        }),
      );
      expect(
        ids(restrictCardsForCourse(cards, CourseListRules(missions: copy))),
        ['a2', 'b1'],
      );
    });

    test('an emptied Can-Do shows its quest entry\'s markers, as the course '
        'page does (#9988)', () {
      final copy = CourseMissionsEvent.tryParse(
        copyContent({
          'lo-a': [],
          'lo-b': ['gone'],
          'lo-c': ['c1'],
        }),
      );
      expect(
        ids(
          restrictCardsForCourse(
            cards,
            CourseListRules(missions: copy),
            selections: {
              'lo-a': ['a2'],
            },
          ),
        ),
        ['a2', 'b1', 'c1'],
      );
    });

    test('an emptied Can-Do\'s markers are cut to the same '
        '$questEntryFallbackLimit as the course page', () {
      final many = [
        for (var i = 1; i <= 8; i++) card('d$i', ['lo-d']),
      ];
      final copy = CourseMissionsEvent.tryParse(copyContent({'lo-d': []}));
      expect(
        ids(restrictCardsForCourse(many, CourseListRules(missions: copy))),
        ['d1', 'd2', 'd3', 'd4', 'd5'],
      );
    });

    test('an emptied Can-Do\'s markers leave out a course copy', () {
      QuestActivityCard familyCard(String id, List<String> family) =>
          QuestActivityCard.fromJson({
            'res': {
              'plan': {'activity_id': id},
            },
            'learningObjectiveRefs': ['lo-a'],
            'family_ids': family,
          });
      final copy = CourseMissionsEvent.tryParse(copyContent({'lo-a': []}));
      expect(
        ids(
          restrictCardsForCourse([
            familyCard('a1', ['a1', 'a1-copy']),
            familyCard('a1-copy', ['a1', 'a1-copy']),
            card('a2', ['lo-a']),
          ], CourseListRules(missions: copy)),
        ),
        ['a1', 'a2'],
      );
    });

    test('restricts over the whole listing, so a Can-Do whose selected '
        'activity is unplaced keeps it and shows no markers, as the course '
        'page shows it (#9988)', () {
      final unplaced = card('a-unplaced', ['lo-a']);
      final placed = QuestActivityCard.fromJson({
        'res': {
          'plan': {
            'activity_id': 'a-placed',
            'coordinates': [2.35, 48.85],
          },
        },
        'learningObjectiveRefs': ['lo-a'],
      });
      final copy = CourseMissionsEvent.tryParse(
        copyContent({
          'lo-a': ['a-unplaced'],
        }),
      );
      final kept = restrictCardsForCourse([
        unplaced,
        placed,
      ], CourseListRules(missions: copy));
      expect(ids(kept), ['a-unplaced']);
      // What the map then draws: the placed ones only, so none here.
      expect(kept.where((c) => c.point != null), isEmpty);
    });

    test('a course listing entry carries its family ids onto the card', () {
      final card = QuestActivityCard.fromJson(
        QuestRepo.cmsDocShapeFromEntry({
          'plan': {'activity_id': 'a1-copy'},
          'learning_objective_refs': ['lo-a'],
          'family_ids': ['a1', 'a1-copy'],
        }),
      );
      expect(card.familyIds, ['a1', 'a1-copy']);
    });

    test('a course with no list it can read shows no cards (#9828)', () {
      for (final problem in CourseListProblem.values) {
        expect(
          restrictCardsForCourse(cards, CourseListRules.unreadable(problem)),
          isEmpty,
          reason: '$problem',
        );
      }
    });

    test('no course: every card the plan does not narrow', () {
      expect(ids(restrictCardsForCourse(cards, CourseListRules.none)), [
        'a1',
        'a2',
        'b1',
        'c1',
      ]);
    });

    test('a discussion follows the same rules as any activity (#9647)', () {
      final discussion = QuestActivityCard.fromJson({
        'res': {
          'plan': {
            'activity_id': 'd1',
            'mode': 'Discussion',
            'roles': [
              {'id': 'row-1', 'role_id': 'participant'},
            ],
          },
        },
        'learningObjectiveRefs': ['lo-a'],
      });
      expect(discussion.activityMode, ActivityMode.discussion);
      final withDiscussion = [...cards, discussion];

      // A copy that doesn't list it (a teacher hid it) leaves it out...
      final hidden = CourseMissionsEvent.tryParse(
        copyContent({
          'lo-a': ['a1'],
        }),
      );
      expect(
        ids(
          restrictCardsForCourse(
            withDiscussion,
            CourseListRules(missions: hidden),
          ),
        ),
        ['a1'],
      );
      // ...one that lists it keeps it...
      final listed = CourseMissionsEvent.tryParse(
        copyContent({
          'lo-a': ['a1', 'd1'],
        }),
      );
      expect(
        ids(
          restrictCardsForCourse(
            withDiscussion,
            CourseListRules(missions: listed),
          ),
        ),
        ['a1', 'd1'],
      );
      // ...and with no copy and no pins every Mission's listing shows it.
      expect(
        ids(restrictCardsForCourse(withDiscussion, CourseListRules.none)),
        contains('d1'),
      );
    });

    test('a hidden discussion stays hidden on the course page (#9647)', () {
      final outline = QuestOutline(
        quest: const QuestPlan(
          id: 'q1',
          name: '',
          description: '',
          targetLanguage: 'es',
          sequence: [],
        ),
        groups: [
          QuestObjectiveGroup(
            objective: const LearningObjective(id: 'lo-a', objective: ''),
            activities: [
              QuestActivity(activityId: 'a1', plan: _plan('a1')),
              QuestActivity(
                activityId: 'd1',
                plan: discussionActivityPlan(activityId: 'd1'),
              ),
            ],
          ),
        ],
      );
      final hidden = CourseMissionsEvent.tryParse(
        copyContent({
          'lo-a': ['a1'],
        }),
      );
      expect(
        outline
            .forRules(CourseListRules(missions: hidden))
            .groups
            .single
            .activities
            .map((a) => a.activityId),
        ['a1'],
      );
    });
  });
}

ActivityPlanModel _plan(String id) => ActivityPlanModel(
  req: ActivityPlanRequest(
    topic: '',
    mode: '',
    objective: '',
    media: MediaEnum.nan,
    cefrLevel: LanguageLevelTypeEnum.a1,
    languageOfInstructions: 'en',
    targetLanguage: 'es',
    numberOfParticipants: 2,
  ),
  title: '',
  learningObjective: '',
  instructions: '',
  vocab: const [],
  activityId: id,
);

/// The fake homeserver, refusing state writes of [refusedStateWrites] the way
/// Synapse refuses one, and logging each state write in order.
class _CourseServer extends http.BaseClient {
  final http.Client _matrix = FakeMatrixApi();

  /// The state event types whose writes are refused.
  final Set<String> refusedStateWrites = {};

  /// The state event types whose writes reach the server but whose answer is
  /// lost: the client sees a failure.
  final Set<String> lostAnswerStateWrites = {};

  /// `put <type>` for each state write, in the order they were sent. Tests add
  /// their own entries (a read) to place the writes among them.
  final List<String> log = [];

  /// What a direct read of the course's Can-Do list answers: none (404) when
  /// null.
  Map<String, Object?>? courseListOnServer;

  /// A direct read of the course's Can-Do list fails (500).
  bool courseListReadFails = false;

  /// A direct read of the course's Can-Do list never answers.
  bool courseListReadHangs = false;

  /// How many times the course's Can-Do list was read directly.
  int courseListReads = 0;

  /// What a direct read of this account's membership of the course answers.
  String membershipOnServer = 'join';

  /// A direct read of this account's membership fails (500).
  bool memberReadFails = false;

  /// This account's power level in a direct read of the course's.
  int ownLevelOnServer = 100;

  /// A direct read of the course's power levels fails (500).
  bool powerLevelsReadFails = false;

  /// What a direct read of the course's plan answers: none (404) when null.
  Map<String, Object?>? coursePlanOnServer;

  /// A direct read of the course's plan fails (500).
  bool coursePlanReadFails = false;

  static const _self = '@test:fakeServer.notExisting';
  static final _down = {'errcode': 'M_UNKNOWN', 'error': 'down'};

  static http.StreamedResponse _json(Object body, int status) =>
      http.StreamedResponse(
        Stream.value(utf8.encode(jsonEncode(body))),
        status,
        headers: {'content-type': 'application/json'},
      );

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    final path = Uri.decodeComponent(request.url.path);
    final stateType = RegExp(r'/state/([^/]+)').firstMatch(path)?.group(1);
    if (request.method == 'GET' &&
        stateType == PangeaEventTypes.courseMissions) {
      courseListReads++;
      log.add('ask list');
      if (courseListReadHangs) return Completer<http.StreamedResponse>().future;
      if (courseListReadFails) return Future.value(_json(_down, 500));
      final list = courseListOnServer;
      return Future.value(
        list == null
            ? _json({'errcode': 'M_NOT_FOUND', 'error': 'none'}, 404)
            : _json(list, 200),
      );
    }
    if (request.method == 'GET' && stateType == PangeaEventTypes.coursePlan) {
      final plan = coursePlanOnServer;
      return Future.value(
        coursePlanReadFails
            ? _json(_down, 500)
            : plan == null
            ? _json({'errcode': 'M_NOT_FOUND', 'error': 'none'}, 404)
            : _json(plan, 200),
      );
    }
    if (request.method == 'GET' && stateType == EventTypes.RoomMember) {
      return Future.value(
        memberReadFails
            ? _json(_down, 500)
            : _json({'membership': membershipOnServer}, 200),
      );
    }
    if (request.method == 'GET' && stateType == EventTypes.RoomPowerLevels) {
      return Future.value(
        powerLevelsReadFails
            ? _json(_down, 500)
            : _json({
                'users': {_self: ownLevelOnServer},
              }, 200),
      );
    }
    if (request.method == 'PUT' && stateType != null) {
      log.add('put $stateType');
      if (refusedStateWrites.contains(stateType)) {
        return Future.value(
          http.StreamedResponse(
            Stream.value(
              utf8.encode(
                jsonEncode({'errcode': 'M_FORBIDDEN', 'error': 'refused'}),
              ),
            ),
            403,
            headers: {'content-type': 'application/json'},
          ),
        );
      }
    }
    if (request.method == 'PUT' &&
        stateType != null &&
        lostAnswerStateWrites.contains(stateType)) {
      return _matrix
          .send(request)
          .then((_) => throw http.ClientException('lost'));
    }
    return _matrix.send(request);
  }
}
