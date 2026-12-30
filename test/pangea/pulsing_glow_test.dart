import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/pangea/common/widgets/pulsing_glow.dart';
import 'glow_ring.dart';

/// Pins the "tap me" glow (#10003): a short run that stops by default (#9003,
/// WCAG 2.2.2), a continuous one that pulses until switched off, every glow
/// still under reduced motion, and all of them on one clock (#8970).
void main() {
  Widget harness({
    bool enabled = true,
    bool continuous = false,
    bool disableAnimations = false,
    bool onScreen = true,
    Color? color,
    BorderRadius? borderRadius,
    Size size = const Size.square(10.0),
  }) => MaterialApp(
    home: MediaQuery(
      data: MediaQueryData(disableAnimations: disableAnimations),
      child: TickerMode(
        enabled: onScreen,
        child: Center(
          child: PulsingGlow(
            enabled: enabled,
            continuous: continuous,
            color: color,
            borderRadius: borderRadius,
            child: SizedBox.fromSize(size: size),
          ),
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

  testWidgets('paints a ring out from the outline and nothing inside it', (
    tester,
  ) async {
    const size = Size(40.0, 20.0);
    final radius = BorderRadius.circular(6.0);
    await tester.pumpWidget(harness(size: size, borderRadius: radius));
    await tester.pump();
    await tester.pump(pulse ~/ 2);

    final ring = GlowRing.of(tester)!;
    expect(ring.inner, radius.toRRect(Offset.zero & size));
    expect(ring.spread, inExclusiveRange(0.0, PulsingGlow.maxSpread));
    expect(ring.color.a, inExclusiveRange(0.0, PulsingGlow.maxOpacity));

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a short run stops after its pulses and stays stopped', (
    tester,
  ) async {
    await tester.pumpWidget(harness());
    await tester.pump(); // The clock's first tick.

    await tester.pump(pulse ~/ 2);
    expect(GlowRing.of(tester)!.spread, greaterThan(0.0));

    await tester.pump(PulsingGlow.runDuration);
    expect(GlowRing.of(tester), isNull);

    await tester.pump(const Duration(seconds: 10));
    expect(GlowRing.of(tester), isNull);
    expect(tester.binding.hasScheduledFrame, isFalse, reason: 'clock idle');

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('turning back on starts a fresh run', (tester) async {
    await tester.pumpWidget(harness());
    await tester.pump();
    await tester.pump(PulsingGlow.runDuration + pulse);
    expect(GlowRing.of(tester), isNull);

    await tester.pumpWidget(harness(enabled: false));
    await tester.pumpWidget(harness());
    await tester.pump();
    await tester.pump(pulse ~/ 2);
    expect(GlowRing.of(tester), isNotNull);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a glow stops off screen and runs again when it comes back', (
    tester,
  ) async {
    await tester.pumpWidget(harness());
    await tester.pump();
    await tester.pump(PulsingGlow.runDuration + pulse);
    expect(GlowRing.of(tester), isNull, reason: 'its run is over');

    await tester.pumpWidget(harness(onScreen: false));
    await tester.pump(pulse);
    expect(tester.binding.hasScheduledFrame, isFalse, reason: 'clock idle');

    await tester.pumpWidget(harness());
    await tester.pump();
    await tester.pump(pulse ~/ 2);
    expect(GlowRing.of(tester), isNotNull);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a continuous glow pulses until it is switched off', (
    tester,
  ) async {
    await tester.pumpWidget(harness(continuous: true));
    await tester.pump();
    await tester.pump(PulsingGlow.runDuration * 4 + pulse ~/ 2);
    expect(GlowRing.of(tester)!.spread, greaterThan(0.0));

    await tester.pumpWidget(harness(continuous: true, enabled: false));
    await tester.pump(pulse);
    expect(GlowRing.of(tester), isNull);
    expect(tester.binding.hasScheduledFrame, isFalse, reason: 'clock idle');
  });

  testWidgets('glows in the theme primary unless given a colour', (
    tester,
  ) async {
    await tester.pumpWidget(harness());
    await tester.pump();
    await tester.pump(pulse ~/ 2);
    final primary = Theme.of(
      tester.element(find.byType(PulsingGlow)),
    ).colorScheme.primary;
    expect(
      GlowRing.of(tester)!.color.withValues(alpha: 1.0),
      isSameColorAs(primary),
    );

    const lavender = Color(0xFFD0BCFF);
    await tester.pumpWidget(harness(color: lavender));
    await tester.pump(pulse ~/ 4);
    expect(
      GlowRing.of(tester)!.color.withValues(alpha: 1.0),
      isSameColorAs(lavender),
    );

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets("Android's and the web's reduced motion keep every glow still", (
    tester,
  ) async {
    await tester.pumpWidget(harness(continuous: true, disableAnimations: true));
    await tester.pump();
    await tester.pump(pulse ~/ 2);
    expect(GlowRing.of(tester), isNull);
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  testWidgets("iOS's Reduce Motion stills a glow until it is turned off", (
    tester,
  ) async {
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await tester.pumpWidget(harness(continuous: true));
    await tester.pump();
    await tester.pump(pulse ~/ 2);
    expect(GlowRing.of(tester), isNotNull);

    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(reduceMotion: true);
    await tester.pump();
    expect(GlowRing.of(tester), isNull);
    await tester.pump(pulse);
    expect(tester.binding.hasScheduledFrame, isFalse, reason: 'clock idle');

    tester.platformDispatcher.clearAccessibilityFeaturesTestValue();
    await tester.pump();
    await tester.pump(pulse ~/ 2);
    expect(GlowRing.of(tester), isNotNull);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a running glow lets taps through, as a still one does', (
    tester,
  ) async {
    var tapsBehind = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Stack(
          children: [
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => tapsBehind++,
              child: const SizedBox.expand(),
            ),
            const Center(
              child: PulsingGlow(
                continuous: true,
                child: SizedBox.square(dimension: 40.0),
              ),
            ),
          ],
        ),
      ),
    );
    await tester.pump();
    await tester.pump(pulse ~/ 2);
    expect(GlowRing.of(tester), isNotNull);

    await tester.tap(find.byType(PulsingGlow), warnIfMissed: false);
    await tester.pump();
    expect(tapsBehind, 1);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a glow that turns on mid-pulse joins its neighbour in phase', (
    tester,
  ) async {
    const first = Key('first');
    const second = Key('second');
    Widget pair({required bool secondOn}) => MaterialApp(
      home: Row(
        children: [
          const PulsingGlow(
            key: first,
            continuous: true,
            child: SizedBox.square(dimension: 10.0),
          ),
          PulsingGlow(
            key: second,
            enabled: secondOn,
            continuous: true,
            child: const SizedBox.square(dimension: 10.0),
          ),
        ],
      ),
    );

    await tester.pumpWidget(pair(secondOn: false));
    await tester.pump(const Duration(milliseconds: 350));
    expect(GlowRing.of(tester, find.byKey(second)), isNull);

    await tester.pumpWidget(pair(secondOn: true));
    await tester.pump(const Duration(milliseconds: 150));
    final firstRing = GlowRing.of(tester, find.byKey(first))!;
    final secondRing = GlowRing.of(tester, find.byKey(second))!;
    expect(firstRing.spread, greaterThan(0.0), reason: 'mid-pulse');
    expect(secondRing.spread, firstRing.spread);
    expect(secondRing.color, firstRing.color);

    await tester.pump(const Duration(milliseconds: 1500));
    expect(
      GlowRing.of(tester, find.byKey(second))!.spread,
      GlowRing.of(tester, find.byKey(first))!.spread,
    );

    await tester.pumpWidget(const SizedBox.shrink());
  });
}
