import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';

import 'package:async/async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:matrix/matrix.dart' hide Result;

import 'package:fluffychat/features/activity_sessions/activity_plan_repo.dart';
import 'package:fluffychat/features/activity_sessions/activity_role_model.dart';
import 'package:fluffychat/features/activity_sessions/activity_session_constants.dart';
import 'package:fluffychat/features/activity_sessions/discovered_sessions_cache.dart';
import 'package:fluffychat/features/activity_sessions/play_level.dart';
import 'package:fluffychat/features/course_plans/courses/course_plan_event.dart';
import 'package:fluffychat/features/languages/language_model.dart';
import 'package:fluffychat/features/navigation/token_params/activity_token.dart';
import 'package:fluffychat/features/navigation/workspace_nav.dart';
import 'package:fluffychat/features/quests/models/learning_objective_model.dart';
import 'package:fluffychat/features/quests/models/quest_plan_model.dart';
import 'package:fluffychat/features/quests/repo/quest_repo.dart';
import 'package:fluffychat/routes/chat/activity_sessions/activity_session_button_widget.dart';
import 'package:fluffychat/routes/chat/activity_sessions/activity_session_start_page.dart';
import 'package:fluffychat/routes/chat/activity_sessions/not_started_session_controller.dart';
import 'package:fluffychat/routes/chat/activity_sessions/select_role_session_controller.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';
import 'package:fluffychat/routes/world/activity_detail_panel.dart';
import 'package:fluffychat/widgets/matrix.dart';
import '../activity_session_fixtures.dart';
import '../activity_session_launch_wait_test.dart' show seedActivityPlanState;
import '../courses/course_missions_fixtures.dart';
import '../fake_pangea_controller.dart';
import '../launch_activity_session_harness.dart';
import 'start_page_harness.dart';

