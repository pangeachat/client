import 'dart:typed_data';
import 'dart:ui' as ui;
import 'dart:ui' show PointerChange;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import 'package:fluffychat/features/support/report/held_outline.dart';
import 'package:fluffychat/features/support/report/report_hold_detector.dart';
import 'package:fluffychat/features/support/report/report_issue_dialog.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/chat/recording_mic_button.dart';
import 'package:fluffychat/routes/chat/recording_press.dart';

/// Holding still for three seconds anywhere starts a report, and nothing the
/// app already does with a press changes (report-an-issue.instructions.md).
void main() {
  const wait = Duration(milliseconds: 100);

  late List<Uint8List?> reports;
  late bool isEnabled;

  setUp(() {
    reports = [];
    isEnabled = true;
  });

  Future<void> pumpApp(WidgetTester tester, Widget child) async {
    final router = GoRouter(
      routes: [GoRoute(path: '/', builder: (_, _) => const SizedBox())],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: Material(
          child: ReportHoldDetector(
            router: router,
            isEnabled: (_) => isEnabled,
            onReport: (_, picture) async => reports.add(picture),
            child: Center(child: child),
          ),
        ),
      ),
    );
    // The strings load after the first frame.
    await tester.pumpAndSettle();
  }

  /// Lets the picture, which the engine draws outside the test's fake time,
  /// finish.
  Future<void> settlePicture(WidgetTester tester) async {
    for (var i = 0; i < 50 && reports.isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
  }

  final hint = find.text('Keep holding to open support');
  const fade = Duration(milliseconds: 200);

  testWidgets('a three second hold starts one report with a picture', (
    tester,
  ) async {
    await pumpApp(tester, const Text('Broken'));
    final hold = await tester.startGesture(
      tester.getCenter(find.text('Broken')),
    );
    await tester.pump(ReportHoldDetector.holdTime - wait);
    expect(reports, isEmpty);
    await tester.pump(wait);
    await settlePicture(tester);

    expect(reports, hasLength(1));
    expect(reports.single, isNotEmpty);
    await tester.pump(fade);
    expect(hint, findsNothing);
    await hold.up();
    await tester.pump(ReportHoldDetector.holdTime);
    expect(reports, hasLength(1));
  });

  testWidgets('a second report can be started after the first', (tester) async {
    await pumpApp(tester, const Text('Broken'));
    final center = tester.getCenter(find.text('Broken'));
    // Each touch is its own device, as a browser reports it.
    for (final device in [11, 12]) {
      reports.clear();
      final down = PointerDownEvent(
        pointer: device,
        device: device,
        position: center,
      );
      await tester.sendEventToBinding(down);
      await tester.pump(ReportHoldDetector.showCountAfter);
      await tester.pump(ReportHoldDetector.holdTime);
      await settlePicture(tester);
      expect(reports, hasLength(1), reason: 'touch $device');
      await tester.sendEventToBinding(
        PointerUpEvent(pointer: device, device: device, position: center),
      );
      await tester.pump();
    }
  });

  testWidgets('the count shows after a second and goes on lifting', (
    tester,
  ) async {
    await pumpApp(tester, const Text('Broken'));
    final hold = await tester.startGesture(
      tester.getCenter(find.text('Broken')),
    );
    await tester.pump(ReportHoldDetector.showCountAfter - wait);
    expect(hint, findsNothing);
    await tester.pump(wait);
    await tester.pump();
    expect(hint, findsOneWidget);

    await hold.up();
    await tester.pump();
    await tester.pump(fade);
    expect(hint, findsNothing);
    await tester.pump(ReportHoldDetector.holdTime);
    await settlePicture(tester);
    expect(reports, isEmpty);
  });

  testWidgets('moving cancels, a small tremble does not', (tester) async {
    await pumpApp(tester, const Text('Broken'));
    final center = tester.getCenter(find.text('Broken'));
    final drag = await tester.startGesture(center);
    await tester.pump(ReportHoldDetector.showCountAfter);
    await drag.moveBy(const Offset(0, kTouchSlop + 1));
    await tester.pump(ReportHoldDetector.holdTime);
    await settlePicture(tester);
    expect(reports, isEmpty);
    await drag.up();

    final tremble = await tester.startGesture(center);
    await tremble.moveBy(const Offset(3, 3));
    await tester.pump(ReportHoldDetector.showCountAfter);
    await tester.pump(ReportHoldDetector.holdTime);
    await settlePicture(tester);
    expect(reports, hasLength(1));
    await tremble.up();
  });

  testWidgets('a second finger cancels', (tester) async {
    await pumpApp(tester, const Text('Broken'));
    final center = tester.getCenter(find.text('Broken'));
    final one = await tester.createGesture(pointer: 1);
    await one.down(center);
    // The second finger is its own device, as a phone reports it.
    await tester.sendEventToBinding(
      PointerDownEvent(pointer: 2, device: 1, position: center),
    );
    await tester.pump(ReportHoldDetector.showCountAfter);
    await tester.pump(ReportHoldDetector.holdTime);
    await settlePicture(tester);
    expect(reports, isEmpty);
    await one.up();
    await tester.sendEventToBinding(
      PointerUpEvent(pointer: 2, device: 1, position: center),
    );
  });

  testWidgets('a long press and a tap still work, and start nothing', (
    tester,
  ) async {
    var taps = 0;
    var longPresses = 0;
    await pumpApp(
      tester,
      InkWell(
        onTap: () => taps++,
        onLongPress: () => longPresses++,
        child: const Text('Row'),
      ),
    );
    await tester.tap(find.text('Row'));
    await tester.longPress(find.text('Row'));
    await tester.pump(ReportHoldDetector.holdTime);
    expect(taps, 1);
    expect(longPresses, 1);
    expect(reports, isEmpty);
  });

  group('a hold that opens a menu on the way', () {
    late GoRouter router;
    const row = Offset(300, 300);

    /// What the device itself reports, which is all there is once the menu
    /// has made Flutter cancel the press.
    void device(WidgetTester tester, PointerChange change, Offset at) {
      final ratio = tester.view.devicePixelRatio;
      tester.binding.platformDispatcher.onPointerDataPacket!(
        ui.PointerDataPacket(
          data: [
            ui.PointerData(
              viewId: tester.view.viewId,
              change: change,
              device: 7,
              pointerIdentifier: 7,
              physicalX: at.dx * ratio,
              physicalY: at.dy * ratio,
              timeStamp: const Duration(seconds: 5),
            ),
          ],
        ),
      );
    }

    Future<void> holdUntilTheMenu(WidgetTester tester) async {
      router = GoRouter(
        routes: [
          GoRoute(
            path: '/',
            builder: (context, _) => Material(
              child: InkWell(
                onLongPress: () => showMenu<void>(
                  context: context,
                  position: RelativeRect.fill,
                  items: [const PopupMenuItem(child: Text('Leave'))],
                ),
                child: const SizedBox.expand(),
              ),
            ),
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        MaterialApp.router(
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          routerConfig: router,
          builder: (_, child) => ReportHoldDetector(
            router: router,
            isEnabled: (_) => true,
            onReport: (_, picture) async => reports.add(picture),
            child: child!,
          ),
        ),
      );
      await tester.pumpAndSettle();
      device(tester, PointerChange.add, row);
      device(tester, PointerChange.down, row);
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Leave'), findsOneWidget);
    }

    testWidgets('still starts a report, and closes the menu', (tester) async {
      final before = tester.binding.platformDispatcher.onPointerDataPacket;
      await holdUntilTheMenu(tester);
      await tester.pump(wait);
      await tester.pump();
      expect(hint, findsOneWidget);
      await tester.pump(ReportHoldDetector.holdTime);
      await settlePicture(tester);
      expect(reports, hasLength(1));
      await tester.pumpAndSettle();
      expect(find.text('Leave'), findsNothing);
      expect(tester.binding.platformDispatcher.onPointerDataPacket, before);
      device(tester, PointerChange.up, row);
    });

    for (final (change, at, what) in [
      (PointerChange.up, row, 'lifting'),
      (PointerChange.move, row + const Offset(0, 40), 'moving'),
    ]) {
      testWidgets('ends on $what, and leaves the menu open', (tester) async {
        await holdUntilTheMenu(tester);
        device(tester, PointerChange.move, row + const Offset(2, 2));
        await tester.pump(wait * 2);
        await tester.pump();
        expect(hint, findsOneWidget);
        device(tester, change, at);
        await tester.pump();
        await tester.pump(fade);
        expect(hint, findsNothing);
        await tester.pump(ReportHoldDetector.holdTime);
        await settlePicture(tester);
        expect(reports, isEmpty);
        expect(find.text('Leave'), findsOneWidget);
        if (change != PointerChange.up) device(tester, PointerChange.up, at);
      });
    }
  });

  testWidgets('lifting after the report does not tap the held button', (
    tester,
  ) async {
    var taps = 0;
    await pumpApp(
      tester,
      FilledButton(onPressed: () => taps++, child: const Text('Delete')),
    );
    final hold = await tester.startGesture(
      tester.getCenter(find.text('Delete')),
    );
    await tester.pump(ReportHoldDetector.showCountAfter);
    await tester.pump(ReportHoldDetector.holdTime);
    await settlePicture(tester);
    await hold.up();
    await tester.pump();
    expect(reports, hasLength(1));
    expect(taps, 0);
  });

  testWidgets('holding the microphone to record starts no report', (
    tester,
  ) async {
    RecordingPress? press;
    final ends = <RecordingPressEnd>[];
    final focus = FocusNode();
    addTearDown(focus.dispose);
    addTearDown(() => press?.dispose());
    await pumpApp(
      tester,
      RecordingMicButton(
        focusNode: focus,
        onPointerDown: (down) =>
            press = RecordingPress(down, onEnded: ends.add),
        onPressed: () {},
      ),
    );
    final hold = await tester.startGesture(
      tester.getCenter(find.byType(RecordingMicButton)),
    );
    await tester.pump(ReportHoldDetector.showCountAfter);
    await tester.pump();
    expect(hint, findsNothing);
    await tester.pump(ReportHoldDetector.holdTime * 2);
    await settlePicture(tester);
    expect(reports, isEmpty);
    expect(ends, isEmpty, reason: 'the recording is still going');

    await hold.up(timeStamp: ReportHoldDetector.holdTime * 2);
    expect(ends, [RecordingPressEnd.released]);
  });

  testWidgets('nothing starts while a report is open, also one from Settings', (
    tester,
  ) async {
    Future<void> holdOnTheEdge() async {
      final hold = await tester.startGesture(const Offset(5, 5));
      await tester.pump(ReportHoldDetector.showCountAfter);
      await tester.pump(ReportHoldDetector.holdTime);
      await settlePicture(tester);
      await hold.up();
      await tester.pump(fade);
    }

    await pumpApp(tester, ReportIssueDialog(onSend: (_, _) async => true));
    await holdOnTheEdge();
    expect(reports, isEmpty);

    await pumpApp(tester, const Text('Broken'));
    await holdOnTheEdge();
    expect(reports, hasLength(1));
  });

  testWidgets('nothing starts where reports are off', (tester) async {
    isEnabled = false;
    await pumpApp(tester, const Text('Broken'));
    final hold = await tester.startGesture(
      tester.getCenter(find.text('Broken')),
    );
    await tester.pump(ReportHoldDetector.showCountAfter);
    await tester.pump(ReportHoldDetector.holdTime);
    await settlePicture(tester);
    expect(reports, isEmpty);
    await hold.up();
  });

  testWidgets('over nothing, the count is at the end the finger is not near', (
    tester,
  ) async {
    await pumpApp(tester, const SizedBox.expand());
    final screen = tester.getRect(find.byType(ReportHoldDetector));
    // Beside the middle, where the finger is nearest to it.
    for (final (y, isAtTop) in [
      (screen.center.dy + 1, true),
      (screen.center.dy - 1, false),
    ]) {
      final hold = await tester.startGesture(Offset(screen.center.dx, y));
      await tester.pump(ReportHoldDetector.showCountAfter);
      await tester.pump();
      await tester.pump(fade);
      final count = tester.getRect(
        find.ancestor(of: hint, matching: find.byType(Material)).first,
      );
      expect(count.top < screen.height / 4, isAtTop);
      expect(count.bottom > screen.height * 3 / 4, !isAtTop);
      expect((count.center.dy - y).abs(), greaterThan(count.height));
      await hold.up();
      await tester.pump();
      await tester.pump(fade);
      expect(hint, findsNothing);
    }
  });

  /// Holds at [position] until the count shows, and returns where it is.
  Future<Rect> countAt(WidgetTester tester, Offset position) async {
    final hold = await tester.startGesture(position);
    await tester.pump(ReportHoldDetector.showCountAfter);
    await tester.pump();
    await tester.pump(fade);
    final count = tester.getRect(
      find.ancestor(of: hint, matching: find.byType(Material)).first,
    );
    await hold.up();
    await tester.pump();
    await tester.pump(fade);
    return count;
  }

  testWidgets('the count is beside what is held, above it where it fits', (
    tester,
  ) async {
    for (final (alignment, isAbove) in [
      (Alignment.center, true),
      (Alignment.bottomRight, true),
      (Alignment.topLeft, false),
    ]) {
      await pumpApp(
        tester,
        SizedBox.expand(
          child: Align(
            alignment: alignment,
            child: FilledButton(onPressed: () {}, child: const Text('Broken')),
          ),
        ),
      );
      final button = tester.getRect(find.byType(FilledButton));
      final count = await countAt(tester, button.center);
      final screen = tester.getRect(find.byType(ReportHoldDetector));
      expect(count.overlaps(button), isFalse, reason: '$alignment');
      expect(count.center.dy < button.center.dy, isAbove);
      final between = isAbove
          ? button.top - count.bottom
          : count.top - button.bottom;
      expect(between, lessThan(40), reason: '$alignment');
      expect(count.left, greaterThanOrEqualTo(screen.left + 16));
      expect(count.right, lessThanOrEqualTo(screen.right - 16));
      if (alignment == Alignment.center) {
        expect(count.center.dx, closeTo(button.center.dx, 1));
      }
    }
  });

  testWidgets('what is held is outlined while the count shows', (tester) async {
    await pumpApp(
      tester,
      FilledButton(onPressed: () {}, child: const Text('Broken')),
    );
    final outline = find.byWidgetPredicate(
      (widget) => widget is CustomPaint && widget.painter is HeldOutline,
    );
    // Its visible edge, not the larger area that answers a touch.
    final button = tester.getRect(
      find.descendant(
        of: find.byType(FilledButton),
        matching: find.byType(Material),
      ),
    );
    final hold = await tester.startGesture(button.center);
    await tester.pump(ReportHoldDetector.showCountAfter);
    await tester.pump();
    final painter = tester.widget<CustomPaint>(outline).painter! as HeldOutline;
    expect(painter.held, button);
    await hold.up();
    await tester.pump();
    await tester.pump(fade);
    expect(outline, findsNothing);
  });

  testWidgets('reduced motion does not shorten the hold', (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await pumpApp(tester, const Text('Broken'));
    final hold = await tester.startGesture(
      tester.getCenter(find.text('Broken')),
    );
    await tester.pump(ReportHoldDetector.showCountAfter);
    await tester.pump(const Duration(seconds: 1));
    final bar = tester.widget<LinearProgressIndicator>(
      find.byType(LinearProgressIndicator),
    );
    expect(bar.value, closeTo(0.5, 0.05));
    expect(reports, isEmpty);
    await hold.up();
    await tester.pump();
  });
}
