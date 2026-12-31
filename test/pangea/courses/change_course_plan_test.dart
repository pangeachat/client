import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_storage/get_storage.dart';
import 'package:go_router/go_router.dart';
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fluffychat/features/course_plans/courses/course_plan_event.dart';
import 'package:fluffychat/features/course_plans/courses/course_plan_model.dart';
import 'package:fluffychat/features/course_plans/courses/course_plan_room_extension.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';
import 'package:fluffychat/routes/courses/own/selected_course_page.dart';
import 'package:fluffychat/routes/settings/settings_learning/language_level_type_enum.dart';
import 'package:fluffychat/widgets/matrix.dart';
import '../fake_matrix.dart';
import '../fake_pangea_controller.dart';
import '../get_test_client.dart';
import 'course_missions_fixtures.dart';

/// An admin who picks a plan for a course that already has one is changing
/// it, and the page says so. Where students have joined, who may have
/// progress in the plan being replaced, it asks before it changes anything.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const spaceId = '!course:fakeServer.notExisting';

  late Client client;
  late SharedPreferences store;

  setUpAll(() async {
    final tempDir = await Directory.systemTemp.createTemp('change_plan');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (methodCall) async => tempDir.path,
        );
    await GetStorage.init('env_override');
    dotenv.testLoad(
      mergeWith: {
        'SYNAPSE_URL': 'https://fakeServer.notExisting',
        'CMS_API': 'https://cms.test.invalid',
      },
    );
    SharedPreferences.setMockInitialValues({});
    store = await SharedPreferences.getInstance();
    MatrixState.pangeaController = FakePangeaController();
  });

  setUp(() async {
    client = await getTestClient();
  });

  tearDown(() async {
    await client.dispose();
  });

  /// A course with [students] joined and,
  /// when [planId] is set, that plan.
  Room course({String? planId, int students = 0}) {
    final room = Room(id: spaceId, client: client, membership: Membership.join);
    client.rooms.add(room);
    putState(room, EventTypes.RoomCreate, {'type': RoomCreationTypes.mSpace});
    putPowerLevels(room);
    void join(String userId, String name) => room.setState(
      Event(
        type: EventTypes.RoomMember,
        content: {'membership': 'join', 'displayname': name},
        stateKey: userId,
        senderId: userId,
        eventId: '\$member_$userId',
        originServerTs: DateTime.utc(2026, 10, 1),
        room: room,
      ),
    );
    for (var i = 1; i <= students; i++) {
      join('@student$i:fakeServer.notExisting', 'Student $i');
    }
    if (planId != null) {
      putState(
        room,
        PangeaEventTypes.coursePlan,
        CoursePlanEvent(uuid: planId, l2: 'es').toJson(),
      );
    }
    // The member list above is the whole of it: nothing to ask the server.
    room.summary.mJoinedMemberCount = students;
    room.partial = false;
    return room;
  }

  final newPlan = CoursePlanModel(
    uuid: 'quest-2',
    title: 'Spanish II',
    description: 'More Spanish.',
    targetLanguage: 'es',
    languageOfInstructions: 'en',
    cefrLevel: LanguageLevelTypeEnum.a2,
    topicIds: const [],
    mediaIds: const [],
    createdAt: DateTime(2026),
    updatedAt: DateTime(2026),
  );

  Future<SelectedCourseController> pumpPage(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (context, state) => const SelectedCourse(
            'quest-2',
            SelectedCourseMode.addToSpace,
            spaceId: spaceId,
          ),
        ),
      ],
    );
    await tester.pumpWidget(
      TestMatrix(
        clients: [client],
        store: store,
        child: MaterialApp.router(
          routerConfig: router,
          locale: const Locale('en'),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));
    return tester.state<SelectedCourseController>(find.byType(SelectedCourse));
  }

  /// The page keeps a spinner turning while its plan loads, so it never
  /// settles: a few frames carry a dialog in or out.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  /// Lets the plan's load, and any save a test went on to, run out their
  /// retry timers.
  Future<void> drop(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 60));
  }

  testWidgets('a course with no plan adds one', (tester) async {
    course();
    final page = await pumpPage(tester);
    expect(page.title, 'Add a course plan');
    expect(page.buttonText, 'Add a course plan');
    await drop(tester);
  });

  testWidgets('a course that has a plan changes it, in the title and on the '
      'button', (tester) async {
    course(planId: 'quest-1');
    final page = await pumpPage(tester);
    expect(page.title, 'Change course plan');
    expect(page.buttonText, 'Change course plan');
    expect(find.text('Add a course plan'), findsNothing);
    await drop(tester);
  });

  testWidgets('with students joined, it asks first, and Cancel leaves the '
      'plan as it was', (tester) async {
    final room = course(planId: 'quest-1', students: 2);
    final page = await pumpPage(tester);

    final change = page.addCourseToSpace(newPlan);
    await settle(tester);
    expect(find.text('Change course plan?'), findsOneWidget);
    expect(
      find.text(
        'Students have joined this course and may already have progress in '
        'it. Changing the plan replaces the Can-Dos they are working '
        'through.',
      ),
      findsOneWidget,
    );
    expect(find.widgetWithText(TextButton, 'Cancel'), findsOneWidget);
    expect(
      find.widgetWithText(TextButton, 'Change course plan'),
      findsOneWidget,
    );

    await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
    await settle(tester);
    await change;
    expect(find.text('Change course plan?'), findsNothing);
    expect(room.coursePlan?.uuid, 'quest-1');
    await drop(tester);
  });

  testWidgets('with no students in the course, it asks nothing', (
    tester,
  ) async {
    course(planId: 'quest-1');
    final page = await pumpPage(tester);

    page.addCourseToSpace(newPlan).ignore();
    await settle(tester);
    expect(find.text('Change course plan?'), findsNothing);
    await drop(tester);
  });

  testWidgets('picking the plan the course already has asks nothing', (
    tester,
  ) async {
    course(planId: 'quest-2', students: 2);
    final page = await pumpPage(tester);

    // Not awaited: with nothing to confirm it goes straight on to saving.
    page.addCourseToSpace(newPlan).ignore();
    await settle(tester);
    expect(find.text('Change course plan?'), findsNothing);
    await drop(tester);
  });
}
