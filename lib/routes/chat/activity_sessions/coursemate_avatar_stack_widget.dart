import 'package:flutter/material.dart';

import 'package:matrix/matrix.dart';

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/extensions/localized_display_name_extension.dart';
import 'package:fluffychat/widgets/avatar.dart';

/// The coursemates on the Play with others tile (#9916): the first
/// [maxAvatars] avatars, overlapping, then a +N badge for the rest. It shows
/// who is in the course, not who is online, so it draws no presence dot.
/// Screen readers skip it, as the tile's label already names the action.
class CoursemateAvatarStack extends StatelessWidget {
  static const int maxAvatars = 3;

  /// How much of each circle the next one covers.
  static const double _overlap = 0.3;

  /// The band of [ringColor] round each circle that keeps overlapping faces
  /// apart.
  static const double _ringWidth = 2.0;

  /// Keeps the badge's count off the circle's edge.
  static const double _countInset = 4.0;

  /// The most an initial or the count grows with the device's text size: at
  /// twice its size an initial still fits its circle, and past it, it spills
  /// out.
  static const double _maxTextScale = 2.0;

  final List<User> coursemates;
  final double avatarSize;

  /// The colour behind the stack.
  final Color ringColor;

  const CoursemateAvatarStack({
    super.key,
    required this.coursemates,
    required this.avatarSize,
    required this.ringColor,
  });

  @override
  Widget build(BuildContext context) {
    final shown = coursemates.take(maxAvatars).toList();
    final hiddenCount = coursemates.length - shown.length;
    final circleCount = shown.length + (hiddenCount > 0 ? 1 : 0);
    if (circleCount == 0) return const SizedBox.shrink();

    final l10n = L10n.of(context);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final ring = BorderSide(color: ringColor, width: _ringWidth);
    final step = avatarSize * (1 - _overlap);
    // The circles keep the glyph slot's size at every text size, as the bot's
    // face beside them does, so both tiles' labels stay level; the text inside
    // them grows only as far as they hold it.
    return ExcludeSemantics(
      child: MediaQuery.withClampedTextScaling(
        maxScaleFactor: _maxTextScale,
        child: SizedBox(
          width: avatarSize + step * (circleCount - 1),
          height: avatarSize,
          child: Stack(
            children: [
              for (final (index, coursemate) in shown.indexed)
                PositionedDirectional(
                  start: step * index,
                  child: Avatar(
                    mxContent: coursemate.avatarUrl,
                    name: coursemate.localizedDisplayname(l10n),
                    userId: coursemate.id,
                    size: avatarSize,
                    border: ring,
                  ),
                ),
              if (hiddenCount > 0)
                PositionedDirectional(
                  start: step * shown.length,
                  child: Container(
                    width: avatarSize,
                    height: avatarSize,
                    padding: const EdgeInsets.all(_countInset),
                    alignment: Alignment.center,
                    // A count's fill (design-tokens.instructions.md).
                    decoration: ShapeDecoration(
                      color: scheme.secondaryContainer,
                      shape: CircleBorder(side: ring),
                    ),
                    // A long count, or one at a large text size, shrinks to
                    // fit its circle.
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        '+$hiddenCount',
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: scheme.onSecondaryContainer,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
