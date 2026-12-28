import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_storage/get_storage.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:fluffychat/features/activity_sessions/activity_plan_model.dart';
import 'package:fluffychat/features/activity_sessions/activity_plan_repo.dart';
import 'package:fluffychat/features/activity_sessions/activity_role_model.dart';
import 'package:fluffychat/routes/chat/choreographer/activity_orchestrator/orchestrator_controller.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';
import 'activity_session_fixtures.dart';
import 'get_test_client.dart';

/// #10084: the controller keeps the current goal's hint in step with the
/// room, including when the plan lands after the chat has opened.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  final tempDir = Directory.systemTemp.createTempSync('orchestrator_hint');
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        (methodCall) async => tempDir.path,
      );

  setUpAll(() {
    dotenv.testLoad(mergeWith: {'BOT_NAME': 'pangeabot'});
    return GetStorage.init('activity_plan_storage');
  });

  Map<String, Object?> progress(String hint) => {
    'awards': <String, Object?>{},
    'progress': {
      'r1': {
        'slug-1': {'done': 40, 'total': 100, 'hint': hint},
      },
    },
  };

  test('a new hint is read as it arrives, and cleared when the goal is '
      'earned', () async {
    final client = await getTestClient(name: 'orchestrator-hint');
    addTearDown(client.dispose);
    final room = activitySessionRoom(
      client,
      roles: {
        'r1': ActivityRoleModel(
          id: 'r1',
          userId: testSessionUserId,
          role: 'Fan',
        ),
      },
    );
    final controller = OrchestratorController(room: room);
    addTearDown(controller.dispose);
    expect(controller.hint.value, '');
    final ticks = controller.awardedGoalsVersion.value;

    room.setState(
      activitySessionStateEvent(
        room,
        type: PangeaEventTypes.orchestratorAwardedGoals,
        content: progress('Add the day.'),
      ),
    );
    await pumpEventQueue();
    expect(controller.hint.value, 'Add the day.');
    expect(controller.awardedGoalsVersion.value, greaterThan(ticks));

    room.setState(
      activitySessionStateEvent(
        room,
        type: PangeaEventTypes.orchestratorAwardedGoals,
        content: {
          'awards': {
            'r1': ['slug-1'],
          },
        },
      ),
    );
    await pumpEventQueue();
    expect(controller.hint.value, '');
  });

  test('a hint waiting when the plan lands after the chat opened is read '
      'then', () async {
    final client = await getTestClient(name: 'orchestrator-hint-late-plan');
    addTearDown(client.dispose);
    final room = activitySessionRoom(
      client,
      roles: {
        'r1': ActivityRoleModel(
          id: 'r1',
          userId: testSessionUserId,
          role: 'Fan',
        ),
      },
    );
    final controller = OrchestratorController(room: room);
    addTearDown(controller.dispose);
    // The controller's first read of the timeline finishes before the test
    // ends and its client closes.
    await pumpEventQueue();

    // The progress is put in the room's state without a room state event,
    // as it stands when the app restarts: only the plan landing says to
    // read it.
    final waiting = activitySessionStateEvent(
      room,
      type: PangeaEventTypes.orchestratorAwardedGoals,
      content: progress('Add the day.'),
    );
    room.states[PangeaEventTypes.orchestratorAwardedGoals] = {'': waiting};
    expect(controller.hint.value, '');

    // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
    ActivityPlanRepo.instance.notifyListeners();
    expect(controller.hint.value, 'Add the day.');
  });

  test('goals earned before a restart are not earned again when the plan '
      'lands after the chat opened', () async {
    final client = await getTestClient(name: 'orchestrator-seen-late-plan');
    addTearDown(client.dispose);
    final room = activitySessionRoom(
      client,
      roles: {
        'r1': ActivityRoleModel(
          id: 'r1',
          userId: testSessionUserId,
          role: 'Fan',
        ),
      },
      awarded: {
        'r1': ['slug-1'],
      },
    );
    // No plan yet, as after a restart: no goal can be read.
    final plan = room.states.remove(PangeaEventTypes.activityPlan)!;
    final controller = OrchestratorController(room: room);
    addTearDown(controller.dispose);
    final earned = <Set<ActivityRoleGoal>>[];
    final sub = controller.goalCompletionStream.stream.listen(earned.add);
    addTearDown(sub.cancel);
    await pumpEventQueue();

    room.states[PangeaEventTypes.activityPlan] = plan;
    // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
    ActivityPlanRepo.instance.notifyListeners();

    // The next helpful message rewrites the same event with progress.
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
              'slug-2': {'done': 12, 'total': 100, 'hint': 'More.'},
            },
          },
        },
      ),
    );
    await pumpEventQueue();
    expect(earned, isEmpty);

    // A goal earned after that is still announced, and only that one.
    room.setState(
      activitySessionStateEvent(
        room,
        type: PangeaEventTypes.orchestratorAwardedGoals,
        content: {
          'awards': {
            'r1': ['slug-1', 'slug-2'],
          },
        },
      ),
    );
    await pumpEventQueue();
    expect(earned, hasLength(1));
    expect(earned.single, hasLength(1));
  });

  test('a goal whose wording changes under an open chat is not earned '
      'again, and the next one still is', () async {
    final client = await getTestClient(name: 'orchestrator-seen-reworded');
    addTearDown(client.dispose);
    final room = activitySessionRoom(
      client,
      roles: {
        'r1': ActivityRoleModel(
          id: 'r1',
          userId: testSessionUserId,
          role: 'Fan',
        ),
      },
      awarded: {
        'r1': ['slug-1'],
      },
    );
    final controller = OrchestratorController(room: room);
    addTearDown(controller.dispose);
    final earned = <Set<ActivityRoleGoal>>[];
    final sub = controller.goalCompletionStream.stream.listen(earned.add);
    addTearDown(sub.cancel);
    await pumpEventQueue();

    // The same goals, reworded, as a fresh plan or a translation brings.
    final plan = room.getState(PangeaEventTypes.activityPlan)!.content;
    room.setState(
      activitySessionStateEvent(
        room,
        type: PangeaEventTypes.activityPlan,
        content:
            jsonDecode(jsonEncode(plan).replaceAll('"goal ', '"objetivo '))
                as Map<String, Object?>,
      ),
    );
    room.setState(
      activitySessionStateEvent(
        room,
        type: PangeaEventTypes.orchestratorAwardedGoals,
        content: {
          'awards': {
            'r1': ['slug-1', 'slug-2'],
          },
        },
      ),
    );
    await pumpEventQueue();
    expect(earned, hasLength(1));
    expect(earned.single.map((g) => g.goalSlug), ['slug-2']);
    expect(earned.single.single.description, startsWith('objetivo'));
  });

  test('a goal earned while the plan is still loading is announced when '
      'the plan lands', () async {
    final client = await getTestClient(name: 'orchestrator-seen-loading');
    addTearDown(client.dispose);
    final room = activitySessionRoom(
      client,
      roles: {
        'r1': ActivityRoleModel(
          id: 'r1',
          userId: testSessionUserId,
          role: 'Fan',
        ),
      },
      awarded: {
        'r1': ['slug-1'],
      },
    );
    final plan = room.states.remove(PangeaEventTypes.activityPlan)!;
    final controller = OrchestratorController(room: room);
    addTearDown(controller.dispose);
    final earned = <Set<ActivityRoleGoal>>[];
    final sub = controller.goalCompletionStream.stream.listen(earned.add);
    addTearDown(sub.cancel);
    await pumpEventQueue();

    room.setState(
      activitySessionStateEvent(
        room,
        type: PangeaEventTypes.orchestratorAwardedGoals,
        content: {
          'awards': {
            'r1': ['slug-1', 'slug-2'],
          },
        },
      ),
    );
    await pumpEventQueue();
    expect(earned, isEmpty);

    room.states[PangeaEventTypes.activityPlan] = plan;
    // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
    ActivityPlanRepo.instance.notifyListeners();
    await pumpEventQueue();
    expect(earned, hasLength(1));
    expect(earned.single.map((g) => g.goalSlug), ['slug-2']);
  });
}
