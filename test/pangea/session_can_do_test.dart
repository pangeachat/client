import 'dart:convert';

import 'package:async/async.dart' show Result;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:matrix/matrix.dart' hide Result;

import 'package:fluffychat/features/activity_sessions/activity_room_extension.dart';
import 'package:fluffychat/features/quests/repo/quest_repo.dart';
import 'package:fluffychat/routes/chat/activity_sessions/launch_activity_session.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'activity_session_fixtures.dart';
import 'courses/course_missions_fixtures.dart';
import 'fake_pangea_controller.dart';
import 'launch_activity_session_harness.dart';
import 'quests/quest_outline_fixtures.dart';

/// The one Can-Do a session counts toward, saved when it starts (#10087): the
/// one it was opened from, else the first its course lists the activity under,
/// else the first the activity is tied to.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Client client;

  setUp(() async {
    client = await LaunchActivitySessionHarness.readyClient();
    MatrixState.pangeaController = FakePangeaController(accessToken: 'token');
    QuestRepo.resetOutlineCacheForTest();
  });

  tearDown(() async {
    QuestRepo.debugBuildOutline = null;
    await client.dispose();
  });

  /// A joined course on [twoCanDoOutline], where activity `both` is listed
  /// under `lo-1` and then `lo-2`.
  Room course({bool withList = true}) {
    final outline = twoCanDoOutline();
    final both = QuestActivity(
      activityId: 'both',
      plan: twoRoleActivityPlan(activityId: 'both'),
    );
    QuestRepo.debugBuildOutline = (_, {courseRoomId}) async => Result.value(
      QuestOutline(
        quest: outline.quest,
        groups: [
          for (final group in outline.groups)
            QuestObjectiveGroup(
              objective: group.objective,
              activities: [...group.activities, both],
            ),
        ],
      ),
    );
    final room = Room(
      id: '!course:fakeServer.notExisting',
      client: client,
      membership: Membership.join,
    );
    for (final (type, content) in [
      (EventTypes.RoomCreate, {'type': RoomCreationTypes.mSpace}),
      (PangeaEventTypes.coursePlan, {'uuid': 'quest-1'}),
    ]) {
      room.setState(
        activitySessionStateEvent(room, type: type, content: content),
      );
    }
    if (withList) {
      giveCourseItsList(room, {
        for (final group in outline.groups) group.objective.id: [],
      });
    }
    client.rooms.add(room);
    return room;
  }

  /// Starts [activityId] while its own Can-Dos read as [refs], null for a read
  /// that fails, and answers the plan reference the session was created with.
  Future<Map<String, dynamic>> planSent(
    String activityId, {
    Room? primarySpace,
    String? openedFromCanDoId,
    List<String>? refs,
  }) => http.runWithClient(
    () async {
      await client.launchActivitySession(
        twoRoleActivityPlan(activityId: activityId),
        null,
        primarySpace: primarySpace,
        openedFromCanDoId: openedFromCanDoId,
      );
      return LaunchActivitySessionHarness.initialState().singleWhere(
            (e) => e['type'] == PangeaEventTypes.activityPlan,
          )['content']
          as Map<String, dynamic>;
    },
    () => MockClient(
      (request) async => refs == null
          ? http.Response('{}', 500)
          : http.Response(jsonEncode({'learning_objective_refs': refs}), 200),
    ),
  );

  test('in a course: the Can-Do it was opened from, else the first the course '
      'lists it under', () async {
    final room = course();
    expect(
      (await planSent(
        'both',
        primarySpace: room,
        openedFromCanDoId: 'lo-2',
      ))['can_do_id'],
      'lo-2',
    );
    expect((await planSent('both', primarySpace: room))['can_do_id'], 'lo-1');
    // Opened from a Can-Do the activity is not tied to.
    expect(
      (await planSent(
        'b1',
        primarySpace: room,
        openedFromCanDoId: 'lo-1',
      ))['can_do_id'],
      'lo-2',
    );
  });

  test('in a course with no Can-Do list it can read, what it lists is '
      'unknown: the session starts and saves no Can-Do', () async {
    final sent = await planSent(
      'both',
      primarySpace: course(withList: false),
      refs: ['lo-2'],
    );
    expect(sent['activity_id'], 'both');
    expect(sent.containsKey('can_do_id'), isFalse);
  });

  test('outside a course: the first the activity is tied to', () async {
    final sent = await planSent('solo', refs: ['lo-9', 'lo-1']);
    expect(sent['can_do_id'], 'lo-9');
  });

  test('tied to none, the session says so', () async {
    final sent = await planSent('untied', refs: const []);
    expect(sent.containsKey('can_do_id'), isTrue);
    expect(sent['can_do_id'], isNull);
  });

  test('when that cannot be read, the session still starts and saves no '
      'Can-Do', () async {
    final sent = await planSent('unread');
    expect(sent['activity_id'], 'unread');
    expect(sent.containsKey('can_do_id'), isFalse);
  });

  test('a saved Can-Do reads back; anything unusable is an older session', () {
    for (final (saved, hasSaved, id) in [
      ({'can_do_id': 'lo-1'}, true, 'lo-1'),
      ({'can_do_id': null}, true, null),
      (<String, Object?>{}, false, null),
      ({'can_do_id': ''}, false, null),
      ({'can_do_id': 7}, false, null),
    ]) {
      final room = activitySessionRoom(client, saved: saved);
      expect(room.hasSavedCanDo, hasSaved, reason: '$saved');
      expect(room.savedCanDoId, id, reason: '$saved');
    }
  });
}
