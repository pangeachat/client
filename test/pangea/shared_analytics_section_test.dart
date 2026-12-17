import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_storage/get_storage.dart';
import 'package:go_router/go_router.dart';
import 'package:matrix/matrix.dart';
import 'package:provider/provider.dart';

import 'package:fluffychat/features/analytics_access/analytics_sharing_extension.dart';
import 'package:fluffychat/features/analytics_access/join_room_analytics_access_extension.dart';
import 'package:fluffychat/features/navigation/workspace_nav.dart';
import 'package:fluffychat/features/protected_courses/protected_course_status_store.dart';
import 'package:fluffychat/features/protected_courses/protected_courses_extension.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/constants/model_keys.dart';
import 'package:fluffychat/pangea/common/widgets/course_avatar.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_room_types.dart';
import 'package:fluffychat/routes/settings/settings_learning/shared_analytics_section.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'analytics_sharing_rooms.dart';
import 'get_test_client.dart';

class _FakeMatrix implements MatrixState {
  _FakeMatrix(this.client);

  @override
  final Client client;

  @override
  String toString({DiagnosticLevel minLevel = DiagnosticLevel.info}) =>
      '_FakeMatrix';

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// The learner's analytics room while its members cannot be read.
class _UnreadableAnalyticsRoom extends Room {
  _UnreadableAnalyticsRoom(Client client)
    : super(id: analyticsRoomId, client: client, membership: Membership.join) {
    setState(
      stateEvent(this, EventTypes.RoomCreate, {
        'type': PangeaRoomTypes.analytics,
        ModelKey.langCode: 'de',
      }),
    );
  }

  @override
  Future<List<User>> requestParticipants([
    List<Membership> membershipFilter = const [],
    bool suppressWarning = false,
    bool? cache,
  ]) async => throw Exception('no connection');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const courseId = '!course:fakeServer.notExisting';
  const teacherId = '@rivera:fakeServer.notExisting';

  late Client client;

  setUpAll(() async {
    // Avatar compares against BotName.byEnvironment, which reads GetStorage
    // (path_provider-backed) and dotenv.
    final tempDir = await Directory.systemTemp.createTemp('shared_section');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (methodCall) async => tempDir.path,
        );
    await GetStorage.init('env_override');
    dotenv.testLoad(mergeWith: {'BOT_NAME': 'pangeabot'});
  });

  // Created outside the widget test's fake clock: the client's setup is real
  // I/O, which never completes inside it.
  setUp(() async {
    client = await getTestClient();
  });

  tearDown(() async {
    await client.dispose();
  });

  testWidgets('a shared course shows its avatar and opens its course page', (
    tester,
  ) async {
    final course = Room(
      id: courseId,
      client: client,
      membership: Membership.join,
    );
    course.setState(
      Event(
        type: EventTypes.RoomName,
        content: {'name': 'Spanish 101'},
        senderId: '@teacher:fakeServer.notExisting',
        eventId: '\$name',
        originServerTs: DateTime.utc(2026, 1, 1),
        stateKey: '',
        room: course,
      ),
    );
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (_, _) => Scaffold(
            body: SharedCourseTile(
              shared: SharedCourse(
                course: course,
                teachers: [
                  User(teacherId, displayName: 'Ms Rivera', room: course),
                ],
              ),
            ),
          ),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      MaterialApp.router(
        routerConfig: router,
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(CourseAvatar), findsOneWidget);
    expect(find.byType(Icon), findsNothing);
    // The course's teacher who can see the learner's progress, under it.
    expect(find.text('Ms Rivera'), findsOneWidget);

    await tester.tap(find.text('Spanish 101'));
    await tester.pumpAndSettle();

    expect(
      router.routeInformationProvider.value.uri.toString(),
      WorkspaceNav.openCourse(Uri.parse('/'), courseId),
    );
  });

