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

/// The empty-view card over a course's map on a phone, where there is no
/// search bar to carry it ([MobileSearchBar]): it rides above the course
/// sheet instead, so a learner whose course pins are all off screen or under
/// the sheet is told, and given the way to them (#10372).
///
/// Shell-built, like the search bar, so the map's own rebuilds never reach
/// it: the verdict and zoom state are builders, read again on each
/// [viewRevision] tick.
class MobileCourseMapNotice extends StatelessWidget {
  final MapEmptyVerdict Function() emptyVerdict;
  final bool Function() canZoomOut;
  final VoidCallback onWidenSearch;

  /// Brings the course's matching pins into view
  /// ([WorldMapController.revealMatches]).
  final VoidCallback onRevealMatches;

  /// [WorldMapController.viewRevision].
  final Listenable viewRevision;

  const MobileCourseMapNotice({
    super.key,
    required this.emptyVerdict,
    required this.canZoomOut,
    required this.onWidenSearch,
    required this.onRevealMatches,
    required this.viewRevision,
  });

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: viewRevision,
    builder: (context, _) => MobileMapEmptyViewCard(
      verdict: emptyVerdict(),
      canZoomOut: canZoomOut(),
      onWidenSearch: onWidenSearch,
      onZoomOut: onRevealMatches,
    ),
  );
}
