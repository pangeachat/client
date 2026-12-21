import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/pangea/common/widgets/pulsing_glow.dart';

/// Pins the "tap me" glow (#10003): a short run that stops by default (#9003,
/// WCAG 2.2.2), a continuous one that pulses until switched off, every glow
/// still under reduced motion, and all of them on one clock (#8970).
void main() {
  /// The glow's shadow under the [PulsingGlow] with [key], or null when it is
  /// not glowing.
  BoxShadow? glowOf(WidgetTester tester, [Key? key]) {
    final box = tester.widget<DecoratedBox>(
      find
          .descendant(
            of: key == null ? find.byType(PulsingGlow) : find.byKey(key),
            matching: find.byType(DecoratedBox),
          )
          .first,
    );
    return (box.decoration as BoxDecoration).boxShadow?.single;
  }

  Widget harness({
    bool enabled = true,
    bool continuous = false,
    bool reduceMotion = false,
  }) => MaterialApp(
    home: MediaQuery(
      data: MediaQueryData(disableAnimations: reduceMotion),
      child: Center(
        child: PulsingGlow(
          enabled: enabled,
          continuous: continuous,
          child: const SizedBox.square(dimension: 10.0),
        ),
      ),
    ),
  );

  const pulse = PulsingGlow.pulseDuration;

  test('a run ends inside the five seconds WCAG 2.2.2 allows', () {
    expect(PulsingGlow.runDuration, lessThan(const Duration(seconds: 5)));
  });

  test('each pulse spreads outward and fades as it goes', () {
    expect(PulsingGlow.pulseProgress(Duration.zero), 0.0);
    final mid = PulsingGlow.pulseProgress(pulse ~/ 2);
    expect(mid, inExclusiveRange(0.0, 1.0));
    expect(PulsingGlow.pulseProgress(pulse + pulse ~/ 2), mid);
  });

  testWidgets('a short run stops after its pulses and stays stopped', (
    tester,
  ) async {
    await tester.pumpWidget(harness());
    await tester.pump(); // The clock's first tick.

    await tester.pump(pulse ~/ 2);
    final glow = glowOf(tester)!;
    expect(glow.spreadRadius, greaterThan(0.0), reason: 'spreading outward');
    expect(glow.color.a, greaterThan(0.0));

    await tester.pump(PulsingGlow.runDuration);
    expect(glowOf(tester), isNull);

    await tester.pump(const Duration(seconds: 10));
    expect(glowOf(tester), isNull);
    expect(tester.binding.hasScheduledFrame, isFalse, reason: 'clock idle');

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('turning back on starts a fresh run', (tester) async {
    await tester.pumpWidget(harness());
    await tester.pump();
    await tester.pump(PulsingGlow.runDuration + pulse);
    expect(glowOf(tester), isNull);

    await tester.pumpWidget(harness(enabled: false));
    await tester.pumpWidget(harness());
    await tester.pump();
    await tester.pump(pulse ~/ 2);
    expect(glowOf(tester), isNotNull);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a continuous glow pulses until it is switched off', (
    tester,
  ) async {
    await tester.pumpWidget(harness(continuous: true));
    await tester.pump();
    await tester.pump(PulsingGlow.runDuration * 4 + pulse ~/ 2);
    expect(glowOf(tester)!.spreadRadius, greaterThan(0.0));

    await tester.pumpWidget(harness(continuous: true, enabled: false));
    await tester.pump(pulse);
    expect(glowOf(tester), isNull);
    expect(tester.binding.hasScheduledFrame, isFalse, reason: 'clock idle');
  });

  testWidgets('reduced motion keeps every glow still', (tester) async {
    await tester.pumpWidget(harness(continuous: true, reduceMotion: true));
    await tester.pump();
    await tester.pump(pulse ~/ 2);
    expect(glowOf(tester), isNull);
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  testWidgets('a glow that turns on mid-pulse joins its neighbour in phase', (
    tester,
  ) async {
    Widget pair({required bool second}) => MaterialApp(
      home: Row(
        children: [
          const PulsingGlow(
            key: Key('first'),
            continuous: true,
            child: SizedBox.square(dimension: 10.0),
          ),
          PulsingGlow(
            key: const Key('second'),
            enabled: second,
            continuous: true,
            child: const SizedBox.square(dimension: 10.0),
          ),
        ],
      ),
    );

    await tester.pumpWidget(pair(second: false));
    await tester.pump(const Duration(milliseconds: 350));
    expect(glowOf(tester, const Key('second')), isNull);

    await tester.pumpWidget(pair(second: true));
    await tester.pump(const Duration(milliseconds: 150));
    final first = glowOf(tester, const Key('first'))!;
    expect(first.spreadRadius, greaterThan(0.0), reason: 'mid-pulse');
    expect(glowOf(tester, const Key('second')), first);

    await tester.pump(const Duration(milliseconds: 1500));
    expect(
      glowOf(tester, const Key('second')),
      glowOf(tester, const Key('first')),
    );

    await tester.pumpWidget(const SizedBox.shrink());
  });
}
