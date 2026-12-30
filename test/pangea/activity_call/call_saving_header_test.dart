import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fluffychat/features/activity_sessions/activity_call_finisher.dart';
import 'package:fluffychat/features/activity_sessions/activity_call_records.dart';
import 'package:fluffychat/features/activity_sessions/activity_plan_model.dart';
import 'package:fluffychat/features/activity_sessions/activity_role_model.dart';
import 'package:fluffychat/features/activity_sessions/activity_roles_model.dart';
import 'package:fluffychat/features/activity_sessions/activity_roles_room_extension.dart';
import 'package:fluffychat/features/activity_sessions/activity_session_constants.dart';
import 'package:fluffychat/features/overlay/any_state_holder.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/chat/activity_sessions/activity_stats_menu.dart';
import 'package:fluffychat/routes/chat/activity_sessions/hard_session_call_bar.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';
import 'package:fluffychat/widgets/matrix.dart';
import '../activity_session_fixtures.dart';
import '../fake_pangea_controller.dart';
import '../get_test_client.dart';

/// From a hang-up until the finish lands, the session looks
/// finished-in-progress: the goal header says the call is being saved and
/// offers no active "I'm done!". A save that never lands gives it back.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const me = testSessionUserId;
  const partner = '@partner:fakeServer.notExisting';

  late Client client;

  setUpAll(() async {
    dotenv.testLoad(fileInput: 'BOT_NAME=@bot:fakeServer.notExisting');
    final tempDir = await Directory.systemTemp.createTemp('call_saving');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (methodCall) async => tempDir.path,
        );
  });

  setUp(() async {
    client = await getTestClient();
    MatrixState.pangeaController = FakePangeaController(client: client);
    MatrixState.pAnyState = PangeaAnyState();
  });

  tearDown(() async => client.dispose());

  Room session({DateTime? finishedAt}) => activitySessionRoom(
    client,
    roles: {
      'r1': ActivityRoleModel(
        id: 'r1',
        userId: me,
        role: 'Fan',
        finishedAt: finishedAt,
      ),
      'r2': ActivityRoleModel(id: 'r2', userId: partner, role: 'V'),
    },
  );

  Future<L10n> pumpHeader(WidgetTester tester, Room room) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(390.0, 900.0);
    addTearDown(tester.view.reset);
    // A session played by call docks its minimized call under the goals,
    // which reads the app's live call: none here.
    SharedPreferences.setMockInitialValues({});
    final store = await tester.runAsync(SharedPreferences.getInstance);
    await tester.pumpWidget(
      Provider<MatrixState>.value(
        value: Matrix(clients: [client], store: store!).createState(),
        child: MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: Scaffold(
            body: Stack(
              children: [
                ActivityStatsMenu(
                  visibilityNotifier: ValueNotifier(true),
                  setShowDropdown: (_) {},
                  activeGoalNotifier: ValueNotifier<ActivityRoleGoal?>(null),
                  room: room,
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return L10n.of(tester.element(find.byType(Scaffold)));
  }

  ActivityCallFinisher finisherWith(DateTime Function() now) =>
      ActivityCallFinisher(
        client: client,
        store: InMemoryActivityCallStore(),
        ready: () async => false,
        now: now,
        send: (room, type, txn, content) async => r'$sent',
      )..start();

  testWidgets('after a hang-up the header says the call is being saved and '
      'offers no "I\'m done!"; once the finish lands, the finished state', (
    tester,
  ) async {
    final finisher = finisherWith(DateTime.now);
    addTearDown(finisher.dispose);
    final room = session();
    // Played by call (Hard): the only kind of session the gap exists in.
    room.setState(
      activitySessionStateEvent(
        room,
        type: PangeaEventTypes.activityPlan,
        content: {
          ...twoRoleActivityPlan(activityId: testSessionActivityId).toJson(),
          ActivitySessionConstants.playLevel: 'hard',
        },
      ),
    );
    final l10n = await pumpHeader(tester, room);
    expect(find.text(l10n.completeActivityButton), findsWidgets);

    // The call ended by hang-up: the finish is asked for, after the save.
    await tester.runAsync(
      () => finisher.requestFinish(room.id, reason: 'hangup'),
    );
    await tester.pump();
    expect(find.text(l10n.completeActivityButton), findsNothing);
    // The goal band, not the list, says the call is being saved (#9929):
    // activity_goal_band_test.dart.

    // The finish lands: the seat is finished.
    room.setState(
      activitySessionStateEvent(
        room,
        type: PangeaEventTypes.activityRole,
        content: ActivityRolesModel({
          'r1': ActivityRoleModel(
            id: 'r1',
            userId: me,
            role: 'Fan',
            finishedAt: DateTime.now(),
          ),
          'r2': ActivityRoleModel(id: 'r2', userId: partner, role: 'V'),
        }).toJson(),
      ),
    );
    finisher.revision.value++;
    await tester.pump();
    expect(room.hasCompletedRole, isTrue);
    expect(find.text(l10n.activityCallSaving), findsNothing);
    expect(find.text(l10n.completeActivityButton), findsNothing);
  });

  testWidgets('a save that never lands gives "I\'m done!" back once it is '
      'taking longer than usual', (tester) async {
    // The finish was asked for longer ago than the bar's "still saving".
    final finisher = finisherWith(
      () => DateTime.now().subtract(
        HardSessionCallBar.stillSavingAfter + const Duration(seconds: 1),
      ),
    );
    addTearDown(finisher.dispose);
    final room = session();
    await tester.runAsync(
      () => finisher.requestFinish(room.id, reason: 'hangup'),
    );
    final l10n = await pumpHeader(tester, room);
    expect(finisher.isSaving(room.id), isTrue);
    expect(find.text(l10n.activityCallSaving), findsNothing);
    expect(find.text(l10n.completeActivityButton), findsWidgets);
  });

  testWidgets('a session not played by call keeps "I\'m done!" whatever the '
      'finisher holds', (tester) async {
    final finisher = finisherWith(DateTime.now);
    addTearDown(finisher.dispose);
    final room = session();
    await tester.runAsync(
      () => finisher.requestFinish(room.id, reason: 'hangup'),
    );
    final l10n = await pumpHeader(tester, room);
    expect(finisher.isSaving(room.id), isTrue);
    expect(find.text(l10n.activityCallSaving), findsNothing);
    expect(find.text(l10n.completeActivityButton), findsWidgets);
  });
}
