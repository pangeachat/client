import 'package:flutter/material.dart';

import 'package:fluffychat/routes/world/map_pin_obstacle.dart';
import 'package:fluffychat/routes/world/world_map_empty_view_card.dart';
import 'package:fluffychat/routes/world/world_map_filter.dart';

/// The empty-view card ([WorldMapEmptyViewCard]) as it rides above the phone's
/// bottom box: content-width on the right edge, in line with the rest of the
/// narrow chrome, and marked as drawn over the map ([MapPinObstacle]) by
/// itself, so the room to its left shows the map and lets taps through.
/// Draws nothing for [MapEmptyVerdict.none].
class MobileMapEmptyViewCard extends StatelessWidget {
  final MapEmptyVerdict verdict;
  final bool canZoomOut;
  final VoidCallback onWidenSearch;
  final VoidCallback onZoomOut;

  const MobileMapEmptyViewCard({
    super.key,
    required this.verdict,
    required this.canZoomOut,
    required this.onWidenSearch,
    required this.onZoomOut,
  });

  @override
  Widget build(BuildContext context) {
    if (verdict == MapEmptyVerdict.none) return const SizedBox.shrink();
    return Align(
      alignment: Alignment.centerRight,
      child: MapPinObstacle(
        child: WorldMapEmptyViewCard(
          verdict: verdict,
          canZoomOut: canZoomOut,
          onWidenSearch: onWidenSearch,
          onZoomOut: onZoomOut,
        ),
      ),
    );
  }
}
