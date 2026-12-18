import 'dart:math';

import 'package:flutter/material.dart';

import 'package:fluffychat/config/pangea_colors.dart';

/// One activity goal's mark: a diamond drawn as a small progress surface — a
/// quiet grey while open, filling with gold from the bottom, all gold once
/// earned (#10084). Every goal row, the in-session goal header and its fly-in
/// use it, so a goal reads as one thing everywhere and never as a star (a
/// Mission), the double-ring stamp (a finished activity) or a sparkle (XP).
///
/// No outline. The gold is what has to be seen: it clears 3:1 against the
/// surface and a card in both themes, and against the grey in dark. The grey is not held to
/// that against the surface (decided 2026-12-18): what is still to earn is
/// listed in words in the goal list, so an unearned diamond is decoration.
/// In a part-filled diamond a slit of the surface separates the two.
///
/// The level is set by area, not height: a diamond is a point at the bottom,
/// so a tenth of its height holds a fiftieth of it and a small step would not
/// show.
class GoalDiamond extends StatelessWidget {
  final bool earned;
  final double size;

  /// How much of the diamond is gold, 0 to 1; null is all of an earned one
  /// and none of an open one.
  final double? fill;

  /// How far up the gold reaches, 0 to 1, in place of [fill]: what an
  /// animation moves, so the gold rises at a steady pace.
  final double? level;

  /// How far up the diamond the gold reaches when [share] of its area is
  /// gold, both 0 to 1.
  static double levelFor(double share) {
    final a = share.clamp(0.0, 1.0);
    return a <= 0.5 ? sqrt(a / 2) : 1 - sqrt((1 - a) / 2);
  }

  /// The gold; null uses the theme's mark gold.
  final Color? color;

  const GoalDiamond({
    required this.earned,
    required this.size,
    this.fill,
    this.level,
    this.color,
    super.key,
  });

  /// The colour of this diamond's outer shape in [theme]: the gold once
  /// earned, the grey while open.
  Color edgeIn(ThemeData theme) =>
      earned ? (color ?? theme.pangea.goldGraphic) : trackIn(theme);

  /// The gold share of this diamond.
  double get share => (fill ?? (earned ? 1.0 : 0.0)).clamp(0.0, 1.0);

  /// The gold this diamond draws in [theme]; none while nothing is gold. The
  /// mark gold: the bright gold in dark, a deeper one in light, where the
  /// bright gold would not show on the surface.
  Color? fillIn(ThemeData theme) =>
      (level ?? share) > 0 ? (color ?? theme.pangea.goldGraphic) : null;

  /// The grey of the unearned part: the track the Can-Do meters use, in
  /// both themes. The gold clears 3:1 against it in dark; in light it is
  /// 2.65:1, taken on 2026-12-18 over a paler grey that cleared 3:1 but
  /// could not be told from the surface or the current goal's highlight.
  static Color trackIn(ThemeData theme) => theme.colorScheme.outlineVariant;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return CustomPaint(
      size: Size.square(size),
      painter: _DiamondPainter(
        track: trackIn(theme),
        fill: fillIn(theme),
        level: level ?? levelFor(share),
      ),
    );
  }
}

class _DiamondPainter extends CustomPainter {
  /// The unearned part.
  final Color track;
  final Color? fill;

  /// How far up the gold reaches, 0 to 1.
  final double level;

  _DiamondPainter({
    required this.track,
    required this.fill,
    required this.level,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final stroke = (size.shortestSide * 0.12).clamp(1.0, 3.0);
    final inset = stroke / 2 + size.width * 0.08;
    final path = Path()
      ..moveTo(size.width / 2, stroke / 2)
      ..lineTo(size.width - inset, size.height / 2)
      ..lineTo(size.width / 2, size.height - stroke / 2)
      ..lineTo(inset, size.height / 2)
      ..close();
    final fill = this.fill;
    final gold = fill != null && level > 0;
    final line = size.height * (1 - level);
    // The slit between gold and grey, only where both show.
    final slit = gold && level < 1 ? max(1.5, size.height * 0.07) : 0.0;
    if (!gold || level < 1) {
      _soft(
        canvas,
        path,
        track,
        stroke,
        Rect.fromLTRB(0, 0, size.width, gold ? line - slit / 2 : size.height),
      );
    }
    if (!gold) return;
    _soft(
      canvas,
      path,
      fill,
      stroke,
      Rect.fromLTRB(
        0,
        level < 1 ? line + slit / 2 : 0.0,
        size.width,
        size.height,
      ),
    );
  }

  /// Fills and round-strokes [path] in one colour inside [clip], so the
  /// corners are soft without an outline.
  void _soft(Canvas canvas, Path path, Color color, double stroke, Rect clip) {
    canvas.save();
    canvas.clipRect(clip);
    canvas.drawPath(path, Paint()..color = color);
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke
        ..strokeJoin = StrokeJoin.round
        ..color = color,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _DiamondPainter old) =>
      old.track != track || old.fill != fill || old.level != level;
}
