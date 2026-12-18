import 'package:flutter/material.dart';

import 'package:fluffychat/config/pangea_colors.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/widgets/focus_ring_tap_target.dart';
import 'package:fluffychat/routes/world/world_user_cluster.dart';

/// The narrow bar's level badge: the Figma hexagon (pointy left/right, flat
/// top/bottom) with a darker gold border and the level number centered —
/// unlike the web cluster's tailed shield medal, which hangs its number low
/// and carries the notched ribbon bottom the mobile design drops. Same
/// semantics contract as [ClusterLevelMedal] (named button, tap opens Level),
/// and the same state treatment: hover and the open Level panel deepen the
/// badge's own gold instead of putting a wash behind or around it (#8067).
class HexLevelBadge extends StatefulWidget {
  final int level;
  final VoidCallback onTap;
  final double width;
  final double height;
  final double fontSize;

  /// Whether the Level analytics panel is open — then the badge stays in its
  /// deepened gold, the sticky counterpart of hover (#8062, #8067).
  final bool selected;

  /// Analytics are still loading, so [level] is a placeholder under the
  /// bar's shimmer: the badge is named as loading instead (#10014).
  final bool loading;

  const HexLevelBadge({
    super.key,
    required this.level,
    required this.onTap,
    this.width = 48.0,
    this.height = 42.0,
    this.fontSize = 18.0,
    this.selected = false,
    this.loading = false,
  });

  @override
  State<HexLevelBadge> createState() => _HexLevelBadgeState();
}

class _HexLevelBadgeState extends State<HexLevelBadge> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final label = ClusterLevelMedal.label(
      L10n.of(context),
      level: widget.level,
      loading: widget.loading,
    );
    final lit = _hovered || widget.selected;
    final fill = lit
        ? Theme.of(context).pangea.goldHighlight
        : Theme.of(context).pangea.goldFixedDim;
    // The outline is always a step darker than whatever the fill is, so the
    // lit badge deepens as one mark.
    final hsl = HSLColor.fromColor(fill);
    final border = hsl
        .withLightness((hsl.lightness * 0.72).clamp(0.0, 1.0))
        .toColor();
    return Tooltip(
      message: label,
      // The target names this; exclude the Tooltip so the label isn't
      // announced twice.
      excludeFromSemantics: true,
      child: FocusRingTapTarget(
        onTap: widget.onTap,
        label: label,
        onHover: (hovered) => setState(() => _hovered = hovered),
        // The badge's own gold carries hover (#8067).
        hoverColor: Colors.transparent,
        // The ring traces the hexagon, two-tone because it crosses the XP
        // ring and the map (#9114), and INSIDE the box: the bar's shimmer
        // masks only this box, so it may not paint past it (#7801). While
        // focused it covers the badge's darker outline.
        shape: const PathBorder(outline: _hexOutline),
        twoToneRing: true,
        child: CustomPaint(
          size: Size(widget.width, widget.height),
          painter: HexBadgePainter(fill: fill, border: border),
          child: Container(
            width: widget.width,
            height: widget.height,
            // Clear of the hexagon's slanted sides.
            padding: EdgeInsets.symmetric(horizontal: widget.width * 0.15),
            // The badge keeps its size at every text size (#9948): the number
            // grows until it fills the badge, then stops.
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                '${widget.level}',
                style: TextStyle(
                  fontSize: widget.fontSize,
                  height: 1.0,
                  fontWeight: FontWeight.bold,
                  color: Theme.of(context).pangea.onGoldFixed,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// The hexagon's outer edge — the outline's outside, not its centreline —
  /// so the ring inside it starts at the box edge and covers the outline.
  static Path _hexOutline(Rect rect) =>
      hexBadgePath(rect.size, inset: 0).shift(rect.topLeft);
}

/// Builds the badge hexagon inside [size]: vertices at the horizontal extremes,
/// flat top and bottom edges (the Figma component).
///
/// By default the path is inset by half [hexBadgeStrokeWidth] on every side so
/// the centered outline — and the round joins, which reach exactly half a
/// stroke past each vertex — paint **entirely inside** the badge's own box.
/// Nothing may bleed outside: the narrow analytics bar sits the badge flush
/// against the left edge of a shimmering `Stack`, and `Shimmer`'s mask covers
/// only the render box, so an escaping pixel keeps its real gold while the
/// rest of the cluster is gray (#7801). [XpBorderPainter] insets for the same
/// reason.
@visibleForTesting
Path hexBadgePath(Size size, {double inset = hexBadgeStrokeWidth / 2}) {
  final d = inset;
  final w = size.width - 2 * inset;
  final h = size.height - 2 * inset;
  return Path()
    ..moveTo(d, d + h / 2)
    ..lineTo(d + w * 0.25, d)
    ..lineTo(d + w * 0.75, d)
    ..lineTo(d + w, d + h / 2)
    ..lineTo(d + w * 0.75, d + h)
    ..lineTo(d + w * 0.25, d + h)
    ..close();
}

/// Width of the badge's darker-gold outline.
const double hexBadgeStrokeWidth = 2.5;

/// Paints the badge hexagon ([hexBadgePath]) with a gold fill and a darker gold
/// outline (the Figma component). Public so tests can read the gold the badge
/// is actually wearing — that color IS the hover / open-panel state (#8067).
class HexBadgePainter extends CustomPainter {
  final Color fill;
  final Color border;

  const HexBadgePainter({required this.fill, required this.border});

  @override
  void paint(Canvas canvas, Size size) {
    final path = hexBadgePath(size);
    canvas.drawPath(path, Paint()..color = fill);
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = hexBadgeStrokeWidth
        ..strokeJoin = StrokeJoin.round
        ..color = border,
    );
  }

  @override
  bool shouldRepaint(HexBadgePainter old) =>
      old.fill != fill || old.border != border;
}
