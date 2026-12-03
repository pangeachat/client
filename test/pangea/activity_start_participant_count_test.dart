import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_storage/get_storage.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fluffychat/features/activity_sessions/activity_plan_repo.dart';
import 'package:fluffychat/features/analytics_data/analytics_data_service.dart';
import 'package:fluffychat/features/analytics_data/analytics_update_dispatcher.dart';
import 'package:fluffychat/features/navigation/workspace_nav.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/routes/chat/activity_sessions/activity_session_start_page.dart';
import 'package:fluffychat/routes/chat/activity_sessions/coursemate_avatar_stack_widget.dart';
import 'package:fluffychat/routes/chat/activity_sessions/not_started_session_controller.dart';
import 'package:fluffychat/widgets/avatar.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'fake_pangea_controller.dart';
import 'get_test_client.dart';

/// The start page counts the course's members once, to tell whether the course
/// can fill the activity's roles (activity-start-page.instructions.md, "The
/// CTA row"). It used to start the count again on every rebuild, flashing the
/// loading bar each time, and a count that failed went unreported. Play with
/// others shows the coursemates that count read, and none from a failed one.
/// Its label shows in full even when it takes three lines.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // GetStorage writes through path_provider, which has no implementation on
  // the test host.
  final tempDir = Directory.systemTemp.createTempSync('participant_count');
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        (methodCall) async => tempDir.path,
      );

  const courseId = '!course:fakeServer.notExisting';
  const twoSeatActivityId = 'two-seat-activity';
  const threeSeatActivityId = 'three-seat-activity';
  const coursemateIds = [
    '@amy:fakeServer.notExisting',
    '@ben:fakeServer.notExisting',
  ];

  /// The course's creator, so its admin.
  const adminId = '@teacher:fakeServer.notExisting';

  late Client client;
  late SharedPreferences store;

  Map<String, dynamic> plan(String activityId, List<String> roles) => {
    'activity_id': activityId,
    'title': 'Order at a café',
    'mode': 'Roleplay',
    'l2': 'es',
    'cefr_level': 'A1',
    'user_id': '@teacher:fakeServer.notExisting',
    'roles': [
      for (final role in roles) {'role_id': role, 'name': role},
    ],
  };

  setUpAll(() async {
    dotenv.testLoad(
      mergeWith: {
        'SYNAPSE_URL': 'https://fakeServer.notExisting',
        'CHOREO_API': 'https://choreo.test',
        'BOT_NAME': '@bot:fakeServer.notExisting',
      },
    );
    await GetStorage.init('env_override');
    await GetStorage.init('activity_plan_storage');
    SharedPreferences.setMockInitialValues({});
    store = await SharedPreferences.getInstance();

    // The page reads its plan before it shows any buttons. There is no
    // server here, so both plans are read once now and kept in the plan cache.
    MatrixState.pangeaController = FakePangeaController(
      accessToken: 'test-token',
    );
    final plans = {
      twoSeatActivityId: plan(twoSeatActivityId, ['Waiter', 'Customer']),
      threeSeatActivityId: plan(threeSeatActivityId, ['A', 'B', 'C']),
    };
    await http.runWithClient(
      () async {
        for (final id in plans.keys) {
          final lookup = await ActivityPlanRepo.instance.lookup(id);
          expect(lookup.status, ActivityPlanLookupStatus.found);
        }
      },
      () => MockClient(
        (request) async => http.Response(
          jsonEncode({
            'plan': plans[request.url.pathSegments.last],
            'l1': 'en',
            'version_id': 'v1',
          }),
          200,
          headers: {'content-type': 'application/json'},
        ),
      ),
    );
  });

  setUp(() async {
    client = await getTestClient();
    MatrixState.pangeaController = FakePangeaController(client: client);
    ErrorHandler.resetReportedOnceKeysForTest();
  });

  tearDown(() async => client.dispose());

  _CountedCourse addCourse({Membership membership = Membership.join}) {
    final course = _CountedCourse(client, courseId, membership);
    client.rooms.add(course);
    return course;
  }

  /// Lists [userIds] among [course]'s joined members, as a sync does before the
  /// count reads the whole list.
  void addMembers(_CountedCourse course, List<String> userIds) {
    for (final userId in userIds) {
      course.setState(
        Event(
          type: EventTypes.RoomMember,
          content: {'membership': Membership.join.name},
          stateKey: userId,
          senderId: userId,
          eventId: '\$join_$userId',
          originServerTs: DateTime.utc(2026, 12, 1),
          room: course,
        ),
      );
    }
  }

  /// Opens [activityId]'s start page from the course and waits for its plan.
  Future<void> openStartPage(WidgetTester tester, String activityId) async {
    final router = GoRouter(
      initialLocation: WorkspaceNav.openCourseActivity(courseId, activityId),
      routes: [
        GoRoute(
          path: '/',
          builder: (context, state) => ActivitySessionStartPage(
            activityId: activityId,
            parentId: courseId,
          ),
        ),
      ],
    );
    await tester.pumpWidget(
      _TestMatrix(
        clients: [client],
        store: store,
        child: MaterialApp.router(
          locale: const Locale('en'),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          routerConfig: router,
        ),
      ),
    );
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    // The plan comes out of the plan cache through file reads, which finish
    // only on the real clock, never on the test's fake one.
    final page = tester.state<ActivitySessionStartState>(
      find.byType(ActivitySessionStartPage),
    );
    for (var i = 0; i < 100 && page.loading; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
    expect(page.activity?.activityId, activityId);
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  L10n l10n(WidgetTester tester) =>
      L10n.of(tester.element(find.byType(ActivitySessionStartPage)));

  /// Rebuilds the whole page, as a refreshed list of open sessions does, and
  /// lets the frame after it draw.
  Future<void> rebuildPage(WidgetTester tester) async {
    tester
        .state<ActivitySessionStartState>(find.byType(ActivitySessionStartPage))
        .toggleInstructions();
    await tester.pump();
  }

  /// A sync carrying [type] events into the course: a member joining, or
  /// anything else.
  void syncIntoCourse({required String type}) => client.onSync.add(
    SyncUpdate(
      nextBatch: 'next',
      rooms: RoomsUpdate(
        join: {
          courseId: JoinedRoomUpdate(
            timeline: TimelineUpdate(
              events: [
                MatrixEvent(
                  type: type,
                  content: type == EventTypes.RoomMember
                      ? {'membership': 'join'}
                      : {'msgtype': 'm.text', 'body': 'hi'},
                  senderId: '@new:fakeServer.notExisting',
                  stateKey: type == EventTypes.RoomMember
                      ? '@new:fakeServer.notExisting'
                      : null,
                  eventId: '\$${type}_event',
                  originServerTs: DateTime.utc(2026, 12, 2),
                ),
              ],
            ),
          ),
        },
      ),
    ),
  );

  testWidgets('counts the course members once, however often the page '
      'rebuilds', (tester) async {
    final course = addCourse();
    await openStartPage(tester, twoSeatActivityId);

    expect(find.text(l10n(tester).playWithOthers), findsOneWidget);
    expect(course.reads, 1);

    for (var i = 0; i < 3; i++) {
      await rebuildPage(tester);
      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(find.text(l10n(tester).playWithOthers), findsOneWidget);
    }
    expect(course.reads, 1);
  });

  testWidgets('a count that fails offers the choice and is reported', (
    tester,
  ) async {
    // Read, the course's one member and the bot would fill two of the three
    // seats, and the page would show the too-few-members notice instead.
    final course = addCourse()..failure = const _MembersUnreadable();
    await openStartPage(tester, threeSeatActivityId);

    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(find.text(l10n(tester).start), findsOneWidget);
    expect(find.text(l10n(tester).activityNeedsOneMember), findsNothing);
    expect(
      ErrorHandler.reportedOnceKeysForTest,
      contains('available-participants:$courseId:_MembersUnreadable'),
    );

    await rebuildPage(tester);
    expect(find.text(l10n(tester).start), findsOneWidget);
    expect(course.reads, 1);
  });

  testWidgets('a member joining the course counts again, with no loading bar', (
    tester,
  ) async {
    final course = addCourse();
    await openStartPage(tester, threeSeatActivityId);
    expect(find.text(l10n(tester).activityNeedsOneMember), findsOneWidget);
    expect(course.reads, 1);

    // Anything but a member change leaves the count alone.
    syncIntoCourse(type: EventTypes.Message);
    await tester.pump();
    expect(course.reads, 1);

    course.members = 2;
    syncIntoCourse(type: EventTypes.RoomMember);
    await tester.pump();
    expect(find.byType(LinearProgressIndicator), findsNothing);
    await tester.pump();

    expect(course.reads, 2);
    expect(find.text(l10n(tester).activityNeedsOneMember), findsNothing);
    expect(find.text(l10n(tester).start), findsOneWidget);
  });

  testWidgets('a course the learner has not joined is counted once they join', (
    tester,
  ) async {
    // The server refuses the members of a course the learner hasn't joined.
    final course = addCourse(membership: Membership.invite);
    await openStartPage(tester, threeSeatActivityId);

    expect(course.reads, 0);
    expect(find.text(l10n(tester).start), findsOneWidget);
    expect(
      ErrorHandler.reportedOnceKeysForTest.where(
        (key) => key.startsWith('available-participants:'),
      ),
      isEmpty,
    );

    course.membership = Membership.join;
    syncIntoCourse(type: EventTypes.RoomMember);
    await tester.pump();
    await tester.pump();

    expect(course.reads, 1);
    expect(find.text(l10n(tester).activityNeedsOneMember), findsOneWidget);
  });

  testWidgets('Play with others shows the coursemates the count read', (
    tester,
  ) async {
    final course = addCourse()..members = coursemateIds.length;
    addMembers(course, coursemateIds);
    await openStartPage(tester, twoSeatActivityId);

    expect(course.reads, 1);
    expect(
      find.descendant(
        of: find.byType(CoursemateAvatarStack),
        matching: find.byType(Avatar),
      ),
      findsNWidgets(coursemateIds.length),
    );
  });

  testWidgets('a count that fails shows no coursemates on Play with others', (
    tester,
  ) async {
    // The members a sync listed are not the whole course, so showing them
    // would give a short count.
    final course = addCourse()..failure = const _MembersUnreadable();
    addMembers(course, coursemateIds);
    await openStartPage(tester, twoSeatActivityId);

    expect(find.text(l10n(tester).playWithOthers), findsOneWidget);
    expect(find.byType(CoursemateAvatarStack), findsNothing);
  });

  testWidgets(
    'Play with others keeps its icon when everyone else is an admin',
    (tester) async {
      final course = addCourse();
      addMembers(course, [adminId]);
      await openStartPage(tester, twoSeatActivityId);

      expect(course.reads, 1);
      expect(
        find.widgetWithIcon(ElevatedButton, Icons.group_outlined),
        findsOneWidget,
      );
      expect(find.byType(CoursemateAvatarStack), findsNothing);
    },
  );

  testWidgets('a Play with others label three lines long shows in full', (
    tester,
  ) async {
    // The test font is wide enough to need three lines at the default text
    // size, where the app's font needs them at twice it.
    tester.view
      ..physicalSize = const Size(320.0, 640.0)
      ..devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    addCourse();
    await openStartPage(tester, twoSeatActivityId);

    final label = l10n(tester).playWithOthers;
    final paragraph = tester.renderObject<RenderParagraph>(
      find.descendant(of: find.text(label), matching: find.byType(RichText)),
    );
    final lines = {
      for (final box in paragraph.getBoxesForSelection(
        TextSelection(baseOffset: 0, extentOffset: label.length),
      ))
        box.top,
    };
    expect(lines, hasLength(3));
    expect(paragraph.didExceedMaxLines, isFalse);
  });

  testWidgets('Android\'s Back leaves the Completed list, not the activity', (
    tester,
  ) async {
    addCourse();
    await openStartPage(tester, twoSeatActivityId);
    final session = tester.state<NotStartedSessionController>(
      find.byType(NotStartedSession),
    );
    session.goToViewPage();
    await tester.pump();

    expect(await tester.binding.handlePopRoute(), isTrue);
    expect(session.subPage, NotStartedSubPage.main);
  });
}

/// A course whose member reads the test counts, answering with [members]
/// joined members, none of them the bot, or throwing [failure].
class _CountedCourse extends Room {
  _CountedCourse(Client client, String id, Membership membership)
    : super(id: id, client: client, membership: membership) {
    setState(
      Event(
        type: EventTypes.RoomCreate,
        content: {'type': RoomCreationTypes.mSpace},
        stateKey: '',
        senderId: '@teacher:fakeServer.notExisting',
        eventId: '\$create',
        originServerTs: DateTime.utc(2026, 12, 1),
        room: this,
      ),
    );
  }

  int reads = 0;
  int members = 1;
  Object? failure;

  @override
  Future<List<User>> requestParticipants([
    List<Membership> membershipFilter = const [
      Membership.join,
      Membership.invite,
      Membership.knock,
    ],
    bool suppressWarning = false,
    bool? cache,
  ]) async {
    reads++;
    final failure = this.failure;
    if (failure != null) throw failure;
    return [
      for (var i = 0; i < members; i++)
        User(
          '@member$i:fakeServer.notExisting',
          membership: Membership.join.name,
          room: this,
        ),
    ];
  }
}

class _MembersUnreadable implements Exception {
  const _MembersUnreadable();
}

/// Skips `initMatrix()`: the page reads the client and the analytics service
/// back out of the tree, nothing else.
class _TestMatrixState extends MatrixState {
  final AnalyticsDataService _service = _FakeAnalyticsDataService();

  @override
  // ignore: must_call_super
  void initState() {}

  @override
  AnalyticsDataService get analyticsDataService => _service;
}

class _TestMatrix extends Matrix {
  const _TestMatrix({
    required super.clients,
    required super.store,
    required super.child,
  });

  @override
  MatrixState createState() => _TestMatrixState();
}

class _FakeAnalyticsDataService implements AnalyticsDataService {
  @override
  late final AnalyticsUpdateDispatcher updateDispatcher =
      AnalyticsUpdateDispatcher(this);

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}
