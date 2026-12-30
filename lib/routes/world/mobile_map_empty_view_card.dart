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

  /// Whether the map's credits sit above this card
  /// ([MapPinObstacle.inBottomMenu]). The course notice asks for it: on a
  /// narrow phone the card spans the screen, and the info button would be
  /// under it. Under the search bar's card the button keeps its place.
  final bool inBottomMenu;

  const MobileMapEmptyViewCard({
    super.key,
    required this.verdict,
    required this.canZoomOut,
    required this.onWidenSearch,
    required this.onZoomOut,
    this.inBottomMenu = false,
  });

  @override
  Widget build(BuildContext context) {
    if (verdict == MapEmptyVerdict.none) return const SizedBox.shrink();
    return Align(
      alignment: Alignment.centerRight,
      child: MapPinObstacle(
        inBottomMenu: inBottomMenu,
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
