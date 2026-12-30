import 'dart:async';

import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/features/activity_sessions/activity_role_model.dart';
import 'package:fluffychat/features/activity_sessions/play_choice_intent.dart';
import 'package:fluffychat/features/activity_sessions/play_level.dart';
import 'package:fluffychat/features/activity_sessions/play_with_bot_intent.dart';
import 'package:fluffychat/features/navigation/route_facts.dart';
import 'package:fluffychat/features/navigation/workspace_nav.dart';
import 'package:fluffychat/routes/chat/activity_sessions/activity_session_button_widget.dart';
import 'package:fluffychat/routes/chat/activity_sessions/activity_session_start_page.dart';
import 'package:fluffychat/routes/chat/activity_sessions/activity_vocab_widget.dart';
import '../activity_session_fixtures.dart';
import '../activity_session_launch_wait_test.dart' show seedActivityPlanState;
import '../launch_activity_session_harness.dart';
import 'start_page_harness.dart';

/// The way back through a start, and the line under the title that says what
/// was chosen so far (#10149): who to play with, the level, then the role.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final h = StartPageHarness();
  setUpAll(h.setUpAll);
  setUp(() async {
    await h.setUp();
    PlayChoiceIntent.clear();
  });
  tearDown(h.tearDown);

  Future<void> tapText(WidgetTester tester, String label) async {
    final finder = find.text(label);
    await tester.ensureVisible(finder.first);
    await tester.tap(finder.first);
    await h.settle(tester);
  }

  Future<void> pick(WidgetTester tester, PlayLevel level) async {
    final option = find.widgetWithText(
      ElevatedButton,
      level.title(h.l10n(tester)),
    );
    await tester.ensureVisible(option);
    await tester.tap(option);
    await h.settle(tester);
  }

  Future<void> back(WidgetTester tester) async {
    await tester.tap(find.byIcon(Icons.arrow_back));
    await h.settle(tester);
  }

  Future<void> leave(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    // The profile reads the sessions' members started carry 30 s timeouts.
    await tester.pump(const Duration(seconds: 31));
  }

  testWidgets('back from the role step returns to the level step of the same '
      'choice, and the level picked next is the one kept', (tester) async {
    await h.openStartPage(tester, twoSeatId);
    final l10n = h.l10n(tester);
    final startedFrom = h.location;

    await tapText(tester, l10n.playWithOthers);
    await pick(tester, PlayLevel.medium);
    expect(h.launching, isTrue);

    await back(tester);
    expect(h.launching, isFalse);
    // Exactly the page the start was made from.
    expect(h.location, startedFrom);
    expect(find.byType(ActivitySessionStartPage), findsOneWidget);
    expect(find.byType(PlayLevelChoices), findsOneWidget);
    expect(h.api.createRoomBody(), isNull);

    await pick(tester, PlayLevel.easy);
    expect(h.launching, isTrue);
    expect(PlayLevelIntent.peek(twoSeatId), PlayLevel.easy);

    // And from the level step, back again reaches the play choice.
    await back(tester);
    await back(tester);
    expect(find.byType(PlayLevelChoices), findsNothing);
    expect(find.text(l10n.playWithOthers), findsOneWidget);
    await leave(tester);
  });

  testWidgets('a second back tap delivered after the role step has gone '
      'throws nothing', (tester) async {
    await h.openStartPage(tester, twoSeatId);
    await tapText(tester, h.l10n(tester).playWithOthers);
    await pick(tester, PlayLevel.easy);
    final page = tester.state<ActivitySessionStartState>(
      find.byType(ActivitySessionStartPage),
    );
    final roleStepBack = page.stepBack.value!;

    roleStepBack();
    await h.settle(tester);
    roleStepBack();
    await h.settle(tester);

    expect(tester.takeException(), isNull);
    expect(find.byType(PlayLevelChoices), findsOneWidget);
    await leave(tester);
  });

  testWidgets('the line under the title fills in as the learner chooses, and '
      'empties on the way back', (tester) async {
    await h.openStartPage(tester, twoSeatId);
    final l10n = h.l10n(tester);
    final others = l10n.startChoiceWithOthers;
    final medium = PlayLevel.medium.title(l10n);
    expect(find.text(others), findsNothing);

    await tapText(tester, l10n.playWithOthers);
    expect(find.text(others), findsOneWidget);

    await pick(tester, PlayLevel.medium);
    expect(find.text('$others · $medium'), findsOneWidget);

    await tapText(tester, 'Waiter');
    expect(find.text('$others · $medium · Waiter'), findsOneWidget);

    // Unpicking the role takes it off the line.
    await tapText(tester, 'Waiter');
    expect(find.text('$others · $medium'), findsOneWidget);

    await back(tester);
    expect(find.text(others), findsOneWidget);
    await back(tester);
    expect(find.text(others), findsNothing);
    await leave(tester);
  });

  testWidgets('Play with Pangea Bot is named on the line', (tester) async {
    await h.openStartPage(tester, twoSeatId);
    final l10n = h.l10n(tester);

    await tapText(tester, l10n.playWithBot);
    expect(find.text(l10n.startChoiceWithBot), findsOneWidget);
    await leave(tester);
  });

  testWidgets('the line says what Confirm will do: a remembered bot choice '
      'whose intent is gone is not named', (tester) async {
    // Left behind by an earlier start of this activity in the same run.
    PlayChoiceIntent.set(twoSeatId, PlayChoice.bot);
    await h.openStartPage(tester, twoSeatId, launch: true);
    await h.settle(tester);
    final l10n = h.l10n(tester);

    expect(find.textContaining(l10n.startChoiceWithBot), findsNothing);
    expect(
      find.text(
        '${l10n.startChoiceWithOthers} · ${PlayLevel.easy.title(l10n)}',
      ),
      findsOneWidget,
    );
    await leave(tester);
  });

  testWidgets('a bot start that fails on Confirm keeps the bot for the '
      'retry, and the line still names it', (tester) async {
    h.api.failCreateRoom = true;
    await h.openStartPage(tester, twoSeatId);
    final l10n = h.l10n(tester);
    await tapText(tester, l10n.playWithBot);
    await pick(tester, PlayLevel.easy);
    await tester.runAsync(
      () =>
          seedActivityPlanState(h.client, LaunchActivitySessionHarness.roomId),
    );
    await tapText(tester, 'Waiter');
    // The bot's intent has lapsed by the time the learner confirms.
    PlayWithBotIntent.set(twoSeatId, withBot: false);
    await tester.tap(find.text(l10n.confirm));
    for (var i = 0; i < 100 && find.text(l10n.close).evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.tap(find.text(l10n.close));
    await h.settle(tester);

    expect(h.launching, isTrue);
    expect(PlayWithBotIntent.isPending(twoSeatId), isTrue);
    expect(
      find.text(
        '${l10n.startChoiceWithBot} · ${PlayLevel.easy.title(l10n)} · Waiter',
      ),
      findsOneWidget,
    );
    await leave(tester);
  });

  testWidgets('the role step of a session being joined says how that '
      'session is played, and its back is not the level step\'s', (
    tester,
  ) async {
    const mediumRoom = '!medium:fakeServer.notExisting';
    h.seedOpenSessions(twoSeatId, {
      mediumRoom: StartPageHarness.openSession(twoSeatId, PlayLevel.medium),
    });
    await h.openStartPage(tester, twoSeatId);
    final l10n = h.l10n(tester);

    await tapText(tester, l10n.playWithOthers);
    await pick(tester, PlayLevel.medium);
    for (var i = 0; i < 100 && h.api.joinedRoomIds.isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
    await h.settle(tester);
    expect(h.api.joinedRoomIds, [mediumRoom]);

    expect(
      find.text(
        '${l10n.startChoiceWithOthers} · ${PlayLevel.medium.title(l10n)}',
      ),
      findsOneWidget,
    );
    final page = tester.state<ActivitySessionStartState>(
      find.byType(ActivitySessionStartPage),
    );
    expect(page.stepBack.value, isNull);
    await leave(tester);
  });

  testWidgets('a session whose preview has not arrived claims no level', (
    tester,
  ) async {
    // Opened from a link: nothing about the session is on the device yet.
    await h.openStartPage(
      tester,
      twoSeatId,
      roomId: '!unseen:fakeServer.notExisting',
    );
    await h.settle(tester);
    final l10n = h.l10n(tester);

    expect(find.textContaining(l10n.startChoiceWithOthers), findsNothing);
    expect(find.textContaining(l10n.startChoiceWithBot), findsNothing);
    await leave(tester);
  });

  testWidgets('a session opened before its preview arrives says how it is '
      'played once the preview lands', (tester) async {
    const linked = '!linked:fakeServer.notExisting';
    final held = Completer<void>();
    h.api.roomPreviews = {
      linked: StartPageHarness.openSessionJson(twoSeatId, PlayLevel.medium),
    };
    h.api.roomPreviewsHeldUntil = held.future;
    await h.openStartPage(tester, twoSeatId, roomId: linked);
    await h.settle(tester);
    final l10n = h.l10n(tester);
    final line = find.text(
      '${l10n.startChoiceWithOthers} · ${PlayLevel.medium.title(l10n)}',
    );
    expect(find.textContaining(l10n.startChoiceWithOthers), findsNothing);

    held.complete();
    for (var i = 0; i < 100 && line.evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(line, findsOneWidget);
    await leave(tester);
  });

  test('the page a start was made from is given back once, and only while '
      'the location is still the launch\'s own', () {
    final from = Uri.parse('/?left=activity:$twoSeatId');
    const to = '/?c=abc&left=activity:$twoSeatId.l';

    PlayChoiceIntent.launched(twoSeatId, from: from, to: to);
    expect(PlayChoiceIntent.takeLaunchedFrom(twoSeatId, Uri.parse(to)), from);
    expect(PlayChoiceIntent.takeLaunchedFrom(twoSeatId, Uri.parse(to)), isNull);

    // A panel opened on the role step: only the launch is undone.
    PlayChoiceIntent.launched(twoSeatId, from: from, to: to);
    expect(
      PlayChoiceIntent.takeLaunchedFrom(
        twoSeatId,
        Uri.parse('$to&right=analytics'),
      ),
      isNull,
    );
  });

  test('backFromActivityLaunch drops only the launch flag', () {
    final launched = WorkspaceNav.launchCourseActivity(
      Uri.parse('/?c=abc&left=course'),
      '!course:fakeServer.notExisting',
      twoSeatId,
    );
    final back = Uri.parse(
      WorkspaceNav.backFromActivityLaunch(Uri.parse(launched)),
    );
    expect(activityInfoFor(Uri.parse(launched))?.launch, isTrue);
    expect(activityInfoFor(back)?.launch, isFalse);
    expect(activityInfoFor(back)?.activityId, twoSeatId);
    expect(back.queryParameters['c'], Uri.parse(launched).queryParameters['c']);
  });

  testWidgets('with no choice remembered, back from the role step lands on '
      'the play choice and the line stays empty', (tester) async {
    // A launch link or a page reload reaches the role step with nothing
    // remembered.
    await h.openStartPage(tester, twoSeatId, launch: true);
    final l10n = h.l10n(tester);
    expect(h.launching, isTrue);
    expect(find.text(l10n.startChoiceWithOthers), findsNothing);
    expect(find.text(l10n.startChoiceWithBot), findsNothing);

    await back(tester);
    expect(h.launching, isFalse);
    expect(find.byType(PlayLevelChoices), findsNothing);
    expect(find.text(l10n.playWithOthers), findsOneWidget);
    await leave(tester);
  });

  testWidgets('the waiting room reads the line from the session itself', (
    tester,
  ) async {
    const waitingRoom = '!waiting:fakeServer.notExisting';
    final session = activitySessionRoom(
      h.client,
      roomId: waitingRoom,
      activityId: twoSeatId,
      roles: {
        'Waiter': ActivityRoleModel(
          id: 'Waiter',
          userId: h.client.userID!,
          role: 'Waiter',
        ),
      },
      saved: {
        ...StartPageHarness.planJson(twoSeatId, 'Roleplay', [
          'Waiter',
          'Customer',
        ]),
        'play_level': PlayLevel.medium.value,
      },
    );
    h.client.rooms.add(session);
    addTearDown(() => h.client.rooms.remove(session));

    // Nothing is remembered from a start: the learner came back later.
    await h.openStartPage(tester, twoSeatId, roomId: waitingRoom);
    await h.settle(tester);
    final l10n = h.l10n(tester);

    expect(
      find.text(
        '${l10n.startChoiceWithOthers} · '
        '${PlayLevel.medium.title(l10n)} · Waiter',
      ),
      findsOneWidget,
    );
    await leave(tester);
  });

  testWidgets('the start page shows no vocab list', (tester) async {
    await h.openStartPage(tester, twoSeatId);
    expect(find.byType(ActivityVocabWidget), findsNothing);
    await leave(tester);
  });
}
