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
}
