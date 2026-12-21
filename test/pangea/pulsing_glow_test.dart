import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/pangea/common/widgets/pulsing_glow.dart';

/// Pins the "tap me" glow (#10003): a short run that stops by default (#9003,
/// WCAG 2.2.2), a continuous one that pulses until switched off, every glow
/// still under reduced motion, and all of them on one clock (#8970).
void main() {
  /// The glow painted around the [PulsingGlow] with [key], or null when it is
  /// not glowing.
  PulsingGlowPainter? glowOf(WidgetTester tester, [Key? key]) {
    final paint = tester.widget<CustomPaint>(
      find
          .descendant(
            of: key == null ? find.byType(PulsingGlow) : find.byKey(key),
            matching: find.byType(CustomPaint),
          )
          .first,
    );
    return paint.painter as PulsingGlowPainter?;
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

  test('paints the ring outside the outline and nothing inside it', () {
    const size = Size(40.0, 20.0);
    final radius = BorderRadius.circular(6.0);
    final painter = PulsingGlowPainter(
      progress: 0.5,
      color: const Color(0xFF6750A4),
      borderRadius: radius,
    );
    final canvas = _RecordingCanvas();
    painter.paint(canvas, size);

    final outline = radius.toRRect(Offset.zero & size);
    expect(canvas.rings, hasLength(1));
    expect(canvas.rings.single.inner, outline);
    expect(canvas.rings.single.outer, outline.inflate(painter.spread));
    expect(canvas.rings.single.paint.color.a, closeTo(painter.opacity, 1e-3));
  });

  testWidgets('a short run stops after its pulses and stays stopped', (
    tester,
  ) async {
    await tester.pumpWidget(harness());
    await tester.pump(); // The clock's first tick.

    await tester.pump(pulse ~/ 2);
    final glow = glowOf(tester)!;
    expect(glow.spread, greaterThan(0.0), reason: 'spreading outward');
    expect(glow.opacity, greaterThan(0.0));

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
    expect(glowOf(tester)!.spread, greaterThan(0.0));

    await tester.pumpWidget(harness(continuous: true, enabled: false));
    await tester.pump(pulse);
    expect(glowOf(tester), isNull);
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
    expect(glowOf(tester)!.color, primary);

    const lavender = Color(0xFFD0BCFF);
    await tester.pumpWidget(
      const MaterialApp(
        home: Center(
          child: PulsingGlow(
            color: lavender,
            child: SizedBox.square(dimension: 10.0),
          ),
        ),
      ),
    );
    await tester.pump(pulse ~/ 4);
    expect(glowOf(tester)!.color, lavender);

    await tester.pumpWidget(const SizedBox.shrink());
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
    expect(first.spread, greaterThan(0.0), reason: 'mid-pulse');
    expect(glowOf(tester, const Key('second'))!.progress, first.progress);

    await tester.pump(const Duration(milliseconds: 1500));
    expect(
      glowOf(tester, const Key('second'))!.progress,
      glowOf(tester, const Key('first'))!.progress,
    );

    await tester.pumpWidget(const SizedBox.shrink());
  });
}

/// Records the rings a [PulsingGlowPainter] draws; any other draw call fails
/// the test, so a fill inside the outline cannot slip in.
class _RecordingCanvas implements Canvas {
  final rings = <({RRect outer, RRect inner, Paint paint})>[];

  @override
  void drawDRRect(RRect outer, RRect inner, Paint paint) =>
      rings.add((outer: outer, inner: inner, paint: paint));

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnsupportedError('unexpected ${invocation.memberName}');
}
