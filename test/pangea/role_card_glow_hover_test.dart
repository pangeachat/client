import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/widgets/pulsing_glow.dart';
import 'package:fluffychat/routes/chat/activity_sessions/activity_participant_indicator.dart';

/// Pins #9220: resting the pointer on a pulsing role card must not change
/// what any card on the page does, and #10003: the cards keep pulsing until a
/// role is picked, since picking one is all the page waits on.
///
/// Hover used to switch the hovered card's pulse off, so the pointer leaving
/// restarted that card's pulse against its neighbour's, and the learner
/// watched one card flash alone.
void main() {
  const a = Key('role-card-a');
  const b = Key('role-card-b');

  /// How far through its pulse the glow around the card with this [key] is,
  /// or null when the card isn't glowing.
  double? glowOf(WidgetTester tester, Key key) {
    final paint = tester.widget<CustomPaint>(
      find
          .descendant(
            of: find.descendant(
              of: find.byKey(key),
              matching: find.byType(PulsingGlow),
            ),
            matching: find.byType(CustomPaint),
          )
          .first,
    );
    return (paint.painter as PulsingGlowPainter?)?.progress;
  }

  Widget harness({bool shimmer = true}) => MaterialApp(
    locale: const Locale('en'),
    localizationsDelegates: L10n.localizationsDelegates,
    supportedLocales: L10n.supportedLocales,
    home: Scaffold(
      body: Row(
        children: [
          Expanded(
            child: ActivityParticipantIndicator(
              key: a,
              name: 'A',
              shimmer: shimmer,
            ),
          ),
          Expanded(
            child: ActivityParticipantIndicator(
              key: b,
              name: 'B',
              shimmer: shimmer,
            ),
          ),
        ],
      ),
    ),
  );

  testWidgets('a hovered role card pulses in step, until a role is picked', (
    tester,
  ) async {
    // A fraction of a pulse, so every frame of the walk below lands somewhere
    // different in the cycle.
    const step = Duration(milliseconds: 250);

    await tester.pumpWidget(harness());
    await tester.pump(); // The shared clock's first tick.
    await tester.pump(step);
    await tester.pump(step);

    final pointer = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await pointer.addPointer(location: Offset.zero);
    addTearDown(pointer.removePointer);

    // The pointer comes to rest on one card partway through a pulse — the
    // report's gesture.
    await pointer.moveTo(tester.getCenter(find.byKey(a)));

    // Walk well past the length of a short run.
    final frames =
        PulsingGlow.runDuration.inMicroseconds * 2 ~/ step.inMicroseconds;
    for (var frame = 0; frame <= frames; frame++) {
      await tester.pump(step);
      expect(
        glowOf(tester, a),
        glowOf(tester, b),
        reason:
            'the hovered card must read the same as its neighbour on every '
            'frame — frame $frame',
      );
    }

    await pointer.moveTo(Offset.zero);
    await tester.pump();
    await tester.pump(step);
    expect(glowOf(tester, a), isNotNull, reason: 'still waiting on a pick');
    expect(glowOf(tester, a), glowOf(tester, b));

    // A role picked: every card goes still.
    await tester.pumpWidget(harness(shimmer: false));
    await tester.pump(step);
    expect(glowOf(tester, a), isNull);
    expect(glowOf(tester, b), isNull);
    expect(tester.binding.hasScheduledFrame, isFalse, reason: 'clock idle');
  });
}
