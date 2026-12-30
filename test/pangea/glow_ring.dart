import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/pangea/common/widgets/pulsing_glow.dart';

/// What a [PulsingGlow] paints at this moment: a ring from the glowing
/// child's outline, [inner], out to [outer].
class GlowRing {
  final RRect outer;
  final RRect inner;
  final Color color;

  const GlowRing._(this.outer, this.inner, this.color);

  /// How far past the child's outline the ring reaches.
  double get spread => (outer.width - inner.width) / 2;

  /// The ring the first [PulsingGlow] under [glow] (any glow when null) paints
  /// now, or null when it is not glowing. Fails the test when the glow paints
  /// anything but that one ring.
  static GlowRing? of(WidgetTester tester, [Finder? glow]) {
    final box = tester.renderObject<RenderCustomPaint>(
      find
          .descendant(
            of: glow ?? find.byType(PulsingGlow),
            matching: find.byType(CustomPaint),
          )
          .first,
    );
    final painter = box.painter;
    if (painter == null) return null;

    final canvas = TestRecordingCanvas();
    painter.paint(canvas, box.size);
    final call = canvas.invocations.single.invocation;
    expect(call.memberName, #drawDRRect, reason: 'only a ring is painted');
    final args = call.positionalArguments;
    return GlowRing._(
      args[0] as RRect,
      args[1] as RRect,
      (args[2] as Paint).color,
    );
  }
}
