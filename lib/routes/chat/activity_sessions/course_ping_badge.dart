import 'package:flutter/material.dart';

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/world/world_map_ranking.dart';

/// The circular bell badge marking the pinged activity card / session tile.
///
/// Its fill is the state hue of the surface it badges, so the bell reads as
/// part of that surface rather than as a foreign chip on top of it — a green
/// bell on a Waiting card's purple was the mismatch in #8481. [pinState] is
/// the state colouring that surface — on a course-plan card, the same state
/// that fills its info section and banner. Surfaces with no state fill (a
/// session tile, the "See full course plan" link) leave it null and keep the
/// Open/joinable green the #8319 designs gave the badge: there it reads as
/// part of the open session it points at.
class CoursePingBadge extends StatelessWidget {
  final double size;

  /// The state hue of the badged surface, or null for the joinable green.
  final ActivityPinState? pinState;

  const CoursePingBadge({this.size = 24.0, this.pinState, super.key});

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: L10n.of(context).pingedLabel,
      child: Material(
        color: (pinState ?? ActivityPinState.joinable).bodyColor(context),
        elevation: 4.0,
        shape: const CircleBorder(),
        child: SizedBox(
          width: size,
          height: size,
          child: Icon(
            Icons.notifications_outlined,
            size: size * 0.6,
            color: (pinState ?? ActivityPinState.joinable).onBodyColor(context),
          ),
        ),
      ),
    );
  }
}
