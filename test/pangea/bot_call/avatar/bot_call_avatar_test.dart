import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/features/bot/widgets/bot_face_svg.dart';
import 'package:fluffychat/features/bot_call/bot_call_avatar.dart';

/// Pumps fixed steps only: a Rive face never settles under `flutter test`.
Future<void> _run(WidgetTester tester, Duration total) async {
  const step = Duration(milliseconds: 16);
  for (var t = Duration.zero; t < total; t += step) {
    await tester.pump(step);
  }
}

void main() {
  final bot = ValueNotifier<double>(0);
  final mic = ValueNotifier<double>(0);

  Widget host(
    BotCallAvatarPhase phase, {
    bool still = false,
    double size = 140,
  }) => MaterialApp(
    home: MediaQuery(
      data: MediaQueryData(disableAnimations: still),
      child: Center(
        child: BotCallAvatar(
          phase: phase,
          botLevel: bot,
          micLevel: mic,
          size: size,
        ),
      ),
    ),
  );

  for (final still in [false, true]) {
    testWidgets('runs through every state (reduce motion: $still)', (
      tester,
    ) async {
      bot.value = 0;
      mic.value = 0;
      await tester.pumpWidget(
        host(BotCallAvatarPhase.connecting, still: still),
      );
      await _run(tester, const Duration(milliseconds: 300));

      // Connects: the happy beat, then rests.
      await tester.pumpWidget(host(BotCallAvatarPhase.live, still: still));
      await _run(tester, const Duration(milliseconds: 1200));

      // The bot talks, in 100 ms steps as the connection reports.
      for (var i = 0; i < 10; i++) {
        bot.value = i.isEven ? 0.2 : 0.05;
        await _run(tester, const Duration(milliseconds: 100));
      }
      bot.value = 0;

      // The learner talks.
      for (var i = 0; i < 10; i++) {
        mic.value = i.isEven ? 0.15 : 0.03;
        await _run(tester, const Duration(milliseconds: 100));
      }
      mic.value = 0;

      await tester.pumpWidget(
        host(BotCallAvatarPhase.reconnecting, still: still),
      );
      await _run(tester, const Duration(milliseconds: 400));
      await tester.pumpWidget(
        host(BotCallAvatarPhase.ended, still: still, size: 96),
      );
      await _run(tester, const Duration(milliseconds: 400));

      expect(tester.takeException(), isNull);
      expect(find.byType(BotCallAvatar), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });
  }

  // Android's dynamic colour can hand the app a grey scheme; the mascot in a
  // call stays the brand purple whatever the theme.
  for (final brightness in Brightness.values) {
    testWidgets('the mascot is the brand purple in a $brightness grey theme', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(
            colorScheme: ColorScheme.fromSeed(
              seedColor: const Color(0xFF808080),
              brightness: brightness,
              dynamicSchemeVariant: DynamicSchemeVariant.monochrome,
            ),
          ),
          home: Center(
            child: BotCallAvatar(
              phase: BotCallAvatarPhase.live,
              botLevel: bot,
              micLevel: mic,
            ),
          ),
        ),
      );
      await _run(tester, const Duration(milliseconds: 100));
      final face = tester.widget<BotFace>(find.byType(BotFace));
      expect(face.forceColor, const Color(0xFF8560E0));
      await tester.pumpWidget(const SizedBox());
    });
  }

  // iOS Reduce Motion reaches Flutter only as an accessibility feature, not
  // through MediaQuery (#10243).
  testWidgets('iOS Reduce Motion holds the face still, and follows the '
      'setting as it changes', (tester) async {
    bot.value = 0;
    mic.value = 0;
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(reduceMotion: true);

    Matrix4 pose() => tester
        .widget<Transform>(
          find.ancestor(
            of: find.byType(BotFace),
            matching: find.byType(Transform),
          ),
        )
        .transform;

    BotFace face() => tester.widget<BotFace>(find.byType(BotFace));

    // Connecting, the face looks slowly around; held still, it doesn't, and
    // it is the still picture, not the animation with its own idle loop.
    await tester.pumpWidget(host(BotCallAvatarPhase.connecting));
    expect(face().animate, isFalse);
    expect(face().forceColor, BotCallAvatar.brandPurple);
    for (var i = 0; i < 4; i++) {
      await _run(tester, const Duration(milliseconds: 400));
      expect(pose(), Matrix4.identity());
    }

    // Turned off mid-call, the face moves again, animated, and comes alive
    // in place rather than dropping in as if the call had just opened.
    tester.platformDispatcher.clearAccessibilityFeaturesTestValue();
    await _run(tester, const Duration(milliseconds: 900));
    expect(pose(), isNot(Matrix4.identity()));
    expect(face().animate, isTrue);
    expect(face().playEntrance, isFalse);

    // Turned back on, it settles at once, on the still picture again.
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(reduceMotion: true);
    await _run(tester, const Duration(milliseconds: 32));
    expect(pose(), Matrix4.identity());
    expect(face().animate, isFalse);

    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  // The face's own idle loop runs as long as its animation does, so reduced
  // motion shows the still picture instead (#10243).
  for (final still in [false, true]) {
    final face = still ? 'is the still picture' : 'animates and drops in';
    testWidgets('the face $face (reduce motion: $still)', (tester) async {
      await tester.pumpWidget(
        host(BotCallAvatarPhase.connecting, still: still),
      );
      final botFace = tester.widget<BotFace>(find.byType(BotFace));
      expect(botFace.animate, !still);
      expect(botFace.playEntrance, isTrue);
      await _run(tester, const Duration(milliseconds: 100));
      await tester.pumpWidget(const SizedBox());
    });
  }

  // Reconnecting dims the purple, still picture included.
  testWidgets('the still face wears the reconnecting purple', (tester) async {
    await tester.pumpWidget(host(BotCallAvatarPhase.reconnecting, still: true));
    expect(
      tester.widget<BotFace>(find.byType(BotFace)).forceColor,
      BotCallAvatar.mutedPurple,
    );
    await _run(tester, const Duration(milliseconds: 100));
    await tester.pumpWidget(const SizedBox());
  });
}
