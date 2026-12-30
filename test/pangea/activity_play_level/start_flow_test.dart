import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/activity_sessions/activity_media_block.dart';
import 'package:fluffychat/features/activity_sessions/activity_role_model.dart';
import 'package:fluffychat/features/activity_sessions/play_level.dart';
import 'package:fluffychat/features/activity_sessions/play_with_bot_intent.dart';
import 'package:fluffychat/features/navigation/workspace_nav.dart';
import 'package:fluffychat/features/protected_courses/protected_course_status_store.dart';
import 'package:fluffychat/features/protected_courses/protected_courses_extension.dart';
import 'package:fluffychat/features/protected_courses/protected_refusal.dart';
import 'package:fluffychat/routes/chat/activity_sessions/activity_session_button_widget.dart';
import 'package:fluffychat/routes/chat/activity_sessions/activity_session_start_page.dart';
import 'package:fluffychat/routes/chat/activity_sessions/activity_video_close_button.dart';
import 'package:fluffychat/routes/chat/activity_sessions/not_started_session_controller.dart';
import 'package:fluffychat/routes/chat/activity_sessions/select_role_session_controller.dart';
import 'package:fluffychat/routes/chat/discussions/discussion_join_cta.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';
import 'package:fluffychat/widgets/url_image_widget.dart';
import '../activity_session_fixtures.dart';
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

  const courseId = '!course:fakeServer.notExisting';

  /// A course the learner is in with a classmate, whose sessions are
  /// [sessionIds]. The test removes it once it is done with it.
  Room addCourse({List<String> sessionIds = const []}) {
    final room = Room(
      id: courseId,
      client: h.client,
      membership: Membership.join,
    );
    h.client.rooms.add(room);
    final states = <(String, String, Map<String, Object?>)>[
      // A course is a space.
      (EventTypes.RoomCreate, '', {'type': RoomCreationTypes.mSpace}),
      (PangeaEventTypes.coursePlan, '', {'uuid': 'plan-course'}),
      for (final id in [h.client.userID!, ana])
        (EventTypes.RoomMember, id, {'membership': 'join'}),
      for (final id in sessionIds)
        (
          EventTypes.SpaceChild,
          id,
          {
            'via': ['fakeServer.notExisting'],
          },
        ),
    ];
    for (final (i, (type, stateKey, content)) in states.indexed) {
      room.setState(
        Event(
          type: type,
          content: content,
          stateKey: stateKey,
          senderId: '@teacher:fakeServer.notExisting',
          eventId: '\$course$i',
          originServerTs: DateTime.now(),
          room: room,
        ),
      );
    }
    return room;
  }

  // A learner's feedback never changes an activity (client#9828), so the
  // start page no longer offers the form that rewrote it.
  testWidgets('the start page offers no activity feedback form', (
    tester,
  ) async {
    await h.openStartPage(tester, twoSeatId);

    expect(find.text('Order at a cafe', skipOffstage: false), findsWidgets);
    expect(find.byIcon(Icons.flag_outlined, skipOffstage: false), findsNothing);
    expect(
      find.byTooltip(h.l10n(tester).feedbackButton, skipOffstage: false),
      findsNothing,
    );
    await leave(tester);
  });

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
    void refuse(bool refused) => ProtectedCourseStatusStore.instance.debugSet(
      h.client.userID!,
      ProtectedCourseStatus.fromJson({
        'courses': [
          if (refused)
            {
              'room_id': courseId,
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
      final room = addCourse();
      refuse(true);
      h.seedOpenSessions(twoSeatId, {
        easyRoom: StartPageHarness.openSession(twoSeatId, PlayLevel.easy),
      });
      await h.openStartPage(tester, twoSeatId, parentId: courseId);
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

    testWidgets('with three seats on a phone, the level choice takes exactly '
        'the Start button\'s place', (tester) async {
      await h.openStartPage(tester, threeSeatId);
      final start = h.l10n(tester).start;
      await tester.ensureVisible(find.text(start));
      await h.settle(tester);
      final button = tester.getRect(find.byType(ActivitySessionCTAButton));

      await tapAction(tester, start);

      expect(tester.getRect(find.byType(PlayLevelChoices)), button);
      await leave(tester);
    });

    // One button is too short for a level's two lines at the wide tiles'
    // padding, and on a phone once the text is enlarged: the second line was
    // squeezed out (#10120).
    for (final (screen, wide, textScale) in [
      ('a wide screen', true, 1.0),
      ('a phone with larger text', false, 1.3),
      ('a phone with very large text', false, 2.2),
    ]) {
      testWidgets('with three seats on $screen, each level shows its line in '
          'full', (tester) async {
        tester.platformDispatcher.textScaleFactorTestValue = textScale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await h.openStartPage(tester, threeSeatId, wide: wide);
        final l10n = h.l10n(tester);
        await tapAction(tester, l10n.start);

        // Three seats offer no call (Hard).
        for (final level in [PlayLevel.easy, PlayLevel.medium]) {
          final line = tester.renderObject<RenderParagraph>(
            find.descendant(
              of: option(level, tester),
              matching: find.text(level.tileLine(l10n)),
            ),
          );
          expect(
            line.size.height,
            line.getMaxIntrinsicHeight(line.size.width),
            reason: level.title(l10n),
          );
        }
        await leave(tester);
      });
    }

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
        // What the role screen says a goal pays, before there is a session.
        expect(
          tester
              .state<ActivitySessionStartState>(
                find.byType(ActivitySessionStartPage),
              )
              .goalXp,
          100,
        );
        // Starting your own, or with the bot, joins nothing.
        expect(h.api.joinedRoomIds, isEmpty);
        final body = await pickRoleAndConfirm(tester, 'Waiter');
        expect(playLevelOf(body), 'medium');
        await leave(tester);
      });
    }
  });

  // The play choice used to come back, live, while the app looked for a
  // session to join: it flashed up after every pick, and a second tap landed
  // on it (#10120).
  group('after the pick, the level tiles stay until the next screen', () {
    final easy = find.widgetWithText(ElevatedButton, 'Easy');

    /// Runs frames, with the real work between them, until the role screen
    /// opens. The level tiles are up in each, so nothing else shows on the way.
    Future<void> watchUntilRoleScreen(WidgetTester tester) async {
      var frames = 0;
      var emptied = false;
      tester.binding.addPersistentFrameCallback((_) {
        final page = find.byType(ActivitySessionStartPage).evaluate();
        if (page.isEmpty) return;
        final state = (page.single as StatefulElement).state;
        emptied |= (state as ActivitySessionStartState).loading;
      });
      while (find.byType(SelectRoleSession).evaluate().isEmpty) {
        expect(
          find.byType(PlayLevelChoices),
          findsOneWidget,
          reason: 'frame $frames after the pick',
        );
        expect(++frames, lessThan(300), reason: 'the role screen never opened');
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 1)),
        );
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(emptied, isFalse, reason: 'the page emptied on the way');
    }

    /// Time on the real clock, where the plan reads run, and a frame after.
    Future<void> letReadsEnd(WidgetTester tester) async {
      for (var i = 0; i < 30; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump(const Duration(milliseconds: 16));
      }
    }

    /// Each way to start: its button, its activity, and whether a session at
    /// the picked level is waiting.
    final starts = [
      ('Play with Pangea Bot', twoSeatId, false),
      ('Play with others', twoSeatId, false),
      ('Play with others', twoSeatId, true),
      ('Start my own', twoSeatId, true),
      ('Start', threeSeatId, false),
      ('Join open session', threeSeatId, true),
    ];
    for (final (label, activityId, waiting) in starts) {
      for (final wide in [false, true]) {
        testWidgets('$label in the $activityId, '
            '${waiting ? 'a' : 'no'} session waiting, on a '
            '${wide ? 'wide screen' : 'phone'}', (tester) async {
          if (waiting) {
            h.seedOpenSessions(activityId, {
              easyRoom: StartPageHarness.openSession(
                activityId,
                PlayLevel.easy,
              ),
            });
          }
          await h.openStartPage(tester, activityId, wide: wide);
          final page = tester.state(find.byType(ActivitySessionStartPage));
          await tapAction(tester, label);

          await tester.ensureVisible(easy);
          await tester.tap(easy);
          await watchUntilRoleScreen(tester);
          // The session's plan is read again, and here that read fails.
          await letReadsEnd(tester);
          expect(find.text('Choose a role to participate!'), findsOneWidget);
          // The same page: the panel isn't rebuilt around it, which blanks it.
          expect(
            tester.state(find.byType(ActivitySessionStartPage)),
            same(page),
          );
          await leave(tester);
        });
      }
    }

    testWidgets('a session on another version of the activity waits for that '
        'version', (tester) async {
      h.api.sessionVersion = 'v2';
      h.seedOpenSessions(threeSeatId, {
        easyRoom: StartPageHarness.openSession(threeSeatId, PlayLevel.easy),
      });
      await h.openStartPage(tester, threeSeatId);
      final page = tester.state<ActivitySessionStartState>(
        find.byType(ActivitySessionStartPage),
      );
      await tapAction(tester, 'Join open session');
      await tester.tap(easy);
      for (var i = 0; i < 300 && page.widget.roomId == null; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 1)),
        );
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(page.widget.roomId, easyRoom);
      expect(page.loading, isTrue);

      // Back to the activity before that read ends: its failure isn't the
      // activity's.
      h.router!.go(WorkspaceNav.openActivity(Uri.parse('/'), threeSeatId));
      await tester.pump();
      await letReadsEnd(tester);
      expect(page.mounted, isTrue);
      expect(page.error, isNull);
      expect(page.loading, isFalse);
      await leave(tester);
    });

    testWidgets('leaving with the level question open throws nothing', (
      tester,
    ) async {
      await h.openStartPage(tester, twoSeatId);
      await tapAction(tester, 'Play with others');
      expect(find.byType(PlayLevelChoices), findsOneWidget);

      h.router!.go(
        WorkspaceNav.openActivity(Uri.parse('/'), twoSeatId, launch: true),
      );
      await tester.pump();
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.byType(SelectRoleSession), findsOneWidget);
      // The level question's back is gone with it: the back now showing is
      // the role step's own, which returns to the activity's page (#10149).
      final page = tester.state<ActivitySessionStartState>(
        find.byType(ActivitySessionStartPage),
      );
      expect(page.stepBack.value, isNotNull);
      page.stepBack.value!();
      await h.settle(tester);
      expect(tester.takeException(), isNull);
      expect(h.launching, isFalse);
      await leave(tester);
    });

    testWidgets('a second tap neither starts again nor lands on another '
        'choice', (tester) async {
      await h.openStartPage(tester, twoSeatId);
      await tapAction(tester, h.l10n(tester).playWithOthers);
      await tester.ensureVisible(easy);
      // Play with Pangea Bot sits under Easy.
      final at = tester.getCenter(easy);

      await tester.tapAt(at);
      await tester.pump(const Duration(milliseconds: 16));
      await tester.tapAt(at);
      await watchUntilRoleScreen(tester);

      expect(h.launching, isTrue);
      expect(PlayWithBotIntent.isPending(twoSeatId), isFalse);
      await leave(tester);
    });

    testWidgets('the level tapped first is marked, and none takes another '
        'tap', (tester) async {
      final semantics = tester.ensureSemantics();
      await h.openStartPage(tester, twoSeatId);
      await tapAction(tester, h.l10n(tester).playWithOthers);
      await tester.ensureVisible(easy);

      // Both land before the next frame.
      await tester.tap(easy);
      await tester.tap(find.widgetWithText(ElevatedButton, 'Hard'));
      await tester.pump(const Duration(milliseconds: 16));

      for (final name in ['Easy', 'Medium', 'Hard']) {
        expect(
          tester.getSemantics(find.text(name)),
          isSemantics(isSelected: name == 'Easy', isEnabled: false),
          reason: name,
        );
      }
      semantics.dispose();
      await leave(tester);
    });

    testWidgets('Start my own waits for the start under way', (tester) async {
      h.seedOpenSessions(twoSeatId, {
        easyRoom: StartPageHarness.openSession(twoSeatId, PlayLevel.easy),
      });
      await h.openStartPage(tester, twoSeatId);
      final page = tester.state<NotStartedSessionController>(
        find.byType(NotStartedSession),
      );
      await tapAction(tester, h.l10n(tester).playWithOthers);
      await tester.ensureVisible(easy);
      await tester.tap(easy);
      await tester.pump(const Duration(milliseconds: 16));

      unawaited(page.startOwnSession());
      await watchUntilRoleScreen(tester);

      expect(h.launching, isFalse, reason: 'it joined the waiting session');
      expect(h.api.joinedRoomIds, [easyRoom]);
      await leave(tester);
    });

    testWidgets('a failed start says so and brings the play choice back, '
        'ready to use', (tester) async {
      // A course's sessions are read again at the tap; this read fails.
      final course = addCourse();
      await h.openStartPage(tester, twoSeatId, parentId: courseId);
      final l10n = h.l10n(tester);
      final others = shownText(l10n.playWithOthers);
      await until(tester, () => others.evaluate().isNotEmpty);
      await tapAction(tester, l10n.playWithOthers);
      await tester.ensureVisible(easy);
      await tester.tap(easy);
      await until(tester, () => find.text(l10n.close).evaluate().isNotEmpty);
      expect(find.byType(PlayLevelChoices), findsOneWidget);

      await tester.tap(find.text(l10n.close));
      await h.settle(tester);
      expect(find.byType(PlayLevelChoices), findsNothing);
      // Nothing is chosen any more, so the line under the title is gone.
      expect(find.textContaining(l10n.startChoiceWithOthers), findsNothing);
      await tester.ensureVisible(others);
      expect(others.hitTestable(), findsOneWidget);

      await tapAction(tester, l10n.playWithOthers);
      expect(find.byType(PlayLevelChoices), findsOneWidget);
      h.client.rooms.remove(course);
      await leave(tester);
    });

    testWidgets('Continue does not show for the session being joined', (
      tester,
    ) async {
      final course = addCourse(sessionIds: [easyRoom]);
      h.api.sessionPreviews = {
        easyRoom: StartPageHarness.openSessionJson(twoSeatId, PlayLevel.easy),
      };
      await h.openStartPage(tester, twoSeatId, parentId: courseId);
      final l10n = h.l10n(tester);
      final others = shownText(l10n.playWithOthers);
      await until(tester, () => others.evaluate().isNotEmpty);
      await tapAction(tester, l10n.playWithOthers);
      await tester.ensureVisible(easy);
      await tester.tap(easy);
      await until(tester, () => h.api.joinedRoomIds.isNotEmpty);

      // The learner's seat arrives while the start is still under way, and
      // the page is drawn again.
      h.api.hold = Completer<void>();
      h.client.rooms
        ..removeWhere((room) => room.id == easyRoom)
        ..add(
          activitySessionRoom(
            h.client,
            roomId: easyRoom,
            activityId: twoSeatId,
            roles: {
              'Customer': ActivityRoleModel(
                id: 'Customer',
                userId: h.client.userID!,
                role: 'Customer',
              ),
            },
          ),
        );
      final page = tester.state<NotStartedSessionController>(
        find.byType(NotStartedSession),
      );
      expect(page.joinedActivityRoomId, easyRoom);
      h.seedOpenSessions(twoSeatId, {});
      await tester.pump();

      expect(find.byType(PlayLevelChoices), findsOneWidget);
      expect(find.text(l10n.continueText), findsNothing);
      expect(find.text(l10n.inOngoingActivity), findsNothing);
      h.api.hold!.complete();
      h.client.rooms.remove(course);
      await leave(tester);
    });
  });

  // Opened, the picture covers the role cards. The page keeps its hero from one
  // screen to the next, so it stayed open over the cards to pick from.
  testWidgets('an open picture closes for the role screen', (tester) async {
    await h.openStartPage(tester, twoSeatId);
    final page = tester.state<ActivitySessionStartState>(
      find.byType(ActivitySessionStartPage),
    );
    // A host the app loads no image from, so the test needs no network.
    page.activity = page.activity!.withMedia(const [
      ActivityMediaBlock(
        blockType: 'image',
        resolvedUrl: 'https://example.com/cafe.jpg',
      ),
    ]);
    h.seedOpenSessions(twoSeatId, {});
    await tester.pump();
    await tester.tap(find.byType(ImageByUrl));
    await h.settle(tester);
    expect(find.byType(ActivityVideoCloseButton), findsOneWidget);

    await tapAction(tester, h.l10n(tester).playWithBot);
    await pickAndContinue(tester, PlayLevel.easy);

    expect(find.byType(SelectRoleSession), findsOneWidget);
    expect(find.byType(ActivityVideoCloseButton), findsNothing);
    expect(find.text('Waiter').hitTestable(), findsOneWidget);
    await leave(tester);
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