/// What the start page waits for, and what it doesn't (client#10363): the
/// activity shows as soon as it is known, and the reads of its course and its
/// sessions run beside it. Each of those reads is held here in turn, to see
/// what the learner is shown and can do meanwhile.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final h = StartPageHarness();
  setUpAll(h.setUpAll);

  const courseId = '!course:fakeServer.notExisting';
  const otherCourseId = '!other:fakeServer.notExisting';
  const openRoom = '!open:fakeServer.notExisting';
  const savedRoom = '!saved:fakeServer.notExisting';
  const title = 'Order at a cafe';

  /// The read of the course's Can-Dos, which says whether the course lists the
  /// activity. Completes the course lookup of an activity opened from the map.
  late Completer<void> courseLookup;

  setUp(() async {
    await h.setUp();
    courseLookup = Completer<void>();
    QuestRepo.resetOutlineCacheForTest();
    QuestRepo.debugDisplayL1 = 'en';
    QuestRepo.debugBuildOutline = (questId, {courseRoomId}) async {
      await courseLookup.future;
      return Result.value(
        QuestOutline(
          quest: QuestPlan(
            id: questId,
            name: '',
            description: '',
            targetLanguage: 'es',
            sequence: const [
              QuestObjectiveStep(
                objective: LearningObjective(id: 'lo-1', objective: ''),
                wasMinted: false,
              ),
            ],
          ),
          groups: [
            QuestObjectiveGroup(
              objective: const LearningObjective(id: 'lo-1', objective: ''),
              activities: [
                for (final id in [twoSeatId, threeSeatId, discussionId])
                  QuestActivity(
                    activityId: id,
                    plan: twoRoleActivityPlan(activityId: id),
                  ),
              ],
            ),
          ],
        ),
      );
    };
  });
  tearDown(() async {
    QuestRepo.debugBuildOutline = null;
    QuestRepo.debugDisplayL1 = null;
    QuestRepo.resetOutlineCacheForTest();
    await h.tearDown();
  });

  /// A course the learner is in with a classmate, which lists every activity
  /// here and the sessions [sessionIds].
  Room addCourse(String id, {List<String> sessionIds = const []}) {
    final course = Room(id: id, client: h.client, membership: Membership.join);
    putState(course, EventTypes.RoomCreate, {'type': RoomCreationTypes.mSpace});
    putPowerLevels(course);
    putState(
      course,
      PangeaEventTypes.coursePlan,
      CoursePlanEvent(uuid: 'quest-$id', l2: 'es').toJson(),
    );
    putCopy(course, {'lo-1': []});
    for (final userId in [h.client.userID!, ana]) {
      course.setState(
        activitySessionStateEvent(
          course,
          type: EventTypes.RoomMember,
          stateKey: userId,
          senderId: userId,
          content: {'membership': 'join'},
        ),
      );
    }
    for (final sessionId in sessionIds) {
      course.setState(
        activitySessionStateEvent(
          course,
          type: EventTypes.SpaceChild,
          stateKey: sessionId,
          content: {
            'via': ['fakeServer.notExisting'],
          },
        ),
      );
    }
    h.client.rooms.add(course);
    return course;
  }

  /// A session of [activityId] the learner finished and saved. [plan] replaces
  /// the plan its room carries.
  void addSavedSession(String activityId, {Map<String, dynamic>? plan}) {
    final session = activitySessionRoom(
      h.client,
      roomId: savedRoom,
      activityId: activityId,
      roles: {
        'Waiter': ActivityRoleModel(
          id: 'Waiter',
          userId: h.client.userID!,
          role: 'Waiter',
          finishedAt: DateTime.utc(2026, 11),
          archivedAt: DateTime.utc(2026, 11),
        ),
      },
    );
    if (plan != null) putState(session, PangeaEventTypes.activityPlan, plan);
    h.client.rooms.add(session);
  }

  Map<String, dynamic> openJson() =>
      StartPageHarness.openSessionJson(twoSeatId, PlayLevel.easy);

  /// Real time, on which held answers and file reads arrive, and frames.
  Future<void> until(WidgetTester tester, bool Function() done) async {
    for (var i = 0; i < 100 && !done(); i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(done(), isTrue);
  }

  ActivitySessionStartState page(WidgetTester tester) =>
      tester.state(find.byType(ActivitySessionStartPage, skipOffstage: false));

  /// Everything but what a test holds arrives, so a wait still on screen is
  /// for that.
  Future<void> letReadsEnd(WidgetTester tester) async {
    for (var i = 0; i < 20; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(page(tester).planReadPending, isFalse);
  }

  Finder ctaLoading() => find.descendant(
    of: find.byType(ActivitySessionButtons),
    matching: find.byType(LinearProgressIndicator),
  );

  Finder label(String text) => shownText(text);

  Future<void> leave(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 31));
  }

  Map<String, dynamic> planOf(Map<String, dynamic> createRoomBody) =>
      (createRoomBody['initial_state'] as List).cast<Map>().firstWhere(
            (e) => e['type'] == PangeaEventTypes.activityPlan,
          )['content']
          as Map<String, dynamic>;

  /// Confirms the picked role and answers the plan the session was made with.
  Future<Map<String, dynamic>> confirmRole(WidgetTester tester) async {
    await tester.runAsync(
      () =>
          seedActivityPlanState(h.client, LaunchActivitySessionHarness.roomId),
    );
    await tester.tap(find.text(h.l10n(tester).confirm));
    await until(tester, () => h.api.createRoomBody() != null);
    return planOf(h.api.createRoomBody()!);
  }

  group('opened from the map, before its course is known', () {
    testWidgets('the activity shows with one way out, and a start waits, then '
        'belongs to that course', (tester) async {
      addCourse(courseId, sessionIds: [openRoom]);
      h.api.sessionPreviews = {openRoom: openJson()};
      await h.openStartPage(tester, twoSeatId, wide: true);
      await letReadsEnd(tester);
      final l10n = h.l10n(tester);
      final opened = page(tester);

      expect(label(title), findsWidgets);
      expect(label('Waiter'), findsWidgets);
      expect(ctaLoading(), findsOneWidget);
      expect(label(l10n.playWithOthers), findsNothing);
      expect(label(l10n.playWithBot), findsNothing);
      VoidCallback? startOwn() => tester
          .widget<TextButton>(
            find.widgetWithText(TextButton, l10n.startOwn, skipOffstage: false),
          )
          .onPressed;
      expect(startOwn(), isNull);
      await h.settle(tester);
      final buttons = tester.getRect(find.byType(ActivitySessionButtons));
      // One control to leave by, as on the loaded page (#7115).
      expect(
        find.byIcon(Icons.close).evaluate().length +
            find.byIcon(Icons.arrow_back).evaluate().length,
        1,
      );

      courseLookup.complete();
      await until(
        tester,
        () => label(l10n.playWithOthers).evaluate().isNotEmpty,
      );
      expect(page(tester), same(opened), reason: 'the page is not rebuilt');
      expect(startOwn(), isNotNull);
      expect(opened.widget.parentId, courseId);
      expect(ctaLoading(), findsNothing);
      await h.settle(tester);
      expect(tester.getRect(find.byType(ActivitySessionButtons)), buttons);

      await tester.tap(find.text(l10n.playWithOthers));
      await h.settle(tester);
      await tester.tap(find.widgetWithText(ElevatedButton, 'Medium'));
      await until(tester, () => h.launching);
      await h.settle(tester);
      await tester.tap(find.text('Waiter').first);
      await tester.pump();
      final sent = await confirmRole(tester);
      expect(sent[ActivitySessionConstants.sourceCourseId], courseId);
      await leave(tester);
    });

    testWidgets('a launch link opens the role screen, and Confirm waits', (
      tester,
    ) async {
      addCourse(courseId);
      h.api.sessionPreviews = {};
      await h.openStartPage(tester, twoSeatId, wide: true, launch: true);
      await letReadsEnd(tester);
      final l10n = h.l10n(tester);

      expect(find.byType(SelectRoleSession), findsOneWidget);
      expect(ctaLoading(), findsOneWidget);
      expect(label(l10n.confirm), findsNothing);
      // The role itself can be picked meanwhile.
      await tester.tap(find.text('Waiter').first);
      await tester.pump();
      expect(page(tester).pickedRoleNotifier.value, 'Waiter');
      await h.settle(tester);
      final buttons = tester.getRect(find.byType(ActivitySessionButtons));
      final bar = tester.getCenter(ctaLoading());
      // Where Confirm will be starts nothing yet, and the wait has a name.
      await tester.tapAt(bar);
      await tester.pump();
      expect(find.bySemanticsLabel(l10n.loadingPleaseWait), findsOneWidget);
      expect(find.bySemanticsLabel(l10n.confirm), findsNothing);

      courseLookup.complete();
      await until(tester, () => label(l10n.confirm).evaluate().isNotEmpty);
      await h.settle(tester);
      expect(tester.getRect(find.byType(ActivitySessionButtons)), buttons);
      expect(tester.getCenter(label(l10n.confirm)).dy, bar.dy);
      expect(page(tester).pickedRoleNotifier.value, 'Waiter');
      expect(find.byType(SelectRoleSession), findsOneWidget);
      final sent = await confirmRole(tester);
      expect(sent[ActivitySessionConstants.sourceCourseId], courseId);
      await leave(tester);
    });

    for (final (id, scale, saved) in [
      (twoSeatId, 1.0, true),
      (threeSeatId, 2.0, false),
      // The button's label wraps.
      (discussionId, 3.0, false),
    ]) {
      testWidgets('the buttons of $id arrive in the space held for them', (
        tester,
      ) async {
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        addCourse(courseId);
        h.api.sessionPreviews = {};
        if (saved) {
          MatrixState.pangeaController = FakePangeaController(
            client: h.client,
            userL2: LanguageModel(langCode: 'es', displayName: 'Spanish'),
          );
          addSavedSession(id);
          h.api.roomPreviews = {savedRoom: openJson()};
        }
        await h.openStartPage(tester, id, wide: true);
        await letReadsEnd(tester);
        await h.settle(tester);
        final l10n = h.l10n(tester);
        final buttons = tester.getRect(find.byType(ActivitySessionButtons));
        expect(ctaLoading(), findsOneWidget);

        courseLookup.complete();
        await until(tester, () => ctaLoading().evaluate().isEmpty);
        await h.settle(tester);
        if (saved) expect(label(l10n.mapFilterCompleted), findsOneWidget);
        expect(tester.getRect(find.byType(ActivitySessionButtons)), buttons);
        await leave(tester);
      });
    }

    testWidgets('a course lookup that fails leaves a start of no course', (
      tester,
    ) async {
      addCourse(courseId);
      h.api.sessionPreviews = {};
      QuestRepo.debugBuildOutline = (questId, {courseRoomId}) async {
        await courseLookup.future;
        return Result.error('boom');
      };
      await h.openStartPage(tester, twoSeatId, wide: true);
      await letReadsEnd(tester);
      final l10n = h.l10n(tester);
      expect(ctaLoading(), findsOneWidget);

      courseLookup.complete();
      await until(
        tester,
        () => label(l10n.playWithOthers).evaluate().isNotEmpty,
      );
      expect(page(tester).widget.parentId, isNull);
      await leave(tester);
    });

    testWidgets('a discussion doesn\'t go into another course\'s room', (
      tester,
    ) async {
      addCourse(courseId);
      h.api.sessionPreviews = {};
      h.client.rooms.add(
        discussionRoom(
          h.client,
          activityId: discussionId,
          courseId: otherCourseId,
          seats: [discussionSeat(h.client.userID!)],
        ),
      );
      final before = WorkspaceNav.openActivity(Uri.parse('/'), discussionId);
      await h.openStartPage(tester, discussionId, wide: true);
      await letReadsEnd(tester);

      expect(ctaLoading(), findsOneWidget);
      expect(h.location.toString(), before);

      courseLookup.complete();
      await until(tester, () => !page(tester).widget.parentPending);
      await h.settle(tester);
      expect(h.location.toString(), before);
      await leave(tester);
    });
  });

  /// Runs [body] with the activity's read held until the completer it is
  /// given completes.
  Future<void> withPlanHeld(
    String activityId,
    Future<void> Function(Completer<void> planArrives) body,
  ) {
    MatrixState.pangeaController = FakePangeaController(
      client: h.client,
      accessToken: 'test-token',
      userL2: LanguageModel(langCode: 'es', displayName: 'Spanish'),
    );
    final planArrives = Completer<void>();
    return http.runWithClient(
      () => body(planArrives),
      () => MockClient((request) async {
        await planArrives.future;
        final plan = {
          'plan': StartPageHarness.planJson(activityId, 'Roleplay', [
            'Waiter',
            'Customer',
          ]),
          'l1': 'en',
          'version_id': 'v1',
        };
        // A session's room asks for its plan in a batch, the page by itself.
        return http.Response(
          jsonEncode(
            request.url.path.endsWith('/batch')
                ? {
                    'activities': {activityId: plan},
                  }
                : plan,
          ),
          200,
          headers: {'content-type': 'application/json'},
        );
      }),
    );
  }

  testWidgets('on a phone, another pin tapped under the page opens a page of '
      'its own, with nothing of the last activity', (tester) async {
    addCourse(courseId);
    addSavedSession(twoSeatId);
    courseLookup.complete();
    final savedArrive = Completer<void>();
    h.api
      ..sessionPreviews = {}
      ..roomPreviews = {savedRoom: openJson()}
      ..roomPreviewsHeldUntil = savedArrive.future;
    MatrixState.pangeaController = FakePangeaController(
      client: h.client,
      userL2: LanguageModel(langCode: 'es', displayName: 'Spanish'),
    );
    final opened = ValueNotifier(twoSeatId);
    addTearDown(opened.dispose);
    await h.openStartPage(
      tester,
      twoSeatId,
      wrap: (_) => ValueListenableBuilder(
        valueListenable: opened,
        builder: (context, id, _) => LeftPanelActivityDetailsSubpage(
          param: ActivityTokenParam(activityId: id),
        ),
      ),
    );
    NotStartedSessionController notStarted() =>
        tester.state(find.byType(NotStartedSession));
    await until(tester, () => notStarted().otherCompletedLoading);
    notStarted().goToViewPage();
    await tester.pump();

    opened.value = threeSeatId;
    await letReadsEnd(tester);
    savedArrive.complete();
    await letReadsEnd(tester);
    expect(page(tester).activity?.activityId, threeSeatId);
    expect(notStarted().subPage, NotStartedSubPage.main);
    expect(notStarted().otherCompletedLoading, isFalse);
    expect(notStarted().otherCompletedSessions, isEmpty);
    expect(notStarted().hasCompletedSessions, isFalse);
    await leave(tester);
  });

  testWidgets('a session can\'t be made while the activity\'s pictures have '
      'no address yet', (tester) async {
    // On the device already, so the page is up before its read ends.
    await h.openStartPage(tester, twoSeatId, launch: true);
    final confirm = h.l10n(tester).confirm;
    expect(page(tester).planReadPending, isTrue);
    expect(page(tester).widget.parentPending, isFalse);
    expect(label(confirm), findsNothing);
    expect(ctaLoading(), findsOneWidget);

    await letReadsEnd(tester);
    expect(label(confirm), findsOneWidget);
    await leave(tester);
  });

  testWidgets('a full session\'s way back waits for the course it leads to', (
    tester,
  ) async {
    final json = openJson();
    (json['pangea.activity_roles']
        as Map)['default']['content']['roles']['Customer'] = {
      'id': 'Customer',
      'user_id': '@ben:x',
      'role': 'Customer',
    };
    (json['membership_summary'] as Map)['@ben:x'] = 'join';
    h.api.roomPreviews = {openRoom: json};
    final pending = ValueNotifier(true);
    addTearDown(pending.dispose);
    await h.openStartPage(
      tester,
      twoSeatId,
      wrap: (_) => ValueListenableBuilder(
        valueListenable: pending,
        builder: (context, pending, _) => ActivitySessionStartPage(
          activityId: twoSeatId,
          parentId: null,
          parentPending: pending,
          roomId: openRoom,
        ),
      ),
    );
    final l10n = h.l10n(tester);
    await letReadsEnd(tester);
    expect(label(l10n.sessionFull), findsOneWidget);
    expect(ctaLoading(), findsOneWidget);
    expect(label(l10n.returnHome), findsNothing);

    pending.value = false;
    await tester.pump();
    expect(label(l10n.returnHome), findsOneWidget);
    await leave(tester);
  });

  for (final (version, known) in [('v1', true), ('v2', false)]) {
    testWidgets('a session the learner is in, on version $version, '
        '${known ? 'starts from' : 'does not start from another version\'s'} '
        'copy on the device', (tester) async {
      // Only v1 of the activity is on the device.
      MatrixState.pangeaController = FakePangeaController(
        client: h.client,
        accessToken: 'test-token',
      );
      await tester.runAsync(
        () => http.runWithClient(
          () => ActivityPlanRepo.instance.lookup(twoSeatId, version: 'v1'),
          () => MockClient(
            (request) async => http.Response(
              jsonEncode({
                'plan': StartPageHarness.planJson(twoSeatId, 'Roleplay', [
                  'Waiter',
                  'Customer',
                ]),
                'l1': 'en',
                'version_id': 'v1',
              }),
              200,
              headers: {'content-type': 'application/json'},
            ),
          ),
        ),
      );
      final session = activitySessionRoom(
        h.client,
        roomId: openRoom,
        activityId: twoSeatId,
      );
      putState(session, PangeaEventTypes.activityPlan, {
        'activity_id': twoSeatId,
        'version_id': version,
      });
      h.client.rooms.add(session);
      late bool loadingAtFirst;
      await http.runWithClient(
        () => h.openStartPage(
          tester,
          twoSeatId,
          wrap: (_) => const ActivitySessionStartPage(
            activityId: twoSeatId,
            parentId: null,
            roomId: openRoom,
          ),
          onFirstFrame: () => loadingAtFirst = page(tester).loading,
        ),
        () => MockClient((request) async {
          final plan = {
            'plan': StartPageHarness.planJson(twoSeatId, 'Roleplay', [
              'Waiter',
              'Customer',
            ]),
            'l1': 'en',
            'version_id': version,
          };
          return http.Response(
            jsonEncode(
              request.url.path.endsWith('/batch')
                  ? {
                      'activities': {twoSeatId: plan},
                    }
                  : plan,
            ),
            200,
            headers: {'content-type': 'application/json'},
          );
        }),
      );
      expect(loadingAtFirst, !known);
      await leave(tester);
    });
  }

  group('the sessions are read beside the activity', () {
    testWidgets('they are asked for before the activity arrives, and never '
        'hold it back', (tester) async {
      const newId = 'not-on-this-device';
      addCourse(courseId);
      final sessionsArrive = Completer<void>();
      h.api
        ..sessionPreviews = {}
        ..sessionPreviewsHeldUntil = sessionsArrive.future;
      await withPlanHeld(
        newId,
        (planArrives) => h.openStartPage(
          tester,
          newId,
          parentId: courseId,
          whileOpening: () async {
            expect(page(tester).loading, isTrue);
            expect(h.api.sessionPreviewReads, 1);
            planArrives.complete();
          },
        ),
      );

      expect(label(title), findsWidgets);
      expect(ctaLoading(), findsOneWidget);
      sessionsArrive.complete();
      await until(tester, () => ctaLoading().evaluate().isEmpty);
      expect(h.api.sessionPreviewReads, 1);
      await leave(tester);
    });

    testWidgets('an activity on the device shows in the first frame', (
      tester,
    ) async {
      await h.openStartPage(
        tester,
        twoSeatId,
        onFirstFrame: () {
          expect(page(tester).loading, isFalse);
          expect(label(title), findsWidgets);
        },
      );
      await leave(tester);
    });

    testWidgets('the course\'s sessions show before the learner\'s saved ones '
        'from elsewhere, and Completed is there from the start', (
      tester,
    ) async {
      MatrixState.pangeaController = FakePangeaController(
        client: h.client,
        userL2: LanguageModel(langCode: 'es', displayName: 'Spanish'),
      );
      addCourse(courseId, sessionIds: [openRoom]);
      addSavedSession(twoSeatId);
      final savedArrive = Completer<void>();
      h.api
        ..sessionPreviews = {openRoom: openJson()}
        ..roomPreviews = {savedRoom: openJson()}
        ..roomPreviewsHeldUntil = savedArrive.future;
      await h.openStartPage(tester, twoSeatId, parentId: courseId);
      final l10n = h.l10n(tester);
      await until(
        tester,
        () => label(l10n.playWithOthers).evaluate().isNotEmpty,
      );

      expect(label('Easy'), findsOneWidget, reason: 'the open session');
      expect(label(l10n.mapFilterCompleted), findsOneWidget);
      final notStarted = tester.state<NotStartedSessionController>(
        find.byType(NotStartedSession),
      );
      expect(notStarted.otherCompletedLoading, isTrue);
      expect(h.api.roomPreviewReads, [
        [savedRoom],
      ]);

      savedArrive.complete();
      await until(tester, () => !notStarted.otherCompletedLoading);
      expect(notStarted.otherCompletedSessions.keys, [savedRoom]);

      // Play with others reads the sessions again, not the saved ones.
      final reads = h.api.sessionPreviewReads;
      await tester.runAsync(page(tester).refreshSummaries);
      expect(h.api.sessionPreviewReads, reads + 1);
      expect(h.api.roomPreviewReads, hasLength(1));
      await tester.pump();
      expect(notStarted.otherCompletedSessions.keys, [savedRoom]);
      await leave(tester);
    });

    // Which language a session filed under none is in, only its plan says.
    testWidgets('a saved session known to be in the learner\'s language only '
        'once the activity arrives is still listed', (tester) async {
      const newId = 'saved-not-on-this-device';
      addCourse(courseId);
      addSavedSession(newId, plan: {'activity_id': newId});
      h.api
        ..sessionPreviews = {}
        ..roomPreviews = {savedRoom: openJson()};
      await withPlanHeld(
        newId,
        (planArrives) => h.openStartPage(
          tester,
          newId,
          parentId: courseId,
          whileOpening: () async {
            expect(h.api.sessionPreviewReads, 1);
            expect(h.api.roomPreviewReads, isEmpty);
            planArrives.complete();
          },
        ),
      );
      final notStarted = tester.state<NotStartedSessionController>(
        find.byType(NotStartedSession),
      );
      await until(tester, () => notStarted.otherCompletedSessions.isNotEmpty);
      expect(notStarted.otherCompletedSessions.keys, [savedRoom]);
      await leave(tester);
    });

    testWidgets('this course\'s finished session is never listed as another '
        'course\'s, though the map\'s read leaves it out', (tester) async {
      MatrixState.pangeaController = FakePangeaController(
        client: h.client,
        userL2: LanguageModel(langCode: 'es', displayName: 'Spanish'),
      );
      addCourse(courseId, sessionIds: [openRoom, savedRoom]);
      addSavedSession(twoSeatId);
      h.seedOpenSessions(twoSeatId, {
        openRoom: StartPageHarness.openSession(twoSeatId, PlayLevel.easy),
      });
      final sessionsArrive = Completer<void>();
      h.api
        ..sessionPreviews = {openRoom: openJson(), savedRoom: openJson()}
        ..sessionPreviewsHeldUntil = sessionsArrive.future
        ..roomPreviews = {savedRoom: openJson()};
      await h.openStartPage(tester, twoSeatId, parentId: courseId);
      await letReadsEnd(tester);
      final notStarted = tester.state<NotStartedSessionController>(
        find.byType(NotStartedSession),
      );
      expect(notStarted.otherCompletedSessions, isEmpty);

      sessionsArrive.complete();
      await letReadsEnd(tester);
      expect(notStarted.otherCompletedSessions, isEmpty);
      expect(h.api.roomPreviewReads, isEmpty);
      await leave(tester);
    });

    testWidgets('a page put in a course\'s scope lists that course\'s '
        'sessions, not the ones it had', (tester) async {
      addCourse(courseId);
      addCourse(otherCourseId, sessionIds: [openRoom]);
      h.api.sessionPreviews = {openRoom: openJson()};
      final scoped = ValueNotifier(false);
      addTearDown(scoped.dispose);
      await h.openStartPage(
        tester,
        twoSeatId,
        wrap: (_) => ValueListenableBuilder(
          valueListenable: scoped,
          builder: (context, scoped, _) => ActivitySessionStartPage(
            activityId: twoSeatId,
            parentId: courseId,
            scopeSessionsToCourse: scoped,
          ),
        ),
      );
      await until(tester, () => label('Easy').evaluate().isNotEmpty);
      final reads = h.api.sessionPreviewReads;

      scoped.value = true;
      await tester.pump();
      expect(label('Easy'), findsNothing);
      await until(tester, () => h.api.sessionPreviewReads == reads + 1);
      await h.settle(tester);
      expect(label('Easy'), findsNothing);
      await leave(tester);
    });
  });

  testWidgets('a session the map knows is closed says so while it is read', (
    tester,
  ) async {
    final readArrives = Completer<void>();
    h.api
      ..roomPreviews = {openRoom: openJson()}
      ..roomPreviewsHeldUntil = readArrives.future;
    h.seedOpenSessions(twoSeatId, {
      openRoom: StartPageHarness.openSession(
        twoSeatId,
        PlayLevel.easy,
        closed: true,
      ),
    });
    await h.openStartPage(tester, twoSeatId, roomId: openRoom);
    expect(page(tester).awaitingLinkedSession, isTrue);
    expect(label(h.l10n(tester).sessionClosedToNewPlayers), findsOneWidget);
    readArrives.complete();
    await leave(tester);
  });

  testWidgets('a session the learner isn\'t in offers no role until its seats '
      'are known, and never a taken one', (tester) async {
    final seatsArrive = Completer<void>();
    h.api
      ..roomPreviews = {openRoom: openJson()}
      ..roomPreviewsHeldUntil = seatsArrive.future;
    // What the map found says nothing of this session.
    DiscoveredSessionsCache.instance.updateActivity(twoSeatId, {});
    await h.openStartPage(
      tester,
      twoSeatId,
      wrap: (_) => const ActivitySessionStartPage(
        activityId: twoSeatId,
        parentId: null,
        roomId: openRoom,
      ),
      // The copy on the device may be another version, whose roles differ.
      onFirstFrame: () => expect(page(tester).loading, isTrue),
    );
    final l10n = h.l10n(tester);
    final roles = tester.state<SelectRoleSessionController>(
      find.byType(SelectRoleSession),
    );

    expect(label('Waiter'), findsWidgets);
    expect(roles.canSelectRole('Waiter'), isFalse);
    expect(roles.canSelectRole('Customer'), isFalse);
    expect(roles.roleCardOpacity, lessThan(1), reason: 'not shown as open');
    expect(label(l10n.chooseRoleToParticipate), findsNothing);
    expect(label(l10n.confirm), findsNothing);
    expect(ctaLoading(), findsOneWidget);
    await h.settle(tester);
    final buttons = tester.getRect(find.byType(ActivitySessionButtons));

    seatsArrive.complete();
    await until(tester, () => label(l10n.confirm).evaluate().isNotEmpty);
    expect(roles.canSelectRole('Waiter'), isFalse, reason: 'taken');
    expect(roles.canSelectRole('Customer'), isTrue);
    expect(roles.roleCardOpacity, 1);
    expect(label(l10n.chooseRoleToParticipate), findsOneWidget);
    await h.settle(tester);
    expect(tester.getRect(find.byType(ActivitySessionButtons)), buttons);
    await leave(tester);
  });
}
