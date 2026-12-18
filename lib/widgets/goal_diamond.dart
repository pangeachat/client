import 'dart:math';

import 'package:flutter/material.dart';

import 'package:fluffychat/config/pangea_colors.dart';

/// One activity goal's mark: a diamond — gold and filled once earned, an
/// outline while open. Every goal row, the in-session goal header and its
/// fly-in use it, so a goal reads as one thing everywhere and
/// never as a star (a Mission), the double-ring stamp (a finished activity) or
/// a sparkle (XP).
///
/// The earned diamond fills with the bright gold and edges in [color] (the
/// darker mark gold by default), so it clears 3:1 on a light surface while the
/// fill stays bright. An open one is the outline alone, in `onSurfaceVariant`.
///
/// An open goal in progress fills from the bottom to [fill] (#10084). The
/// level is set by area, not height: a diamond is a point at the bottom, so
/// a tenth of its height holds a fiftieth of it and a small step would not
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

  /// The edge of an earned diamond; null uses the theme's mark gold.
  final Color? color;

  /// Drawn as a progress surface (#10084): no outline, a neutral grey for
  /// the whole diamond, and the bright gold filling it.
  final bool asProgress;

  const GoalDiamond({
    required this.earned,
    required this.size,
    this.fill,
    this.level,
    this.color,
    this.asProgress = false,
    super.key,
  });

  /// The edge this diamond draws in [theme].
  Color edgeIn(ThemeData theme) => earned
      ? (color ?? theme.pangea.goldGraphic)
      : theme.colorScheme.onSurfaceVariant;

  /// The gold share of this diamond.
  double get share => (fill ?? (earned ? 1.0 : 0.0)).clamp(0.0, 1.0);

  /// The fill this diamond draws in [theme]; none while nothing is gold.
  Color? fillIn(ThemeData theme) =>
      (level ?? share) > 0 ? theme.pangea.goldFixedDim : null;

  /// The unfilled colour of a progress diamond: a neutral grey between the
  /// scheme's outline tones, so gold only ever means earned (#10084). It
  /// clears 3:1 against both the surface and the bright gold in each theme.
  static Color trackIn(ThemeData theme) {
    final scheme = theme.colorScheme;
    return theme.brightness == Brightness.light
        ? Color.lerp(scheme.outline, scheme.onSurfaceVariant, 0.47)!
        : Color.lerp(scheme.outlineVariant, scheme.outline, 0.45)!;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return CustomPaint(
      size: Size.square(size),
      painter: _DiamondPainter(
        edge: edgeIn(theme),
        fill: fillIn(theme),
        track: asProgress ? trackIn(theme) : null,
        level: level ?? levelFor(share),
      ),
    );
  }
}

class _DiamondPainter extends CustomPainter {
  final Color edge;
  final Color? fill;

  /// The whole diamond's colour under the fill; with it, no edge is drawn.
  final Color? track;

  /// How far up the gold reaches, 0 to 1.
  final double level;

  _DiamondPainter({
    required this.edge,
    required this.fill,
    required this.level,
    this.track,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final stroke = (size.shortestSide * 0.12).clamp(1.0, 3.0);
    // A slightly tall diamond inset by half the stroke so the edge isn't
    // clipped.
    final inset = stroke / 2 + size.width * 0.08;
    final path = Path()
      ..moveTo(size.width / 2, stroke / 2)
      ..lineTo(size.width - inset, size.height / 2)
      ..lineTo(size.width / 2, size.height - stroke / 2)
      ..lineTo(inset, size.height / 2)
      ..close();
    final track = this.track;
    final fill = this.fill;
    if (track != null) {
      // A progress surface has no edge, so each colour is stroked with a
      // round join as well as filled: the corners keep the soft silhouette
      // the outlined diamond has.
      _soft(canvas, path, track, stroke);
      if (fill != null && level > 0) {
        canvas.save();
        if (level < 1) {
          canvas.clipRect(
            Rect.fromLTRB(
              0,
              size.height * (1 - level),
              size.width,
              size.height,
            ),
          );
        }
        _soft(canvas, path, fill, stroke);
        canvas.restore();
      }
      return;
    }
    if (fill != null && level >= 1) {
      canvas.drawPath(path, Paint()..color = fill);
    } else if (fill != null && level > 0) {
      final top = stroke / 2;
      final bottom = size.height - stroke / 2;
      canvas.save();
      canvas.clipPath(path);
      canvas.drawRect(
        Rect.fromLTRB(0, bottom - (bottom - top) * level, size.width, bottom),
        Paint()..color = fill,
      );
      canvas.restore();
    }
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke
        ..strokeJoin = StrokeJoin.round
        ..color = edge,
    );
  }

  void _soft(Canvas canvas, Path path, Color color, double stroke) {
    canvas.drawPath(path, Paint()..color = color);
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke
        ..strokeJoin = StrokeJoin.round
        ..color = color,
    );
  }

  @override
  bool shouldRepaint(covariant _DiamondPainter old) =>
      old.edge != edge ||
      old.fill != fill ||
      old.track != track ||
      old.level != level;
}
