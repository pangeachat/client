import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'package:material_symbols_icons/symbols.dart';

import 'package:fluffychat/config/pangea_colors.dart';
import 'package:fluffychat/features/quests/quest_progression_resolver.dart';
import 'package:fluffychat/routes/world/xp_border_painter.dart';

/// The colours of a Mission's XP meter, shared by every surface that draws
/// one (the course page's Mission card bar, the Learning Objectives list and
/// detail rings): deep gold for conversation, pale gold for practice — apart
/// by lightness rather than hue alone — on one shared track (#9559).
class MissionRingPalette {
  final Color track;
  final Color conversation;
  final Color practice;

  const MissionRingPalette._({
    required this.track,
    required this.conversation,
    required this.practice,
  });

  /// Practice's icon, on its card and its buttons.
  static const IconData practiceIcon = Symbols.fitness_center;

  factory MissionRingPalette.of(BuildContext context) {
    final theme = Theme.of(context);
    return MissionRingPalette._(
      // The level ring's own unfilled colour (XpBorderPainter.trackColorFor),
      // so every XP meter rides the same track.
      track: theme.pangea.goldTrack,
      conversation: XpBorderPainter.arcColorFor(theme),
      practice: theme.pangea.goldFixed,
    );
  }

  /// A Mission's meter: its conversation XP (typed and spoken messages, and
  /// goals) then its practice XP, each as its share of what the course asks
  /// for. A complete Mission's is full even when its XP has since fallen below
  /// that (#10086): the two shares then fill it between them. Empty before its
  /// progress is known.
  List<MissionXpRingSegment> segmentsFor(MissionProgress? progress) {
    if (progress == null) return const [];
    final MissionProgress(:breakdown, :threshold, :xp, :satisfied) = progress;
    final whole = satisfied ? math.min(threshold, xp) : threshold;
    // Complete, with none of its XP left to share.
    if (whole <= 0) {
      return [MissionXpRingSegment(fraction: 1.0, color: conversation)];
    }
    return [
      MissionXpRingSegment(
        fraction: breakdown.conversation / whole,
        color: conversation,
      ),
      MissionXpRingSegment(
        fraction: breakdown.practice / whole,
        color: practice,
      ),
    ];
  }

  /// The whole of a Can-Do's meter as one share of what the course asks for,
  /// for [MissionXpBar]'s single fill. Zero before its progress is known.
  double fractionFor(MissionProgress? progress) => segmentsFor(
    progress,
  ).fold<double>(0.0, (sum, segment) => sum + segment.fraction).clamp(0.0, 1.0);
}

/// One XP source's colour key — a dot in that source's gold, outlined so
/// the pale gold reads on any surface. Beside the source's name in every
/// Mission meter's legend.
class MissionXpSwatch extends StatelessWidget {
  final Color color;
  final double size;

  const MissionXpSwatch({required this.color, this.size = 9.0, super.key});

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      color: color,
      shape: BoxShape.circle,
      border: Border.all(color: Theme.of(context).colorScheme.outline),
    ),
  );
}

/// One coloured run of a [MissionXpRing]: its share of the threshold.
class MissionXpRingSegment {
  final double fraction;
  final Color color;

  const MissionXpRingSegment({required this.fraction, required this.color});
}

/// A ring that fills clockwise from the top with [segments] laid end to end
/// over a [trackColor] track. The segments are clamped so together they never
/// pass a full turn; thin [gapColor] cuts between them keep neighbouring
/// shades apart when they sit close in lightness.
class MissionXpRing extends StatelessWidget {
  final double size;
  final double strokeWidth;
  final List<MissionXpRingSegment> segments;
  final Color trackColor;
  final Color gapColor;
  final Widget? child;

  const MissionXpRing({
    required this.size,
    required this.strokeWidth,
    required this.segments,
    required this.trackColor,
    required this.gapColor,
    this.child,
    super.key,
  });

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: size,
    child: CustomPaint(
      painter: _MissionXpRingPainter(
        strokeWidth: strokeWidth,
        segments: segments,
        trackColor: trackColor,
        gapColor: gapColor,
      ),
      child: Center(child: child),
    ),
  );
}

class _MissionXpRingPainter extends CustomPainter {
  final double strokeWidth;
  final List<MissionXpRingSegment> segments;
  final Color trackColor;
  final Color gapColor;

  _MissionXpRingPainter({
    required this.strokeWidth,
    required this.segments,
    required this.trackColor,
    required this.gapColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Rect.fromCircle(
      center: size.center(Offset.zero),
      radius: (size.shortestSide - strokeWidth) / 2,
    );
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth;
    canvas.drawArc(rect, 0, 2 * math.pi, false, paint..color = trackColor);

    var start = -math.pi / 2;
    var remaining = 1.0;
    final drawn = <double>[];
    for (final segment in segments) {
      final fraction = segment.fraction.clamp(0.0, remaining);
      if (fraction <= 0) continue;
      final sweep = fraction * 2 * math.pi;
      canvas.drawArc(rect, start, sweep, false, paint..color = segment.color);
      start += sweep;
      remaining -= fraction;
      drawn.add(start);
    }
    // Cuts between neighbouring segments (not after the last one, unless the
    // ring is full and the last meets a different first). A ring one segment
    // fills alone is closed — no seam at the top.
    if (drawn.length > 1) {
      final cuts = remaining <= 0 ? drawn : drawn.sublist(0, drawn.length - 1);
      final cut = Paint()
        ..color = gapColor
        ..strokeWidth = 2.0;
      final inner = rect.width / 2 - strokeWidth / 2;
      final outer = rect.width / 2 + strokeWidth / 2;
      for (final angle in cuts) {
        final dir = Offset(math.cos(angle), math.sin(angle));
        canvas.drawLine(
          rect.center + dir * inner,
          rect.center + dir * outer,
          cut,
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant _MissionXpRingPainter old) =>
      old.strokeWidth != strokeWidth ||
      old.trackColor != trackColor ||
      old.gapColor != gapColor ||
      old.segments.length != segments.length ||
      [
        for (var i = 0; i < segments.length; i++)
          old.segments[i].fraction != segments[i].fraction ||
              old.segments[i].color != segments[i].color,
      ].any((changed) => changed);
}
