import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/features/activity_sessions/activity_role_model.dart';
import 'package:fluffychat/features/activity_sessions/play_choice_intent.dart';
import 'package:fluffychat/features/activity_sessions/play_level.dart';
import 'package:fluffychat/routes/chat/activity_sessions/activity_session_button_widget.dart';
import 'package:fluffychat/routes/chat/activity_sessions/activity_session_start_page.dart';
import 'package:fluffychat/routes/chat/activity_sessions/activity_vocab_widget.dart';
import '../activity_session_fixtures.dart';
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

    await tapText(tester, l10n.playWithOthers);
    await pick(tester, PlayLevel.medium);
    expect(h.launching, isTrue);

    await back(tester);
    expect(h.launching, isFalse);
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
