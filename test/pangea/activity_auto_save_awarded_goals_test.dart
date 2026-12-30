import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_storage/get_storage.dart';
import 'package:matrix/matrix.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:fluffychat/features/activity_sessions/activity_auto_save_service.dart';
import 'package:fluffychat/features/activity_sessions/activity_role_model.dart';
import 'package:fluffychat/features/activity_sessions/activity_roles_model.dart';
import 'package:fluffychat/features/activity_sessions/activity_roles_room_extension.dart';
import 'package:fluffychat/features/analytics/goal_record.dart';
import 'package:fluffychat/features/analytics_data/analytics_data_service.dart';
import 'package:fluffychat/features/analytics_data/analytics_update_dispatcher.dart';
import 'package:fluffychat/features/analytics_data/analytics_update_service.dart';
import 'package:fluffychat/routes/chat/choreographer/activity_orchestrator/orchestrator_awarded_goals.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';
import 'activity_session_fixtures.dart';
import 'get_test_client.dart';

/// A call is scored after hang-up: the orchestrator's awarded goals land after
/// the seat is already archived, so the course progress written at archive
/// counted none of them. Run 37 (friend call): progress written with 0 goals,
/// awards 31 s later, nothing rewritten until the app reopened.
class _FakeUpdateService implements AnalyticsUpdateService {
  int progressChecks = 0;

  /// The goal records each call was given.
  final List<List<GoalRecord>> goalRecords = [];

  /// What [addGoalRecords] answers: whether the records are now held.
  bool holds = true;

  /// When set, a write waits for it, as a slow one would.
  Completer<void>? writing;

  @override
  Future<bool> addGoalRecords(List<GoalRecord> records, String language) async {
    expect(language, 'es');
    goalRecords.add(records);
    await writing?.future;
    return holds;
  }

