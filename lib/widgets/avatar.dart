import 'package:flutter/material.dart';

import 'package:matrix/matrix.dart';

import 'package:fluffychat/config/pangea_colors.dart';
import 'package:fluffychat/features/bot/utils/bot_name.dart';
import 'package:fluffychat/features/bot/widgets/bot_face_svg.dart';
import 'package:fluffychat/pangea/common/widgets/focus_ring_tap_target.dart';
import 'package:fluffychat/utils/string_color.dart';
import 'package:fluffychat/widgets/mxc_image.dart';
import 'package:fluffychat/widgets/presence_builder.dart';
import 'package:fluffychat/widgets/url_image_widget.dart';

class Avatar extends StatelessWidget {
  final Uri? mxContent;
  final String? name;
  final double size;
  final void Function()? onTap;
  static const double defaultSize = 44;
  final Client? client;
  final String? presenceUserId;
  final Color? presenceBackgroundColor;
  final BorderRadius? borderRadius;
  final IconData? icon;
  final BorderSide? border;
  final Color? backgroundColor;
  final Color? textColor;
  // #Pangea
  final bool useRive;
  final bool showPresence;
  final String? userId;

  final double? presenceSize;
  final Offset? presenceOffset;
  final Widget? miniIcon;

  /// Reachable by keyboard: a focus node with a gold ring while focused, and
  /// Enter / Space activate [onTap] (#8868). Opt-in, because several tappable
  /// avatars sit inside a row or tile that is already the Tab stop and are
  /// hidden from assistive tech, so focusing them would add a nameless stop.
  /// Only a named avatar becomes a Tab stop, for the same reason.
  final bool focusable;
  // Pangea#

