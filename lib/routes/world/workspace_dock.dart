import 'package:flutter/material.dart';

import 'package:fluffychat/config/app_config.dart';
import 'package:fluffychat/routes/world/map_pin_obstacle.dart';

/// The shared "floating dock" chrome for the world_v2 workspace edges — the
/// left navigation rail and the top-right user cluster. Both are rounded,
/// surface-coloured, lightly elevated, outline-bordered pills floating over the
/// persistent map. This is the **single source of truth** for that style so the
/// two sides always match (same border radius, elevation, surface, border).
///
/// The [child] supplies the dock's content (the rail's items, the cluster's
/// trackers). Clipped to the rounded shape so item fills, selection highlights,
/// and scrolled content stay inside the curved corners. See
/// `routing.instructions.md`.
///
/// A dock floats over the map, so it marks its box as drawn over it
/// ([MapPinObstacle]): the map's cards and mid pins keep clear of the dock
/// itself, not of the column it stands in (#10319).
class WorkspaceDock extends StatelessWidget {
  final Widget child;

  const WorkspaceDock({super.key, required this.child});

  /// The outline's width. It is drawn inside the dock, so the dock is this
  /// much wider than its child on each side.
  static const double borderWidth = 1.0;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return MapPinObstacle(
      child: Material(
        color: theme.colorScheme.surface,
        elevation: 2,
        shadowColor: Colors.black26,
        borderRadius: BorderRadius.circular(AppConfig.borderRadius),
        clipBehavior: Clip.antiAlias,
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(AppConfig.borderRadius),
            border: Border.all(
              color: theme.colorScheme.outlineVariant,
              width: borderWidth,
            ),
          ),
          child: child,
        ),
      ),
    );
  }
}
