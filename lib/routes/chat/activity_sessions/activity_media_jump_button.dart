import 'package:flutter/material.dart';

import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/activity_sessions/activity_room_extension.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/chat/activity_sessions/activity_media_play_badge.dart';
import 'package:fluffychat/widgets/url_image_widget.dart';

/// A live session's title (#9929): a small thumbnail of the activity's photo
/// or video, which jumps to it at the top of the chat. The session's goals
/// live in the band under the title ([ActivityGoalBand]), so the title row
/// holds only the activity's own controls.
class ActivityMediaJumpButton extends StatelessWidget {
  final Room room;

  /// Scrolls the chat up to the activity's media.
  final VoidCallback onJumpToMedia;

  const ActivityMediaJumpButton({
    super.key,
    required this.room,
    required this.onJumpToMedia,
  });

  @override
  Widget build(BuildContext context) {
    final plan = room.activityPlan;
    if (plan == null) return const SizedBox.shrink();
    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: Tooltip(
        message: L10n.of(context).jumpToActivityMedia,
        child: InkWell(
          borderRadius: BorderRadius.circular(12.0),
          onTap: onJumpToMedia,
          // Padded out to a full-size tap target.
          child: Padding(
            padding: const EdgeInsets.all(6.0),
            child: Stack(
              alignment: Alignment.center,
              children: [
                ImageByUrl(
                  imageUrl: plan.sessionAvatarURL ?? plan.imageURL,
                  width: 36.0,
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
