import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:get_storage/get_storage.dart';

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/home/login_or_signup_view.dart';
import 'package:fluffychat/routes/home/welcome_carousel_controls.dart';

/// #10334: the welcome carousel advances by itself every eight seconds until
/// the person pauses it, swipes or picks a slide, and holds still for someone
/// whose device asks for reduced motion (WCAG 2.2.2). Its dots are buttons
/// that say which slide of six is showing.
void main() {
  // A headline is drawn twice, an outline under a fill, so it is found as
  // more than one widget when its slide shows.
  const secondHeadline = 'Explore, play and learn';
  const thirdHeadline = 'Conversation from Day One';
  const interval = Duration(seconds: 8);

  const windows = {
    'narrow layout': Size(390.0, 844.0),
    'wide layout': Size(1440.0, 900.0),
  };

  setUpAll(() async {
    final tempDir = await Directory.systemTemp.createTemp('welcome_carousel');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (methodCall) async => tempDir.path,
        );
    await GetStorage.init('class_storage');
  });

  Future<void> pumpWelcome(
    WidgetTester tester,
    Size window, {
    bool disableAnimations = false,
  }) async {
    tester.view.physicalSize = window;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(disableAnimations: disableAnimations),
          child: child!,
        ),
        home: const LoginOrSignupView(),
      ),
    );
    await tester.pumpAndSettle(const Duration(milliseconds: 100));
  }

  /// Waits one interval and lets a slide change, if there is one, finish.
  Future<void> waitOneInterval(WidgetTester tester) async {
    await tester.pump(interval);
    await tester.pumpAndSettle(const Duration(milliseconds: 100));
  }

  /// Slide 2 never shows over four intervals, checked after each one, since
  /// a moving carousel would be past it by the second.
  Future<void> expectStill(WidgetTester tester) async {
    for (var i = 0; i < 4; i++) {
      await waitOneInterval(tester);
      expect(find.text(secondHeadline), findsNothing);
    }
  }

  Future<void> swipeToNext(WidgetTester tester, Size window) async {
    await tester.fling(
      find.byType(PageView),
      Offset(-window.width / 2, 0),
      1000,
    );
    await tester.pumpAndSettle(const Duration(milliseconds: 100));
  }

  // The carousel's timer must not outlive the test.
  Future<void> unmount(WidgetTester tester) =>
      tester.pumpWidget(const SizedBox());

  Finder pause() => find.bySemanticsLabel('Pause slides');
  Finder play() => find.bySemanticsLabel('Play slides');
  Finder dot(int number) => find.bySemanticsLabel('Slide $number of 6');

  for (final MapEntry(key: layout, value: window) in windows.entries) {
    group(layout, () {
      testWidgets('the pause button stops the slides and starts them again', (
        tester,
      ) async {
        final semantics = tester.ensureSemantics();
        await pumpWelcome(tester, window);
        expect(
          tester.getSemantics(pause()),
          isSemantics(
            label: 'Pause slides',
            isButton: true,
            hasTapAction: true,
          ),
        );

        await tester.tap(pause());
        await tester.pump();
        expect(pause(), findsNothing);
        await expectStill(tester);

        await tester.tap(play());
        await tester.pump();
        expect(pause(), findsOneWidget);
        await waitOneInterval(tester);
        expect(find.text(secondHeadline), findsWidgets);
        await unmount(tester);
        semantics.dispose();
      });

      testWidgets('each dot is a button that names its slide and says '
          'whether it is showing', (tester) async {
        final semantics = tester.ensureSemantics();
        await pumpWelcome(tester, window);
        for (var number = 1; number <= 6; number++) {
          expect(
            tester.getSemantics(dot(number)),
            isSemantics(
              label: 'Slide $number of 6',
              isButton: true,
              hasTapAction: true,
              hasSelectedState: true,
              isSelected: number == 1,
            ),
          );
          expect(
            tester.getSize(dot(number)),
            const Size.square(24.0),
            reason: 'the least a pointer target may be',
          );
        }
        await waitOneInterval(tester);
        expect(
          tester.getSemantics(dot(2)),
          isSemantics(isSelected: true, hasSelectedState: true),
        );
        await unmount(tester);
        semantics.dispose();
      });

      testWidgets('picking a dot shows its slide and stops the slides', (
        tester,
      ) async {
        final semantics = tester.ensureSemantics();
        await pumpWelcome(tester, window);
        await tester.tap(dot(3));
        await tester.pumpAndSettle(const Duration(milliseconds: 100));
        expect(find.text(thirdHeadline), findsWidgets);
        expect(play(), findsOneWidget);
        for (var i = 0; i < 4; i++) {
          await waitOneInterval(tester);
          expect(find.text(thirdHeadline), findsWidgets);
        }
        await unmount(tester);
        semantics.dispose();
      });

      testWidgets('swiping to a slide stops the slides', (tester) async {
        final semantics = tester.ensureSemantics();
        await pumpWelcome(tester, window);
        await swipeToNext(tester, window);
        expect(find.text(secondHeadline), findsWidgets);
        expect(play(), findsOneWidget);
        for (var i = 0; i < 4; i++) {
          await waitOneInterval(tester);
          expect(find.text(secondHeadline), findsWidgets);
        }
        await unmount(tester);
        semantics.dispose();
      });

      testWidgets('a swipe that interrupts an automatic change stops the '
          'slides', (tester) async {
        final semantics = tester.ensureSemantics();
        await pumpWelcome(tester, window);
        await tester.pump(interval);
        await tester.pump(const Duration(milliseconds: 100));
        await swipeToNext(tester, window);
        expect(play(), findsOneWidget);
        await unmount(tester);
        semantics.dispose();
      });

      testWidgets("a screen reader's scroll to the next slide stops the "
          'slides', (tester) async {
        final semantics = tester.ensureSemantics();
        await pumpWelcome(tester, window);
        tester.semantics.scrollLeft();
        await tester.pumpAndSettle(const Duration(milliseconds: 100));
        expect(find.text(secondHeadline), findsWidgets);
        expect(play(), findsOneWidget);
        await unmount(tester);
        semantics.dispose();
      });

      testWidgets('a dot and the pause button pressed in one frame leave '
          'the slides stopped', (tester) async {
        final semantics = tester.ensureSemantics();
        await pumpWelcome(tester, window);
        await tester.tap(dot(3));
        await tester.tap(pause());
        await tester.pumpAndSettle(const Duration(milliseconds: 100));
        expect(play(), findsOneWidget);
        await unmount(tester);
        semantics.dispose();
      });

      testWidgets('paused slides stay paused when the window changes '
          'layout', (tester) async {
        final semantics = tester.ensureSemantics();
        await pumpWelcome(tester, window);
        await tester.tap(pause());
        await tester.pump();
        tester.view.physicalSize = windows.values.firstWhere(
          (other) => other != window,
        );
        await tester.pumpAndSettle(const Duration(milliseconds: 100));
        expect(play(), findsOneWidget);
        await expectStill(tester);
        await unmount(tester);
        semantics.dispose();
      });

      testWidgets('the keyboard reaches the dots as one stop, moves between '
          'them with the arrow keys, and reaches the pause button', (
        tester,
      ) async {
        final semantics = tester.ensureSemantics();
        await pumpWelcome(tester, window);
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        expect(
          tester.getSemantics(dot(1)),
          isSemantics(isFocused: true, hasFocusAction: true),
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle(const Duration(milliseconds: 100));
        expect(find.text(thirdHeadline), findsWidgets);

        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        expect(
          tester.getSemantics(play()),
          isSemantics(isFocused: true, hasFocusAction: true),
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pump();
        expect(pause(), findsOneWidget);
        await unmount(tester);
        semantics.dispose();
      });

      testWidgets('under reduced motion there is no pause button, and a dot '
          'still shows its slide', (tester) async {
        final semantics = tester.ensureSemantics();
        await pumpWelcome(tester, window, disableAnimations: true);
        expect(find.byType(WelcomeCarouselControls), findsOneWidget);
        expect(pause(), findsNothing);
        expect(play(), findsNothing);
        await tester.tap(dot(3));
        await tester.pump();
        expect(find.text(thirdHeadline), findsWidgets);
        await unmount(tester);
        semantics.dispose();
      });

      testWidgets('the next slide comes in by itself', (tester) async {
        await pumpWelcome(tester, window);
        expect(find.text(secondHeadline), findsNothing);
        await waitOneInterval(tester);
        expect(find.text(secondHeadline), findsWidgets);
        await unmount(tester);
      });

      testWidgets('the slide stays put when the platform disables '
          'animations', (tester) async {
        await pumpWelcome(tester, window, disableAnimations: true);
        await expectStill(tester);
        await unmount(tester);
      });

      testWidgets("the slide stays put under iOS's Reduce Motion, and moves "
          'again once it is turned off', (tester) async {
        addTearDown(
          tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
        );
        tester.platformDispatcher.accessibilityFeaturesTestValue =
            const FakeAccessibilityFeatures(reduceMotion: true);
        await pumpWelcome(tester, window);
        await expectStill(tester);

        tester.platformDispatcher.clearAccessibilityFeaturesTestValue();
        await tester.pump();
        await waitOneInterval(tester);
        expect(find.text(secondHeadline), findsWidgets);
        await unmount(tester);
      });

      testWidgets('a moving carousel stops when Reduce Motion is turned on', (
        tester,
      ) async {
        addTearDown(
          tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
        );
        await pumpWelcome(tester, window);
        tester.platformDispatcher.accessibilityFeaturesTestValue =
            const FakeAccessibilityFeatures(reduceMotion: true);
        await tester.pump();
        await expectStill(tester);
        await unmount(tester);
      });

      testWidgets('a still carousel can be swiped', (tester) async {
        await pumpWelcome(tester, window, disableAnimations: true);
        await swipeToNext(tester, window);
        expect(find.text(secondHeadline), findsWidgets);
        await unmount(tester);
      });
    });
  }
}
