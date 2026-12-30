import 'package:flutter/material.dart';

import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/activity_sessions/activity_room_extension.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/widgets/focus_ring_tap_target.dart';
import 'package:fluffychat/routes/chat/activity_sessions/activity_media_play_badge.dart';
import 'package:fluffychat/widgets/url_image_widget.dart';

/// The media button in a live session's title row (#9929): a small thumbnail
/// of the activity's photo or video, in a faint button-shaped frame, which
/// jumps to the media at the top of the chat.
class ActivityMediaJumpButton extends StatelessWidget {
  final Room room;

  /// Scrolls the chat up to the activity's media.
  final VoidCallback onJumpToMedia;

  static const double _thumb = 32.0;
  static const double _pad = 4.0;

  /// The button's width.
  static const double width = _thumb + _pad * 2;

  const ActivityMediaJumpButton({
    super.key,
    required this.room,
    required this.onJumpToMedia,
  });

  @override
  Widget build(BuildContext context) {
    final plan = room.activityPlan;
    if (plan == null) return const SizedBox.shrink();
    final l10n = L10n.of(context);
    final theme = Theme.of(context);
    const radius = BorderRadius.all(Radius.circular(12.0));
    return Tooltip(
      message: l10n.jumpToActivityMedia,
      child: Material(
        color: theme.colorScheme.onSurface.withAlpha(16),
        borderRadius: radius,
        child: FocusRingTapTarget(
          shape: const RoundedRectangleBorder(borderRadius: radius),
          label: l10n.jumpToActivityMedia,
          onTap: onJumpToMedia,
          child: Padding(
            padding: const EdgeInsets.all(_pad),
            child: Stack(
              alignment: Alignment.center,
              children: [
                ImageByUrl(
                  imageUrl: plan.sessionAvatarURL ?? plan.imageURL,
                  width: _thumb,
                  borderRadius: BorderRadius.circular(8.0),
                ),
                if (plan.heroIsPlayable)
                  const ActivityMediaPlayBadge(size: 14.0),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
