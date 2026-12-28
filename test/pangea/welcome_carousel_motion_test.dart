import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:get_storage/get_storage.dart';

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/home/login_or_signup_view.dart';

/// #10334: the welcome carousel advances by itself every eight seconds, and
/// holds still for someone whose device asks for reduced motion (WCAG 2.2.2).
void main() {
  // A headline is drawn twice, an outline under a fill, so it is found as
  // more than one widget when its slide shows.
  const secondHeadline = 'Explore, play and learn';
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

  // The carousel's timer must not outlive the test.
  Future<void> unmount(WidgetTester tester) =>
      tester.pumpWidget(const SizedBox());

  for (final MapEntry(key: layout, value: window) in windows.entries) {
    group(layout, () {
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
        await tester.fling(
          find.byType(PageView),
          Offset(-window.width / 2, 0),
          1000,
        );
        await tester.pumpAndSettle(const Duration(milliseconds: 100));
        expect(find.text(secondHeadline), findsWidgets);
        await unmount(tester);
      });
    });
  }
}
