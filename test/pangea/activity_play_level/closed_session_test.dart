import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/features/activity_sessions/play_level.dart';
import 'start_page_harness.dart';

/// A session nobody in it may let a new member into (client#10330): the
/// server marks its preview, the start page offers no way into it, and a join
/// the server refuses anyway never strands the learner.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final h = StartPageHarness();
  setUpAll(h.setUpAll);
  setUp(h.setUp);
  tearDown(h.tearDown);

  const stuckRoom = '!a-stuck:fakeServer.notExisting';
  const openRoom = '!b-open:fakeServer.notExisting';

  Future<void> until(WidgetTester tester, bool Function() done) async {
    for (var i = 0; i < 100 && !done(); i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> tapText(WidgetTester tester, String label) async {
    final finder = find.text(label);
    await tester.ensureVisible(finder.first);
    await tester.tap(finder.first);
    await h.settle(tester);
  }

  Future<void> playWithOthersAtEasy(WidgetTester tester) async {
    await tapText(tester, h.l10n(tester).playWithOthers);
    final easy = find.widgetWithText(
      ElevatedButton,
      PlayLevel.easy.title(h.l10n(tester)),
    );
    await tester.ensureVisible(easy);
    await tester.tap(easy);
    await h.settle(tester);
  }

  Future<void> leave(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    // The profile reads the sessions' members started carry 30 s timeouts.
    await tester.pump(const Duration(seconds: 31));
  }

  testWidgets('Play with others never tries a session marked closed to new '
      'members', (tester) async {
    h.seedOpenSessions(twoSeatId, {
      stuckRoom: StartPageHarness.openSession(
        twoSeatId,
        PlayLevel.easy,
        closed: true,
      ),
      openRoom: StartPageHarness.openSession(twoSeatId, PlayLevel.easy),
    });
    await h.openStartPage(tester, twoSeatId);

    await playWithOthersAtEasy(tester);
    await until(tester, () => h.api.joinedRoomIds.isNotEmpty);

    expect(h.api.joinedRoomIds, [openRoom]);
    await leave(tester);
  });

  testWidgets('Play with others moves on to the next open session when the '
      'server refuses a join', (tester) async {
    h.api.refusedJoins.add(stuckRoom);
    h.seedOpenSessions(twoSeatId, {
      stuckRoom: StartPageHarness.openSession(twoSeatId, PlayLevel.easy),
      openRoom: StartPageHarness.openSession(twoSeatId, PlayLevel.easy),
    });
    await h.openStartPage(tester, twoSeatId);

    await playWithOthersAtEasy(tester);
    await until(tester, () => h.api.joinedRoomIds.length == 2);

    expect(h.api.joinedRoomIds, [stuckRoom, openRoom]);
    expect(h.api.createRoomBody(), isNull);
    expect(find.text(h.l10n(tester).close), findsNothing);
    await leave(tester);
  });

  testWidgets('Play with others stops with the error when a join fails for a '
      'reason that is not about the session', (tester) async {
    h.api.failedJoins.add(stuckRoom);
    h.seedOpenSessions(twoSeatId, {
      stuckRoom: StartPageHarness.openSession(twoSeatId, PlayLevel.easy),
      openRoom: StartPageHarness.openSession(twoSeatId, PlayLevel.easy),
    });
    await h.openStartPage(tester, twoSeatId);

    await playWithOthersAtEasy(tester);
    await until(
      tester,
      () => find.text(h.l10n(tester).close).evaluate().isNotEmpty,
    );

    expect(find.text(h.l10n(tester).close), findsOneWidget);
    expect(h.api.joinedRoomIds, [stuckRoom]);
    expect(h.api.createRoomBody(), isNull);
    await leave(tester);
  });

  testWidgets('a session opened from a ping that is closed to new members '
      'says so and offers no role to take', (tester) async {
    h.seedOpenSessions(twoSeatId, {
      stuckRoom: StartPageHarness.openSession(
        twoSeatId,
        PlayLevel.easy,
        closed: true,
      ),
    });
    await h.openStartPage(tester, twoSeatId, roomId: stuckRoom);
    final l10n = h.l10n(tester);

    expect(
      find.text(l10n.sessionClosedToNewPlayers, skipOffstage: false),
      findsOneWidget,
    );
    expect(find.text(l10n.confirm, skipOffstage: false), findsNothing);
    expect(h.api.joinedRoomIds, isEmpty);
    await leave(tester);
  });

  testWidgets('after a join the server refuses, Confirm still works', (
    tester,
  ) async {
    h.api.refusedJoins.add(stuckRoom);
    h.seedOpenSessions(twoSeatId, {
      stuckRoom: StartPageHarness.openSession(twoSeatId, PlayLevel.easy),
    });
    await h.openStartPage(tester, twoSeatId, roomId: stuckRoom);
    final l10n = h.l10n(tester);

    await tapText(tester, 'Customer');
    // Confirm is offered once the page has read the session.
    await until(tester, () => find.text(l10n.confirm).evaluate().isNotEmpty);
    await tapText(tester, l10n.confirm);
    await until(tester, () => find.text(l10n.close).evaluate().isNotEmpty);
    expect(h.api.joinedRoomIds, [stuckRoom]);

    await tapText(tester, l10n.close);
    await until(tester, () => find.text(l10n.confirm).evaluate().isNotEmpty);
    await tapText(tester, l10n.confirm);
    await until(tester, () => h.api.joinedRoomIds.length == 2);

    expect(h.api.joinedRoomIds, [stuckRoom, stuckRoom]);
    await leave(tester);
  });
}