  const Avatar({
    this.mxContent,
    this.name,
    this.size = defaultSize,
    this.onTap,
    this.client,
    this.presenceUserId,
    this.presenceBackgroundColor,
    this.borderRadius,
    this.border,
    this.icon,
    this.backgroundColor,
    this.textColor,
    // #Pangea
    this.useRive = false,
    this.showPresence = true,
    this.userId,
    this.presenceSize,
    this.presenceOffset,
    this.miniIcon,
    this.focusable = false,
    // Pangea#
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    final name = this.name;
    final fallbackLetters = name == null || name.isEmpty
        ? '@'
        : name.substring(0, 1);
    final fallbackFill =
        backgroundColor ??
        (theme.brightness == Brightness.light
            ? name?.avatarColorLight
            : name?.avatarColorDark);

    final noPic =
        mxContent == null ||
        mxContent.toString().isEmpty ||
        mxContent.toString() == 'null';
    final borderRadius = this.borderRadius ?? BorderRadius.circular(size / 2);
    final presenceUserId = this.presenceUserId;
    final container = Stack(
      children: [
        SizedBox(
          width: size,
          height: size,
          child: Material(
            color: theme.brightness == Brightness.light
                ? Colors.white
                : Colors.black,
            shape: RoundedRectangleBorder(
              borderRadius: borderRadius,
              side: border ?? BorderSide.none,
            ),
            clipBehavior: Clip.antiAlias,
            // child: MxcImage(
            child: (userId ?? presenceUserId) == BotName.byEnvironment
                ? BotFace(
                    width: size,
                    expression: BotExpression.idle,
                    useRive: useRive,
                  )
                // #Pangea
                : noPic
                ? _AvatarInitial(
                    letter: fallbackLetters,
                    avatarSize: size,
                    fill: fallbackFill,
                    textColor: textColor,
                  )
                : !(mxContent.toString().startsWith('mxc://'))
                ? ImageByUrl(
                    imageUrl: mxContent,
                    width: size,
                    replacement: Center(
                      child: Icon(
                        icon ?? Icons.person_2,
                        color: theme.colorScheme.onSurfaceVariant,
                        size: size / 1.5,
                      ),
                    ),
                    borderRadius: borderRadius,
                  )
                // Pangea#
                : MxcImage(
                    // Pangea#
                    client: client,
                    borderRadius: borderRadius,
                    key: ValueKey(mxContent.toString()),
                    cacheKey: '${mxContent}_$size',
                    uri: mxContent,
                    fit: BoxFit.cover,
                    width: size,
                    height: size,
                    placeholder: (_) => noPic
                        ? _AvatarInitial(
                            letter: fallbackLetters,
                            avatarSize: size,
                            fill: fallbackFill,
                            textColor: textColor,
                          )
                        : Center(
                            child: Icon(
                              Icons.person_2,
                              color: theme.colorScheme.onSurfaceVariant,
                              size: size / 1.5,
                            ),
                          ),
                  ),
          ),
        ),
        // #Pangea
        // if (presenceUserId != null)
        if (miniIcon != null)
          Positioned(
            bottom: presenceOffset?.dy ?? -3,
            right: presenceOffset?.dx ?? -3,
            child: miniIcon!,
          )
        else if (presenceUserId != null && size >= 32.0 && showPresence)
          // Pangea#
          PresenceBuilder(
            client: client,
            userId: presenceUserId,
            builder: (context, presence) {
              if (presence == null ||
                  (presence.presence == PresenceType.offline &&
                      presence.lastActiveTimestamp == null)) {
                return const SizedBox.shrink();
              }
              final dotColor = presence.presence.isOnline
                  ? Theme.of(context).pangea.successGraphic
                  : presence.presence.isUnavailable
                  ? Theme.of(context).pangea.warningGraphic
                  : Theme.of(context).colorScheme.outline;
              return Positioned(
                // #Pangea
                // bottom: -3,
                // right: -3,
                bottom: presenceOffset?.dy ?? -3,
                right: presenceOffset?.dx ?? -3,
                // Pangea#
                child: Container(
                  // #Pangea
                  // width: 16,
                  // height: 16,
                  width: (presenceSize ?? 10) + 6,
                  height: (presenceSize ?? 10) + 6,
                  // Pangea#
                  decoration: BoxDecoration(
                    color: presenceBackgroundColor ?? theme.colorScheme.surface,
                    borderRadius: BorderRadius.circular(32),
                  ),
                  alignment: Alignment.center,
                  child: Container(
                    // #Pangea
                    // width: 10,
                    // height: 10,
                    width: (presenceSize ?? 10),
                    height: (presenceSize ?? 10),
                    // Pangea#
                    decoration: BoxDecoration(
                      color: dotColor,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(
                        width: 1,
                        color: theme.colorScheme.surface,
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
      ],
    );
    // #Pangea — expose avatar identity to assistive tech. A named avatar is a
    // labelled image (or button when tappable); the inner fallback initial is
    // suppressed so screen readers announce the full name, not a single letter.
    // An unnamed avatar carries no useful label, so it is treated as decorative
    // rather than emitted as an unlabelled image/button (an axe violation).
    final avatarName = name != null && name.isNotEmpty ? name : null;
    // Keyboard-reachable (#8868): the ring target builds the one node that
    // carries name, role, focus and tap (#8873). A nameless avatar is never a
    // Tab stop — an unnamed focusable is the defect this exists to avoid.
    if (onTap != null && focusable && avatarName != null) {
      return FocusRingTapTarget(
        onTap: onTap!,
        shape: RoundedRectangleBorder(borderRadius: borderRadius),
        label: avatarName,
        child: container,
      );
    }
    final semanticContainer = avatarName == null
        ? ExcludeSemantics(child: container)
        : Semantics(
            label: avatarName,
            image: onTap == null,
            button: onTap != null,
            excludeSemantics: true,
            child: container,
          );
    // Pangea#
    if (onTap == null) return semanticContainer;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(onTap: onTap, child: semanticContainer),
    );
  }
}

/// The letter a photo-less avatar shows on its name's colour.
class _AvatarInitial extends StatelessWidget {
  /// How far the letter grows with the device's text size. This is an
  /// exception to the accessibility doc's rule that a fixed box grows with
  /// its text (#9921): the circle keeps its size at every text size, like
  /// the photo it stands in for, so rows and stacks of avatars keep their
  /// layout, and the letter stops at twice its size, which still fits the
  /// circle. Screen readers read the avatar's full name, never the letter,
  /// and a name shown beside an avatar keeps growing.
  static const double maxTextScale = 2.0;

  final String letter;
  final double avatarSize;
  final Color? fill;
  final Color? textColor;

  const _AvatarInitial({
    required this.letter,
    required this.avatarSize,
    required this.fill,
    required this.textColor,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(color: fill),
      alignment: Alignment.center,
      // At large text sizes the letter's line box, which carries the theme's
      // line height, is taller than the circle. Overflowing evenly keeps the
      // letter centred, as at 1x; hung from the circle's top, the letter sank
      // and its foot was cut off.
      child: OverflowBox(
        maxHeight: double.infinity,
        child: Text(
          letter,
          textAlign: TextAlign.center,
          textScaler: MediaQuery.textScalerOf(
            context,
          ).clamp(maxScaleFactor: maxTextScale),
          style: TextStyle(
            fontFamily: 'RobotoMono',
            // The name colours are tuned for white ink (string_color.dart).
            color: textColor ?? Colors.white,
            fontWeight: FontWeight.bold,
            fontSize: (avatarSize / 2.5).roundToDouble(),
          ),
        ),
      ),
    );
  }
}
