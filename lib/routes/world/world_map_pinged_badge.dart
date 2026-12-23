import 'package:flutter/material.dart';

import 'package:fluffychat/config/pangea_colors.dart';

/// The "recruiting host" badge (world-map-pins.instructions.md, "Pin state"): a
/// bell
/// glyph in a green circle, shown TOP-RIGHT on a pin or large card whose session
/// is still looking for players. It's the pre-ongoing counterpart of the unread
/// bubble and shares its slot: a pin shows the bell only before the room is
/// ongoing and the unread bubble only once it's ongoingActive, so the two are
/// mutually exclusive by state and never both appear.
///
/// The same white bell on the same joinable green as the course plan's ping
/// badge (`CoursePingBadge`), so one ping reads as one thing wherever the
/// learner meets it (#8484). The white ring survives from the old gold badge and
/// matters more now, not less: the joinable pin body underneath carries this
/// exact green, and the ring is what keeps the badge from dissolving into it.
class WorldMapPingedBadge extends StatelessWidget {
  const WorldMapPingedBadge({super.key});

  /// The open-session green ([PangeaColors.activityOpen]) — the fill the
  /// course-plan ping badge and the open-session pin both use, which is what
  /// makes the three read as one signal — with its ink.
  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).pangea;
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: colors.activityOpen,
        shape: BoxShape.circle,
        border: Border.all(color: colors.onActivityOpen, width: 1.5),
      ),
      child: Icon(
        Icons.notifications_outlined,
        size: 12,
        color: colors.onActivityOpen,
      ),
    );
  }
}
