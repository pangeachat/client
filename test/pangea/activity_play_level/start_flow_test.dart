import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/activity_sessions/play_level.dart';
import 'package:fluffychat/features/protected_courses/protected_course_status_store.dart';
import 'package:fluffychat/features/protected_courses/protected_courses_extension.dart';
import 'package:fluffychat/features/protected_courses/protected_refusal.dart';
import 'package:fluffychat/routes/chat/activity_sessions/activity_session_button_widget.dart';
import 'package:fluffychat/routes/chat/activity_sessions/activity_session_start_page.dart';
import 'package:fluffychat/routes/chat/activity_sessions/not_started_session_controller.dart';
import 'package:fluffychat/routes/chat/discussions/discussion_join_cta.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';
import '../activity_session_launch_wait_test.dart' show seedActivityPlanState;
import '../launch_activity_session_harness.dart';
import 'start_page_harness.dart';

/// The start page's real actions with the play screen in front of them:
/// Play with Pangea Bot, Play with others and Start my own, driven by taps on
/// the real page, with the requests the app makes recorded.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final h = StartPageHarness();
  setUpAll(h.setUpAll);
  setUp(h.setUp);
  tearDown(h.tearDown);

  const easyRoom = '!easy:fakeServer.notExisting';
  const mediumRoom = '!medium:fakeServer.notExisting';

  Finder option(PlayLevel level, WidgetTester tester) =>
      find.widgetWithText(ElevatedButton, level.title(h.l10n(tester)));

  /// Taps the page's action [label] and lets the frames after it land.
  Future<void> tapAction(WidgetTester tester, String label) async {
    final finder = find.text(label);
    await tester.ensureVisible(finder);
    await tester.tap(finder);
    await h.settle(tester);
  }

  /// Picks [level] on the in-place choice; a tap goes straight on.
  Future<void> pickAndContinue(WidgetTester tester, PlayLevel level) async {
    expect(find.byType(PlayLevelChoices), findsOneWidget);
    await tester.ensureVisible(option(level, tester));
    await tester.tap(option(level, tester));
    await h.settle(tester);
  }

  /// Runs real async work (database and request futures finish only on the
  /// real clock) until [done], with frames in between.
  Future<void> until(WidgetTester tester, bool Function() done) async {
    for (var i = 0; i < 100 && !done(); i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  /// In the role picker: picks [role], confirms, and waits for the session to
  /// be created. Returns the createRoom request body.
  Future<Map<String, dynamic>> pickRoleAndConfirm(
    WidgetTester tester,
    String role,
  ) async {
    expect(h.launching, isTrue);
    await tester.runAsync(
      () =>
          seedActivityPlanState(h.client, LaunchActivitySessionHarness.roomId),
    );
    await tester.tap(find.text(role).first);
    await tester.pump();
    await tester.tap(find.text(h.l10n(tester).confirm));
    await until(tester, () => h.api.createRoomBody() != null);
    final body = h.api.createRoomBody();
    expect(body, isNotNull, reason: 'no session was created');
    return body!;
  }

  String playLevelOf(Map<String, dynamic> createRoomBody) {
    final plan = (createRoomBody['initial_state'] as List).firstWhere(
      (e) => (e as Map)['type'] == 'pangea.activity_plan',
    );
    return (plan as Map)['content']['play_level'] as String;
  }

  Future<void> leave(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    // The profile reads the sessions' members started carry 30 s timeouts.
    await tester.pump(const Duration(seconds: 31));
  }

  testWidgets('the open-session list shows each session\'s level', (
    tester,
  ) async {
    h.seedOpenSessions(twoSeatId, {
      easyRoom: StartPageHarness.openSession(twoSeatId, PlayLevel.easy),
      mediumRoom: StartPageHarness.openSession(twoSeatId, PlayLevel.medium),
    });
    await h.openStartPage(tester, twoSeatId);

    // One label per session tile.
    expect(find.text('Easy', skipOffstage: false), findsOneWidget);
    expect(find.text('Medium', skipOffstage: false), findsOneWidget);
    await leave(tester);
  });

  group('Play with others joins by choice', () {
    testWidgets('a Medium learner joins the Medium session, never the Easy '
        'one', (tester) async {
      h.seedOpenSessions(twoSeatId, {
        easyRoom: StartPageHarness.openSession(twoSeatId, PlayLevel.easy),
        mediumRoom: StartPageHarness.openSession(twoSeatId, PlayLevel.medium),
      });
      await h.openStartPage(tester, twoSeatId);

      await tapAction(tester, h.l10n(tester).playWithOthers);
      await pickAndContinue(tester, PlayLevel.medium);
      await until(tester, () => h.api.joinedRoomIds.isNotEmpty);

      expect(h.api.joinedRoomIds, [mediumRoom]);
      expect(h.api.createRoomBody(), isNull);
      await leave(tester);
    });

    testWidgets('an Easy learner joins the Easy session, never the Medium '
        'one', (tester) async {
      h.seedOpenSessions(twoSeatId, {
        mediumRoom: StartPageHarness.openSession(twoSeatId, PlayLevel.medium),
        easyRoom: StartPageHarness.openSession(twoSeatId, PlayLevel.easy),
      });
      await h.openStartPage(tester, twoSeatId);

      await tapAction(tester, h.l10n(tester).playWithOthers);
      await pickAndContinue(tester, PlayLevel.easy);
      await until(tester, () => h.api.joinedRoomIds.isNotEmpty);

      expect(h.api.joinedRoomIds, [easyRoom]);
      await leave(tester);
    });

    testWidgets('with no session of the same level, nothing is joined and a '
        'new session is created at the learner\'s level', (tester) async {
      h.seedOpenSessions(twoSeatId, {
        easyRoom: StartPageHarness.openSession(twoSeatId, PlayLevel.easy),
      });
      await h.openStartPage(tester, twoSeatId);

      await tapAction(tester, h.l10n(tester).playWithOthers);
      await pickAndContinue(tester, PlayLevel.medium);

      expect(h.api.joinedRoomIds, isEmpty);
      expect(h.launching, isTrue);
      final body = await pickRoleAndConfirm(tester, 'Waiter');
      expect(h.api.joinedRoomIds, isEmpty);
      expect(playLevelOf(body), 'medium');
      await leave(tester);
    });
  });

  // A Protected course that refuses sessions with other people says so
  // before the learner is asked how to play, once, and nothing starts.
  group('a course that refuses sessions with other people', () {
    const course = '!course:fakeServer.notExisting';

    void refuse(bool refused) => ProtectedCourseStatusStore.instance.debugSet(
      h.client.userID!,
      ProtectedCourseStatus.fromJson({
        'courses': [
          if (refused)
            {
              'room_id': course,
              'admin': false,
              'management': {
                'in_course': {
                  'other_courses': false,
                  'dms': true,
                  'calls': true,
                },
                'outside': {'other_courses': true, 'dms': true, 'calls': true},
              },
            },
        ],
      }),
    );

    tearDown(() => refuse(false));

    /// Opens the two-seat activity's start page in a course whose controls
    /// refuse sessions with other people, with an open session so "Start my
    /// own" is offered. Returns the course room, to remove afterwards.
    Future<Room> openInRefusingCourse(WidgetTester tester) async {
      final room = Room(
        id: course,
        client: h.client,
        membership: Membership.join,
      );
      h.client.rooms.add(room);
      // A course is a space.
      room.setState(
        Event(
          type: EventTypes.RoomCreate,
          content: {'type': RoomCreationTypes.mSpace},
          stateKey: '',
          senderId: '@teacher:fakeServer.notExisting',
          eventId: r'$create',
          originServerTs: DateTime.now(),
          room: room,
        ),
      );
      room.setState(
        Event(
          type: PangeaEventTypes.coursePlan,
          content: {'uuid': 'plan-course'},
          stateKey: '',
          senderId: '@teacher:fakeServer.notExisting',
          eventId: r'$plan',
          originServerTs: DateTime.now(),
          room: room,
        ),
      );
      refuse(true);
      h.seedOpenSessions(twoSeatId, {
        easyRoom: StartPageHarness.openSession(twoSeatId, PlayLevel.easy),
      });
      await h.openStartPage(tester, twoSeatId, parentId: course);
      return room;
    }

    String refusal(WidgetTester tester) => const ProtectedRefusal(
      'in_course.other_courses',
      controlBy: 'you',
    ).message(h.l10n(tester), viewer: h.client.userID);

    testWidgets('Start my own: the refusal is said once and the level is '
        'never asked', (tester) async {
      final room = await openInRefusingCourse(tester);
      final before = h.location;

      await tapAction(tester, h.l10n(tester).startOwn);

      expect(find.text(refusal(tester)), findsOneWidget);
      expect(find.byType(PlayLevelChoices), findsNothing);
      expect(h.location, before);
      expect(h.launching, isFalse);
      expect(h.api.joinedRoomIds, isEmpty);
      expect(h.api.createRoomBody(), isNull);
      h.client.rooms.remove(room);
      await leave(tester);
    });

    // The shared start refuses for any caller, not only the ones that ask a
    // level first.
    testWidgets('a start without the bot, called directly, starts nothing', (
      tester,
    ) async {
      final room = await openInRefusingCourse(tester);
      final before = h.location;

      tester
          .state<NotStartedSessionController>(find.byType(NotStartedSession))
          .startNewActivity();
      await h.settle(tester);

      expect(find.text(refusal(tester)), findsOneWidget);
      expect(h.location, before);
      expect(h.launching, isFalse);
      expect(h.api.createRoomBody(), isNull);
      h.client.rooms.remove(room);
      await leave(tester);
    });
  });

  group('the screen comes first', () {
    /// Each start action: its label and how the learner reaches it.
    final actions = <String, String Function(StartPageHarness, WidgetTester)>{
      'Play with Pangea Bot': (h, t) => h.l10n(t).playWithBot,
      'Play with others': (h, t) => h.l10n(t).playWithOthers,
      'Start my own': (h, t) => h.l10n(t).startOwn,
    };

    for (final entry in actions.entries) {
      testWidgets('${entry.key}: nothing is matched, joined, created or '
          'navigated before the pick, and going back changes '
          'nothing', (tester) async {
        // An open Easy session makes both the join list and "Start my own"
        // appear; the Medium learner must not be matched into it.
        h.seedOpenSessions(twoSeatId, {
          easyRoom: StartPageHarness.openSession(twoSeatId, PlayLevel.easy),
        });
        await h.openStartPage(tester, twoSeatId);
        final before = h.location;
        final requestsBefore = h.api.requests.length;

        await tapAction(tester, entry.value(h, tester));

        // The screen is up, and the action has done nothing yet.
        expect(find.byType(PlayLevelChoices), findsOneWidget);
        expect(h.location, before);
        expect(h.launching, isFalse);
        expect(h.api.joinedRoomIds, isEmpty);
        expect(h.api.createRoomBody(), isNull);
        expect(h.api.requests.length, requestsBefore);
        expect(PlayLevelIntent.peek(twoSeatId), PlayLevel.easy);

        // System back returns to the play tiles and cancels the start.
        await tester.binding.handlePopRoute();
        await h.settle(tester);
        expect(find.byType(PlayLevelChoices), findsNothing);
        expect(h.location, before);
        expect(h.launching, isFalse);
        expect(h.api.joinedRoomIds, isEmpty);
        expect(h.api.createRoomBody(), isNull);
        expect(h.api.requests.length, requestsBefore);
        expect(PlayLevelIntent.peek(twoSeatId), PlayLevel.easy);
        await leave(tester);
      });
    }

    // A step in, the page's top-left back goes back that step, as the level
    // choice's own back does; only the first step leaves the page.
    testWidgets('at the level choice the top-left back returns to the play '
        'tiles and leaves the page open', (tester) async {
      await h.openStartPage(tester, twoSeatId);
      final before = h.location;
      expect(find.byIcon(Icons.arrow_back), findsNothing);

      await tapAction(tester, h.l10n(tester).playWithOthers);
      expect(find.byType(PlayLevelChoices), findsOneWidget);

      await tester.tap(find.byIcon(Icons.arrow_back));
      await h.settle(tester);
      expect(find.byType(PlayLevelChoices), findsNothing);
      expect(find.text(h.l10n(tester).playWithOthers), findsOneWidget);
      expect(find.byType(ActivitySessionStartPage), findsOneWidget);
      expect(h.location, before);
      expect(h.launching, isFalse);
      expect(find.byIcon(Icons.arrow_back), findsNothing);
      await leave(tester);
    });

    testWidgets('the level choice takes exactly the play buttons\' place and '
        'the footer does not grow', (tester) async {
      await h.openStartPage(tester, twoSeatId);
      final playLabel = h.l10n(tester).playWithBot;
      Finder playTiles() => find
          .ancestor(
            of: find.text(playLabel),
            matching: find.byType(IntrinsicHeight),
          )
          .first;
      final footer = find.byType(ActivitySessionButtons);
      await tester.ensureVisible(find.text(playLabel));
      await h.settle(tester);
      final tilesBefore = tester.getRect(playTiles());
      final footerBefore = tester.getRect(footer);

      await tester.tap(find.text(playLabel));
      await h.settle(tester);

      expect(find.byType(PlayLevelChoices), findsOneWidget);
      final levels = tester.getRect(find.byType(PlayLevelChoices));
      expect(levels.topLeft, tilesBefore.topLeft);
      expect(levels.size, tilesBefore.size);
      expect(tester.getRect(footer), footerBefore);
      // One tile per level, side by side in that one row.
      final easy = tester.getRect(option(PlayLevel.easy, tester));
      final medium = tester.getRect(option(PlayLevel.medium, tester));
      expect(easy.top, medium.top);
      expect(easy.height, tilesBefore.height);

      await tester.binding.handlePopRoute();
      await h.settle(tester);
      await leave(tester);
    });

    for (final entry in {
      'Play with Pangea Bot': (StartPageHarness h, WidgetTester t) =>
          h.l10n(t).playWithBot,
      'Start my own': (StartPageHarness h, WidgetTester t) =>
          h.l10n(t).startOwn,
    }.entries) {
      testWidgets('${entry.key}: the picked level is the one written at '
          'launch', (tester) async {
        h.seedOpenSessions(twoSeatId, {
          easyRoom: StartPageHarness.openSession(twoSeatId, PlayLevel.easy),
        });
        await h.openStartPage(tester, twoSeatId);

        await tapAction(tester, entry.value(h, tester));
        await pickAndContinue(tester, PlayLevel.medium);

        expect(h.launching, isTrue);
        expect(PlayLevelIntent.peek(twoSeatId), PlayLevel.medium);
        // Starting your own, or with the bot, joins nothing.
        expect(h.api.joinedRoomIds, isEmpty);
        final body = await pickRoleAndConfirm(tester, 'Waiter');
        expect(playLevelOf(body), 'medium');
        await leave(tester);
      });
    }
  });

  group('no screen where there is no choice', () {
    testWidgets('a discussion shows no play screen and no play tiles', (
      tester,
    ) async {
      await h.openStartPage(tester, discussionId);

      expect(find.byType(DiscussionJoinCta), findsOneWidget);
      expect(find.text(h.l10n(tester).playWithOthers), findsNothing);
      expect(find.text(h.l10n(tester).playWithBot), findsNothing);
      expect(find.byType(PlayLevelChoices), findsNothing);
      await leave(tester);
    });
  });

  group('a 3+ seat roleplay asks too', () {
    testWidgets('Start shows the screen with Easy and Medium and never Hard, '
        'and the picked level is written at launch', (tester) async {
      await h.openStartPage(tester, threeSeatId);

      await tapAction(tester, h.l10n(tester).start);

      expect(find.byType(PlayLevelChoices), findsOneWidget);
      expect(option(PlayLevel.easy, tester), findsOneWidget);
      expect(option(PlayLevel.medium, tester), findsOneWidget);
      expect(find.text('Hard'), findsNothing);
      expect(h.launching, isFalse);

      await pickAndContinue(tester, PlayLevel.medium);
      expect(h.launching, isTrue);
      final body = await pickRoleAndConfirm(tester, 'A');
      expect(playLevelOf(body), 'medium');
      await leave(tester);
    });

    testWidgets('Join open session asks first and joins only a session of '
        'the same level', (tester) async {
      h.seedOpenSessions(threeSeatId, {
        easyRoom: StartPageHarness.openSession(threeSeatId, PlayLevel.easy),
        mediumRoom: StartPageHarness.openSession(threeSeatId, PlayLevel.medium),
      });
      await h.openStartPage(tester, threeSeatId);

      await tapAction(tester, h.l10n(tester).joinOpenSession);
      expect(find.byType(PlayLevelChoices), findsOneWidget);
      expect(h.api.joinedRoomIds, isEmpty);
      await pickAndContinue(tester, PlayLevel.medium);
      await until(tester, () => h.api.joinedRoomIds.isNotEmpty);

      expect(h.api.joinedRoomIds, [mediumRoom]);
      await leave(tester);
    });
  });
}
