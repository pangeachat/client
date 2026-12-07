import 'package:flutter/material.dart';

import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/activity_sessions/activity_room_extension.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/chat/activity_sessions/activity_media_play_badge.dart';
import 'package:fluffychat/widgets/url_image_widget.dart';

/// The media button in a live session's title row (#9929): a small thumbnail
/// of the activity's photo or video and what tapping it does — "Go to video"
/// or "Go to photo" — which jumps to the media at the top of the chat.
/// [compact] drops the words and leaves the thumbnail alone.
class ActivityMediaJumpButton extends StatelessWidget {
  final Room room;

  /// Scrolls the chat up to the activity's media.
  final VoidCallback onJumpToMedia;

  /// Only the thumbnail, for a row with no room for the words.
  final bool compact;

  static const double _thumb = 32.0;
  static const double _pad = 4.0;
  static const double _spacing = 8.0;
  static const double _endPad = 12.0;

  /// The button's width with [compact] set.
  static const double compactWidth = _thumb + _pad * 2;

  /// The button's width showing [label] in full.
  static double widthFor(BuildContext context, {required String label}) {
    final painter = TextPainter(
      text: TextSpan(
        text: label,
        style: Theme.of(context).textTheme.labelLarge,
      ),
      maxLines: 1,
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
    )..layout();
    final textWidth = painter.width;
    painter.dispose();
    return _pad + _thumb + _spacing + textWidth.ceilToDouble() + _endPad;
  }

  const ActivityMediaJumpButton({
    super.key,
    required this.room,
    required this.onJumpToMedia,
    this.compact = false,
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
        child: InkWell(
          borderRadius: radius,
          onTap: onJumpToMedia,
          child: Padding(
            padding: EdgeInsetsDirectional.fromSTEB(
              _pad,
              _pad,
              compact ? _pad : _endPad,
              _pad,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              spacing: _spacing,
              children: [
                Stack(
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
                if (!compact)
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
    );
  }
}