  group('the section', () {
    const secondCourseId = '!second:fakeServer.notExisting';
    const sharingWithNoOne =
        "You aren't sharing your learning progress with any course.";
    const canStop =
        'Teachers in these courses can see your learning progress. '
        'Leave a course to stop sharing.';
    const cannotStop =
        'Teachers in these courses can see your learning progress.';

    Future<void> open(WidgetTester tester) async {
      await tester.pumpWidget(
        Provider<MatrixState>.value(
          value: _FakeMatrix(client),
          child: const MaterialApp(
            localizationsDelegates: L10n.localizationsDelegates,
            supportedLocales: L10n.supportedLocales,
            home: Scaffold(
              body: SingleChildScrollView(child: SharedAnalyticsSection()),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    /// The server tells the app that [userId] joined [room].
    Future<void> syncJoin(WidgetTester tester, Room room, String userId) async {
      client.onSync.add(
        SyncUpdate(
          nextBatch: 'next',
          rooms: RoomsUpdate(
            join: {
              room.id: JoinedRoomUpdate(state: [joinEvent(room, userId)]),
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    final courseTile = find.byType(SharedCourseTile);

    // The popup on joining opens this page, often before the server has let
    // the course's teachers into the analytics the learner already has.
    testWidgets('lists a course just joined before its teachers are let into '
        'the analytics', (tester) async {
      client.rooms = [
        course(client, courseId, [teacherId]),
        analyticsRoom(client, []),
      ];
      await tester.runAsync(
        () => client.grantInstructorsAnalyticsAccess(courseId),
      );
      await open(tester);

      expect(courseTile, findsOneWidget);
      expect(find.text(sharingWithNoOne), findsNothing);
    });

    // One that began to require sharing after the learner joined.
    testWidgets('lists a course once its teacher is let into the analytics', (
      tester,
    ) async {
      final analytics = analyticsRoom(client, []);
      client.rooms = [
        course(client, courseId, [teacherId]),
        analytics,
      ];
      await open(tester);
      expect(find.text(sharingWithNoOne), findsOneWidget);
      expect(courseTile, findsNothing);

      joinAll(analytics, [teacherId]);
      await syncJoin(tester, analytics, teacherId);

      expect(courseTile, findsOneWidget);
      expect(find.text(sharingWithNoOne), findsNothing);
    });

    testWidgets('lists a course joined while it is open', (tester) async {
      client.rooms = [];
      await open(tester);
      expect(find.text(sharingWithNoOne), findsOneWidget);

      final joined = course(client, courseId, [teacherId]);
      client.rooms = [joined];
      await syncJoin(tester, joined, learnerId);

      expect(courseTile, findsOneWidget);
    });

    // Sync brings the join before the app asks the server to let the course's
    // teachers into the analytics the learner already has.
    testWidgets('lists a course joined while it is open, its teachers not yet '
        'let into the analytics', (tester) async {
      final analytics = analyticsRoom(client, []);
      client.rooms = [analytics];
      await open(tester);
      final joined = course(client, courseId, [teacherId]);
      client.rooms = [joined, analytics];
      await syncJoin(tester, joined, learnerId);

      await tester.runAsync(
        () => client.grantInstructorsAnalyticsAccess(courseId),
      );
      await tester.pumpAndSettle();

      expect(courseTile, findsOneWidget);
      expect(find.text(sharingWithNoOne), findsNothing);
    });

    testWidgets('drops a course the learner leaves while it is open', (
      tester,
    ) async {
      client.rooms = [
        course(client, courseId, [teacherId]),
      ];
      await open(tester);
      expect(courseTile, findsOneWidget);

      client.rooms = [];
      client.onSync.add(
        SyncUpdate(
          nextBatch: 'next',
          rooms: RoomsUpdate(leave: {courseId: LeftRoomUpdate()}),
        ),
      );
      await tester.pumpAndSettle();

      expect(courseTile, findsNothing);
      expect(find.text(sharingWithNoOne), findsOneWidget);
    });

    testWidgets('keeps its list when a refresh of it fails', (tester) async {
      final joined = course(client, courseId, [teacherId]);
      client.rooms = [joined];
      await open(tester);
      expect(courseTile, findsOneWidget);

      client.rooms = [joined, _UnreadableAnalyticsRoom(client)];
      await syncJoin(tester, joined, teacherId);

      expect(courseTile, findsOneWidget);
      expect(find.text(canStop), findsOneWidget);
    });

    testWidgets('keeps the course while the first analytics wait for its '
        'teachers', (tester) async {
      final joined = course(client, courseId, [teacherId]);
      client.rooms = [joined];
      await open(tester);
      expect(courseTile, findsOneWidget);

      final analytics = analyticsRoom(client, []);
      client.rooms = [joined, analytics];
      await syncJoin(tester, analytics, learnerId);

      expect(courseTile, findsOneWidget);
    });

    // A course that manages the learner cannot be left
    // (managed-accounts.instructions.md).
    testWidgets('names leaving only when a listed course can be left', (
      tester,
    ) async {
      final store = ProtectedCourseStatusStore.instance;
      addTearDown(store.clear);
      final protected = course(client, courseId, [teacherId]);
      protected.setState(
        stateEvent(protected, PangeaEventTypes.courseManagement, {
          'protected': true,
        }),
      );
      client.rooms = [protected];
      await open(tester);
      expect(courseTile, findsOneWidget);
      expect(find.text(cannotStop), findsOneWidget);

      store.debugSet(
        learnerId,
        const ProtectedCourseStatus(managedBy: [courseId]),
      );
      await tester.pumpAndSettle();
      expect(find.text(cannotStop), findsOneWidget);

      // Graduated: the course no longer manages them, so they may leave it.
      store.debugSet(learnerId, const ProtectedCourseStatus());
      await tester.pumpAndSettle();
      expect(find.text(canStop), findsOneWidget);
    });

    // On a wide panel the line without leaving fits on one row.
    testWidgets('keeps its line as close to the heading on one row as on two', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(900, 600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final store = ProtectedCourseStatusStore.instance;
      addTearDown(store.clear);
      final protected = course(client, courseId, [teacherId]);
      protected.setState(
        stateEvent(protected, PangeaEventTypes.courseManagement, {
          'protected': true,
        }),
      );
      client.rooms = [protected];
      await open(tester);
      final oneRow = tester.getRect(find.text(cannotStop));

      store.debugSet(learnerId, const ProtectedCourseStatus());
      await tester.pumpAndSettle();
      final twoRows = tester.getRect(find.text(canStop));

      expect(twoRows.height, oneRow.height * 2);
      expect(oneRow.top, twoRows.top);
    });

    // Each picture stands beside the name it belongs to.
    testWidgets('reads a teacher and another viewer out once each', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      const tutorId = '@tutor:fakeServer.notExisting';
      client.rooms = [
        course(client, courseId, [teacherId]),
        analyticsRoom(client, [teacherId, tutorId]),
      ];
      await open(tester);

      final spoken = <String>[];
      void listen(SemanticsNode node) {
        spoken.add(node.label);
        node.visitChildren((child) {
          listen(child);
          return true;
        });
      }

      listen(tester.getSemantics(find.byType(Scaffold)));
      final heard = spoken.join('\n');
      expect('Rivera'.allMatches(heard), hasLength(1), reason: heard);
      expect('Tutor'.allMatches(heard), hasLength(1), reason: heard);
      semantics.dispose();
    });

    testWidgets('names leaving when one of two courses can be left', (
      tester,
    ) async {
      final protected = course(client, courseId, [teacherId]);
      protected.setState(
        stateEvent(protected, PangeaEventTypes.courseManagement, {
          'protected': true,
        }),
      );
      client.rooms = [
        protected,
        course(client, secondCourseId, [teacherId]),
      ];
      await open(tester);

      expect(courseTile, findsNWidgets(2));
      expect(find.text(canStop), findsOneWidget);
    });
  });
}
