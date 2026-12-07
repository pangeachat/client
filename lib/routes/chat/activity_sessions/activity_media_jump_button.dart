import 'package:flutter/material.dart';

import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/activity_sessions/activity_room_extension.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/chat/activity_sessions/activity_media_play_badge.dart';
import 'package:fluffychat/widgets/url_image_widget.dart';

/// A live session's title (#9929): a chip holding a small thumbnail of the
/// activity's photo or video and what tapping it does — "Go to video" or
/// "Go to photo" — which jumps to the media at the top of the chat. The
/// session's goals live in the band under the title ([ActivityGoalBand]), so
/// the title row holds only the activity's own controls.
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
    final l10n = L10n.of(context);
    final theme = Theme.of(context);
    const radius = BorderRadius.all(Radius.circular(12.0));
    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: Tooltip(
        message: l10n.jumpToActivityMedia,
        child: Material(
          color: theme.colorScheme.onSurface.withAlpha(16),
          borderRadius: radius,
          child: InkWell(
            borderRadius: radius,
            onTap: onJumpToMedia,
            child: Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(
                4.0,
                4.0,
                12.0,
                4.0,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                spacing: 8.0,
                children: [
                  Stack(
                    alignment: Alignment.center,
                    children: [
                      ImageByUrl(
                        imageUrl: plan.sessionAvatarURL ?? plan.imageURL,
                        width: 32.0,
                        borderRadius: BorderRadius.circular(8.0),
                      ),
                      if (plan.heroIsPlayable)
                        const ActivityMediaPlayBadge(size: 14.0),
                    ],
                  ),
                  Flexible(
                    child: Text(
                      plan.heroIsPlayable ? l10n.goToVideo : l10n.goToPhoto,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelLarge,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
