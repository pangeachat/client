import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/activity_sessions/activity_role_model.dart';
import 'package:fluffychat/features/activity_sessions/activity_roles_model.dart';
import 'package:fluffychat/features/analytics/xp_values.dart';
import 'package:fluffychat/features/languages/language_model.dart';
import 'package:fluffychat/features/quests/mission_xp_cache.dart';
import 'package:fluffychat/features/quests/quests_client_extension.dart';
import 'package:fluffychat/features/user/user_controller.dart';
import 'package:fluffychat/pangea/common/controllers/pangea_controller.dart';
import 'package:fluffychat/routes/chat/choreographer/activity_orchestrator/orchestrator_room_extension.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';
import 'package:fluffychat/widgets/matrix.dart';
import '../activity_session_fixtures.dart';
import '../get_test_client.dart';

/// client#9698: a session's XP counts toward its activity, and so its
/// Missions, as it is earned, saved or not; an activity is finished only once
/// a session of it is saved (quests.instructions.md, "What fills a Can-Do";
/// #9559).
void main() {
  late Client client;

  const savedRoomId = '!saved:fakeServer.notExisting';
  const sessionXp = 30;
  const awardedGoals = ['slug-1', 'slug-2'];

  setUpAll(() => MatrixState.pangeaController = _Controller());

  setUp(() async {
    client = await getTestClient();
  });

  tearDown(() async {
    MissionXpCache.instance.seed();
    await client.dispose();
  });

  /// The learner's seat: still running unless [saved].
  ActivityRoleModel seat({bool saved = false}) => ActivityRoleModel(
    id: 'r1',
    userId: testSessionUserId,
    role: 'Fan',
    finishedAt: saved ? DateTime.utc(2026, 12, 1) : null,
    archivedAt: saved ? DateTime.utc(2026, 12, 1) : null,
  );

  /// A session of the test activity with two of the learner's goals awarded,
  /// in which they earned [sessionXp].
  Room session({
    String roomId = testSessionRoomId,
    ActivityRoleModel? role,
    String targetLanguage = 'es',
    Map<String, Object?> saved = const {},
  }) {
    final room = activitySessionRoom(
      client,
      roomId: roomId,
      targetLanguage: targetLanguage,
      roles: {'r1': ?role},
      awarded: {'r1': awardedGoals},
      saved: saved,
    );
    client.rooms.add(room);
    return room;
  }

  void earnedIn(List<Room> rooms) => MissionXpCache.instance.seed(
    xpByRoom: {for (final room in rooms) room.id: sessionXp},
  );

  Map<String, int> activityXp() =>
      client.userXpByActivity(MissionXpCache.instance.creditedXpByRoom);

  const oneSessionXp = sessionXp + 2 * kGoalXp;

  test('a session still running counts its XP and goals', () {
    earnedIn([session(role: seat())]);
    expect(activityXp(), {testSessionActivityId: oneSessionXp});
    expect(
      client.cachedXpBreakdownByActivity[testSessionActivityId]?.total,
      oneSessionXp,
    );
  });

  test('a goal pays what its session saved, in every figure', () {
    final room = session(role: seat(), saved: {'goal_xp': 150});
    earnedIn([room]);
    expect(room.goalXpOf(testSessionUserId), 300);
    expect(
      client.sessionXp(room, MissionXpCache.instance.creditedXpByRoom),
      sessionXp + 300,
    );
    expect(activityXp(), {testSessionActivityId: sessionXp + 300});
  });

  // .github#1098: the burst on earning a goal shows what earning it paid.
  test('earning a goal adds only what its parts had not paid', () {
    final room = session(role: seat(), saved: {'goal_xp': 150});
    room.setState(
      activitySessionStateEvent(
        room,
        type: PangeaEventTypes.orchestratorAwardedGoals,
        content: {
          'awards': {
            'r1': ['slug-1'],
          },
          'progress': {
            'r1': {
              'slug-2': {'done': 40, 'total': 100, 'hint': ''},
            },
          },
        },
        originServerTs: DateTime.utc(2026, 12, 28, 15),
      ),
    );
    // Only goals not yet earned: an earned goal's progress has left.
    expect(room.ownGoalXpPaidInPart, {'g2': 60, 'g3': 0});
    expect(room.goalXpOnEarning(60), 90);
    expect(room.goalXpOnEarning(0), 150);
    expect(room.goalXpOnEarning(999), 0);
  });

  test('it finishes nothing until a session is saved', () {
    final running = session(role: seat());
    earnedIn([running]);
    expect(client.finishedActivityIds, isEmpty);

    final saved = session(roomId: savedRoomId, role: seat(saved: true));
    earnedIn([running, saved]);
    expect(client.finishedActivityIds, {testSessionActivityId});
    expect(activityXp(), {
      testSessionActivityId: 2 * oneSessionXp,
    }, reason: 'the running session counts beside the saved one');
  });

  test('saving a session leaves its XP as it was', () {
    final room = session(role: seat());
    earnedIn([room]);
    final whileRunning = activityXp();

    room.setState(
      activitySessionStateEvent(
        room,
        type: PangeaEventTypes.activityRole,
        content: ActivityRolesModel({'r1': seat(saved: true)}).toJson(),
      ),
    );

    expect(activityXp(), whileRunning);
    expect(client.finishedActivityIds, {testSessionActivityId});
  });

  test('leaving a session takes its XP off', () {
    final running = session(role: seat());
    final saved = session(roomId: savedRoomId, role: seat(saved: true));
    earnedIn([running, saved]);
    expect(activityXp(), {testSessionActivityId: 2 * oneSessionXp});

    // The SDK drops a room the learner left from the client's rooms.
    client.rooms.remove(running);
    expect(activityXp(), {
      testSessionActivityId: oneSessionXp,
    }, reason: 'only the session left comes off');
    expect(client.finishedActivityIds, {testSessionActivityId});
  });

  test('a session the learner holds no seat in counts nothing', () {
    earnedIn([session()]);
    expect(activityXp(), isEmpty);
    expect(client.countedSessionsByActivity, isEmpty);
  });

  test('a session still running in another language counts nothing', () {
    earnedIn([session(role: seat(), targetLanguage: 'fr')]);
    expect(activityXp(), isEmpty);
  });
}

class _Users implements UserController {
  @override
  LanguageModel? get userL2 =>
      LanguageModel(langCode: 'es', displayName: 'Spanish');

  @override
  final StreamController<LanguageUpdate> languageStream =
      StreamController<LanguageUpdate>.broadcast();

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _Controller implements PangeaController {
  @override
  final UserController userController = _Users();

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}