  @override
  Future<void> updateCourseProgress({bool newCompletionsOnly = false}) async =>
      progressChecks++;

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _FakeAnalyticsService implements AnalyticsDataService {
  _FakeAnalyticsService(this.updateService);

  @override
  final AnalyticsUpdateService updateService;

  @override
  late final AnalyticsUpdateDispatcher updateDispatcher =
      AnalyticsUpdateDispatcher(this);

  /// What the learner holds: nothing unless a test adds to it, so each test
  /// sees what would be written.
  final List<GoalRecord> held = [];

  /// How many times the store was read.
  int reads = 0;

  @override
  Future<List<GoalRecord>> getGoalRecords(String language) async {
    reads++;
    return held;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  // start() touches ActivityPlanRepo.instance, whose storage reaches for
  // path_provider on construction.
  final tempDir = Directory.systemTemp.createTempSync('autosave_goals');
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        (methodCall) async => tempDir.path,
      );

  setUpAll(() {
    dotenv.testLoad(mergeWith: {'BOT_NAME': 'pangeabot'});
    return GetStorage.init('activity_plan_storage');
  });

  const userId = '@test:fakeServer.notExisting';
  const roomId = '!session:fakeServer.notExisting';

  Event stateEvent(Room room, String type, Map<String, dynamic> content) =>
      Event(
        type: type,
        content: content,
        stateKey: '',
        senderId: userId,
        eventId: '\$$type',
        originServerTs: DateTime.utc(2026, 12, 8, 13, 37),
        room: room,
      );

  /// How many course progress checks a goal award starts, on a session the
  /// learner has [saved] or is still in, or one where they hold no seat
  /// unless [seated].
  Future<int> progressChecksAfterAward({
    required bool saved,
    bool seated = true,
  }) async {
    final client = await getTestClient(name: 'autosave-goals-$saved-$seated');
    addTearDown(client.dispose);

    final updates = _FakeUpdateService();
    final service = ActivityAutoSaveService(
      client: client,
      analyticsService: _FakeAnalyticsService(updates),
    );
    addTearDown(service.dispose);

    // The seat is archived BEFORE the service listens: `setState` emits on
    // `onRoomState`, and the archive's own role event already recounts.
    final room = Room(id: roomId, client: client, membership: Membership.join);
    room.setState(
      stateEvent(
        room,
        PangeaEventTypes.activityRole,
        ActivityRolesModel({
          'r1': ActivityRoleModel(
            id: 'r1',
            userId: seated ? userId : '@other:fakeServer.notExisting',
            role: 'Caller',
            finishedAt: saved ? DateTime.utc(2026, 12, 8, 13, 36) : null,
            archivedAt: saved ? DateTime.utc(2026, 12, 8, 13, 36, 44) : null,
          ),
        }).toJson(),
      ),
    );
    client.rooms.add(room);
    expect(room.hasArchivedActivity, saved);
    await service.start();
    await pumpEventQueue();
    expect(updates.progressChecks, 0, reason: 'nothing recounted before');

    // The award arrives as room state; `setState` is what sync calls, and it
    // emits on `onRoomState`.
    final award = stateEvent(
      room,
      PangeaEventTypes.orchestratorAwardedGoals,
      OrchestratorAwardedGoals(
        awards: {
          'r1': ['g1'],
        },
      ).toJson(),
    );
    room.setState(award);
    await pumpEventQueue();

    return updates.progressChecks;
  }

  test('a goal awarded while another is being written is recorded once that '
      'write settles', () async {
    final client = await getTestClient(name: 'autosave-goal-during-write');
    addTearDown(client.dispose);
    final updates = _FakeUpdateService()..writing = Completer<void>();
    final service = ActivityAutoSaveService(
      client: client,
      analyticsService: _FakeAnalyticsService(updates),
    );
    addTearDown(service.dispose);
    final room = activitySessionRoom(
      client,
      roles: {'r1': ActivityRoleModel(id: 'r1', userId: userId, role: 'Fan')},
      saved: {'goal_xp': 100},
    );
    client.rooms.add(room);
    await service.start();
    await pumpEventQueue();

    void award(List<String> goals) => room.setState(
      activitySessionStateEvent(
        room,
        type: PangeaEventTypes.orchestratorAwardedGoals,
        content: OrchestratorAwardedGoals(awards: {'r1': goals}).toJson(),
        originServerTs: DateTime.utc(2026, 12, 28, 13, goals.length),
      ),
    );
    List<String?> recorded() => [
      for (final record in updates.goalRecords.expand((records) => records))
        record.id,
    ];

    award(['slug-1']);
    await pumpEventQueue();
    award(['slug-1', 'slug-2']);
    await pumpEventQueue();
    expect(recorded(), ['goal:$testSessionRoomId:slug-1']);

    updates.writing!.complete();
    await pumpEventQueue();
    expect(recorded(), [
      'goal:$testSessionRoomId:slug-1',
      'goal:$testSessionRoomId:slug-2',
    ]);
  });

  // .github#1098: a goal pays in part as it fills, and the rest on earning.
  test('a part payment is not short a point to binary rounding', () async {
    final client = await getTestClient(name: 'autosave-goal-rounding');
    addTearDown(client.dispose);
    final updates = _FakeUpdateService();
    final analytics = _FakeAnalyticsService(updates);
    final service = ActivityAutoSaveService(
      client: client,
      analyticsService: analytics,
    );
    addTearDown(service.dispose);
    final room = activitySessionRoom(
      client,
      roles: {'r1': ActivityRoleModel(id: 'r1', userId: userId, role: 'Fan')},
      saved: {'goal_xp': 150},
    );
    client.rooms.add(room);
    await service.start();
    await pumpEventQueue();

    room.setState(
      activitySessionStateEvent(
        room,
        type: PangeaEventTypes.orchestratorAwardedGoals,
        content: {
          'awards': <String, dynamic>{},
          'progress': {
            'r1': {
              'slug-1': {'done': 82, 'total': 100, 'hint': ''},
            },
          },
        },
        originServerTs: DateTime.utc(2026, 12, 29, 14),
      ),
    );
    await pumpEventQueue();

    // 150 * 0.82 is 122.99999999999999 in binary.
    expect(updates.goalRecords.single.single.xp, 123);
  });

  test('a goal part-filled is paid that part, and earning it pays only the '
      'rest', () async {
    final client = await getTestClient(name: 'autosave-goal-parts');
    addTearDown(client.dispose);
    final updates = _FakeUpdateService();
    final analytics = _FakeAnalyticsService(updates);
    final service = ActivityAutoSaveService(
      client: client,
      analyticsService: analytics,
    );
    addTearDown(service.dispose);
    final room = activitySessionRoom(
      client,
      roles: {'r1': ActivityRoleModel(id: 'r1', userId: userId, role: 'Fan')},
      saved: {'goal_xp': 100},
    );
    client.rooms.add(room);
    await service.start();
    await pumpEventQueue();

    var minute = 0;
    Future<void> state(Map<String, dynamic> content) async {
      room.setState(
        activitySessionStateEvent(
          room,
          type: PangeaEventTypes.orchestratorAwardedGoals,
          content: content,
          originServerTs: DateTime.utc(2026, 12, 28, 14, minute++),
        ),
      );
      await pumpEventQueue();
      // What was written is now what the learner holds.
      analytics.held
        ..clear()
        ..addAll(updates.goalRecords.expand((records) => records));
    }

    Map<String, dynamic> filled(int done) => {
      'awards': <String, dynamic>{},
      'progress': {
        'r1': {
          'slug-1': {'done': done, 'total': 100, 'hint': ''},
        },
      },
    };
    List<(String?, int)> recorded() => [
      for (final record in updates.goalRecords.expand((records) => records))
        (record.id, record.xp),
    ];

    await state(filled(40));
    expect(recorded(), [('goal:$testSessionRoomId:slug-1:part:40', 40)]);

    // The same fill seen again pays nothing more, and with every record it
    // could owe already written the store is not read to find that out.
    final reads = analytics.reads;
    await state(filled(40));
    expect(recorded(), hasLength(1));
    expect(analytics.reads, reads);

    await state(filled(64));
    expect(recorded().last, ('goal:$testSessionRoomId:slug-1:part:64', 24));

    await state({
      'awards': {
        'r1': ['slug-1'],
      },
    });
    expect(recorded().last, ('goal:$testSessionRoomId:slug-1', 36));
    expect(GoalRecord.xpOf(analytics.held), 100);

    // After a restart nothing is remembered. The session is read once, found
    // paid, and not read again on later checks.
    service.dispose();
    final restarted = ActivityAutoSaveService(
      client: client,
      analyticsService: analytics,
    );
    addTearDown(restarted.dispose);
    await restarted.start();
    await pumpEventQueue();
    final written = recorded().length;
    final readsAfterStart = analytics.reads;
    final earned = {
      'awards': {
        'r1': ['slug-1'],
      },
    };
    await state(earned);
    final readsOnceFound = analytics.reads;
    expect(readsOnceFound, lessThanOrEqualTo(readsAfterStart + 1));
    await state(earned);
    await state(earned);
    expect(recorded(), hasLength(written));
    expect(analytics.reads, readsOnceFound);
  });

  test('a goal awarded on a saved session recounts course progress', () async {
    expect(await progressChecksAfterAward(saved: true), 1);
  });

  // client#9698: a goal's XP counts toward its Missions as it is awarded.
  test('so does a goal awarded while the session runs', () async {
    expect(await progressChecksAfterAward(saved: false), 1);
  });

  test('a goal awarded where the learner holds no seat does not', () async {
    expect(await progressChecksAfterAward(saved: false, seated: false), 0);
  });

  // client#10088
  test('a goal is recorded as it is awarded, once, and one that could not be '
      'is recorded at the next check', () async {
    final client = await getTestClient(name: 'autosave-goal-records');
    addTearDown(client.dispose);
    final updates = _FakeUpdateService()..holds = false;
    final analytics = _FakeAnalyticsService(updates);
    final service = ActivityAutoSaveService(
      client: client,
      analyticsService: analytics,
    );
    addTearDown(service.dispose);
    final room = activitySessionRoom(
      client,
      roles: {'r1': ActivityRoleModel(id: 'r1', userId: userId, role: 'Fan')},
      saved: {'goal_xp': 100},
    );
    client.rooms.add(room);
    await service.start();
    await pumpEventQueue();
    expect(updates.goalRecords, isEmpty);

    void award(List<String> goals) => room.setState(
      activitySessionStateEvent(
        room,
        type: PangeaEventTypes.orchestratorAwardedGoals,
        content: OrchestratorAwardedGoals(awards: {'r1': goals}).toJson(),
        originServerTs: DateTime.utc(2026, 12, 22, 13, goals.length),
      ),
    );
    List<String?> recorded() => [
      for (final record in updates.goalRecords.expand((records) => records))
        record.id,
    ];

    award(['slug-1']);
    await pumpEventQueue();
    expect(recorded(), ['goal:$testSessionRoomId:slug-1']);

    // It was not held, so the next check of the session brings it again: here,
    // the one a change of its seats makes.
    updates
      ..holds = true
      ..goalRecords.clear();
    room.setState(
      activitySessionStateEvent(
        room,
        type: PangeaEventTypes.activityRole,
        content: ActivityRolesModel({
          'r1': ActivityRoleModel(id: 'r1', userId: userId, role: 'Fan'),
          'r2': ActivityRoleModel(id: 'r2', userId: '@o:x', role: 'Visitor'),
        }).toJson(),
        originServerTs: DateTime.utc(2026, 12, 22, 14),
      ),
    );
    await pumpEventQueue();
    expect(recorded(), ['goal:$testSessionRoomId:slug-1']);

    updates.goalRecords.clear();
    award(['slug-1', 'slug-2']);
    await pumpEventQueue();
    expect(recorded(), ['goal:$testSessionRoomId:slug-2']);

    // One met on another language is brought again once the store has loaded
    // the learner's next one, with nothing new in the session.
    updates.holds = false;
    award(['slug-1', 'slug-2', 'slug-3']);
    await pumpEventQueue();
    updates
      ..holds = true
      ..goalRecords.clear();
    analytics.updateDispatcher.sendActivityAnalyticsUpdate(null);
    await pumpEventQueue();
    expect(recorded(), ['goal:$testSessionRoomId:slug-3']);
  });
}
