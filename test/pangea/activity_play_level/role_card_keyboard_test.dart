import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/features/activity_sessions/play_level.dart';
import 'package:fluffychat/pangea/common/widgets/focus_ring_tap_target.dart';
import 'package:fluffychat/routes/chat/activity_sessions/activity_participant_indicator.dart';
import 'start_page_harness.dart';

/// The start page's role cards from the keyboard and to a screen reader: a
/// role on offer is a button Enter or Space picks; a taken one, or one whose
/// seat is still being read, is not. The roles on offer are one Tab stop, with
/// the arrow keys moving between them.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final h = StartPageHarness();
  setUpAll(h.setUpAll);
  setUp(h.setUp);
  tearDown(h.tearDown);

  const openRoom = '!open:fakeServer.notExisting';

  Finder card(String role) => find.byWidgetPredicate(
    (widget) => widget is ActivityParticipantIndicator && widget.name == role,
  );

  /// The role whose card holds the focus, or null when none does.
  String? focusedRole() => FocusManager.instance.primaryFocus?.context
      ?.findAncestorWidgetOfExactType<ActivityParticipantIndicator>()
      ?.name;

  bool ringShown(WidgetTester tester, String role) => tester
      .widget<FocusRing>(
        find.descendant(of: card(role), matching: find.byType(FocusRing)),
      )
      .show;

  bool picked(WidgetTester tester, String role) =>
      tester.widget<ActivityParticipantIndicator>(card(role)).selected;

  /// What a screen reader meets on [role]'s card: the node holding its name.
  SemanticsNode named(WidgetTester tester, String role) => tester.getSemantics(
    find.descendant(of: card(role), matching: find.text(role)),
  );

  /// Tabs once round the page, and returns the roles the focus stopped on.
  Future<List<String>> tabRound(WidgetTester tester) async {
    final roles = <String>[];
    final seen = <FocusNode>{};
    for (var i = 0; i < 60; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      if (!seen.add(FocusManager.instance.primaryFocus!)) break;
      if (focusedRole() case final role?) roles.add(role);
    }
    expect(seen.length, greaterThan(1), reason: 'Tab moves the focus');
    return roles;
  }

  Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
    await tester.sendKeyEvent(key);
    await tester.pump();
  }

  Future<void> focus(WidgetTester tester, String role) async {
    for (var i = 0; i < 60 && focusedRole() == null; i++) {
      await press(tester, LogicalKeyboardKey.tab);
    }
    for (var i = 0; i < 3 && focusedRole() != role; i++) {
      await press(tester, LogicalKeyboardKey.arrowRight);
    }
    expect(focusedRole(), role);
  }

  Future<void> leave(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    // The profile reads the sessions' members started carry 30 s timeouts.
    await tester.pump(const Duration(seconds: 31));
  }

  testWidgets('the roles are one Tab stop, and the arrow keys move the focus '
      'and its ring between them', (tester) async {
    await h.openStartPage(tester, threeSeatId, launch: true, wide: true);

    expect(await tabRound(tester), ['A']);

    await focus(tester, 'A');
    await press(tester, LogicalKeyboardKey.arrowLeft);
    expect(focusedRole(), 'A', reason: 'stops at the ends');
    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(focusedRole(), 'B');
    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(focusedRole(), 'C');
    await press(tester, LogicalKeyboardKey.arrowUp);
    expect(focusedRole(), 'B');
    expect(picked(tester, 'B'), isFalse, reason: 'moving picks nothing');
    expect(ringShown(tester, 'A'), isFalse);
    expect(ringShown(tester, 'B'), isTrue);
    expect(ringShown(tester, 'C'), isFalse);
    await leave(tester);
  });

  for (final key in [LogicalKeyboardKey.enter, LogicalKeyboardKey.space]) {
    testWidgets('${key.keyLabel.trim().isEmpty ? 'Space' : key.keyLabel} picks '
        'the focused role, keeps the focus on it, and unpicks it', (
      tester,
    ) async {
      await h.openStartPage(tester, threeSeatId, launch: true, wide: true);
      await focus(tester, 'B');

      await tester.sendKeyEvent(key);
      await h.settle(tester);
      expect(picked(tester, 'B'), isTrue);
      expect(picked(tester, 'A'), isFalse);
      expect(focusedRole(), 'B');
      expect(ringShown(tester, 'B'), isTrue);

      await tester.sendKeyEvent(key);
      await h.settle(tester);
      expect(picked(tester, 'B'), isFalse);
      await leave(tester);
    });
  }

  testWidgets('Tab lands on the picked role', (tester) async {
    await h.openStartPage(tester, threeSeatId, launch: true, wide: true);
    await tester.tap(card('C'), kind: PointerDeviceKind.mouse);
    await h.settle(tester);

    expect(await tabRound(tester), ['C']);
    await leave(tester);
  });

  testWidgets('a click picks a role and shows no ring', (tester) async {
    await h.openStartPage(tester, threeSeatId, launch: true, wide: true);

    await tester.tap(card('B'), kind: PointerDeviceKind.mouse);
    await h.settle(tester);
    expect(picked(tester, 'B'), isTrue);
    expect(ringShown(tester, 'B'), isFalse);
    await leave(tester);
  });

  testWidgets('a screen reader hears each role as one button, and whether it '
      'is selected', (tester) async {
    final semantics = tester.ensureSemantics();
    await h.openStartPage(tester, threeSeatId, launch: true, wide: true);

    for (final role in ['A', 'B', 'C']) {
      expect(
        named(tester, role),
        isSemantics(
          label: role,
          isButton: true,
          isFocusable: true,
          hasTapAction: true,
          hasSelectedState: true,
          isSelected: false,
        ),
      );
    }

    tester.semantics.tap(find.semantics.byLabel('B'));
    await h.settle(tester);
    final node = named(tester, 'B');
    expect(
      node,
      isSemantics(
        isButton: true,
        isFocusable: true,
        hasTapAction: true,
        hasSelectedState: true,
        isSelected: true,
      ),
    );
    // Once picked, the card also names the learner holding it, once.
    expect(node.label, 'B\ntest');
    expect(
      named(tester, 'A'),
      isSemantics(hasSelectedState: true, isSelected: false),
    );
    await leave(tester);
    semantics.dispose();
  });

  testWidgets('a taken role is no stop and no button', (tester) async {
    final semantics = tester.ensureSemantics();
    h.seedOpenSessions(twoSeatId, {
      openRoom: StartPageHarness.openSession(twoSeatId, PlayLevel.easy),
    });
    await h.openStartPage(tester, twoSeatId, roomId: openRoom);

    expect(await tabRound(tester), ['Customer']);
    expect(
      named(tester, 'Waiter'),
      isSemantics(isButton: false, isFocusable: false, hasSelectedState: false),
    );
    await leave(tester);
    semantics.dispose();
  });

  testWidgets('no role is a stop until the taken seats are known', (
    tester,
  ) async {
    final seatsArrive = Completer<void>();
    h.api
      ..roomPreviews = {
        openRoom: StartPageHarness.openSessionJson(twoSeatId, PlayLevel.easy),
      }
      ..roomPreviewsHeldUntil = seatsArrive.future;
    await h.openStartPage(tester, twoSeatId, roomId: openRoom);

    expect(card('Customer'), findsOneWidget);
    expect(await tabRound(tester), isEmpty);

    seatsArrive.complete();
    for (var i = 0; i < 50; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(await tabRound(tester), ['Customer']);
    await leave(tester);
  });
}
