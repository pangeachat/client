import 'dart:math' as math;
import 'dart:ui' as ui show SemanticsHitTestBehavior;

import 'package:flutter/material.dart';

import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/activity_sessions/activity_plan_model.dart';
import 'package:fluffychat/features/bot/utils/bot_name.dart';
import 'package:fluffychat/features/bot/widgets/bot_settings_language_icon.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/widgets/focus_ring_tap_target.dart';
import 'package:fluffychat/pangea/common/widgets/pulsing_glow.dart';
import 'package:fluffychat/pangea/common/widgets/roving_focus_group.dart';
import 'package:fluffychat/pangea/common/widgets/user_profile_builder.dart';
import 'package:fluffychat/widgets/activity_star_row.dart';
import 'package:fluffychat/widgets/hover_builder.dart';
import 'package:fluffychat/widgets/users/member_actions_popup_menu_button.dart';

class ActivityParticipantIndicator extends StatelessWidget {
  final String name;
  final String? userId;
  final User? user;
  final Room? room;

  /// Picks this card. Null when the card isn't on offer (a taken seat, or one
  /// whose holder is still being read): it is then no keyboard stop, and a
  /// click opens [user]'s menu if the seat has one.
  final VoidCallback? onTap;

  /// This card's id in the [RovingFocusGroup] around it, or null when it is a
  /// Tab stop of its own. Read only while [onTap] is set.
  final String? rovingId;
  final bool selected;
  final bool selectable;
  final bool shimmer;
  final double opacity;

  final EdgeInsetsGeometry? padding;
  final BorderRadius? borderRadius;

  // When non-null, the card renders in stars mode (role name + star icons)
  // instead of the default avatar/username mode.
  final List<ActivityRoleGoal>? goals;
  final Set<String>? completedGoalIds;

  /// The start page's layout: the avatar with the role name under it, larger,
  /// then the goals or whoever holds the seat. The card takes the height its
  /// content needs, and at least [minHeight]. Elsewhere the name sits above the
  /// avatar on a card of fixed height.
  final bool nameUnderAvatar;

  /// The least height of a [nameUnderAvatar] card: [rowHeight], so the cards
  /// of a row match.
  final double minHeight;

  const ActivityParticipantIndicator({
    super.key,
    required this.name,
    this.user,
    this.room,
    this.userId,
    this.selected = false,
    this.selectable = true,
    this.shimmer = false,
    this.onTap,
    this.rovingId,
    this.opacity = 1.0,
    this.padding,
    this.borderRadius,
    this.goals,
    this.completedGoalIds,
    this.nameUnderAvatar = false,
    this.minHeight = 0,
  });

  static const _defaultPadding = EdgeInsets.symmetric(
    vertical: 4.0,
    horizontal: 8.0,
  );
  static const _avatarSize = 60.0;
  static const _underAvatarGap = 6.0;
  static const _personStyle = TextStyle(fontSize: 12.0);
  static const _goalIconSize = 22.0;

  static TextStyle? _roleStyle(BuildContext context) => Theme.of(
    context,
  ).textTheme.bodyLarge?.copyWith(fontWeight: FontWeight.w500);

  /// The height the tallest card needs in a row of [nameUnderAvatar] cards
  /// [cardWidth] wide, one per role in [names], [seatTaken] when anyone holds
  /// one of them and [showsGoals] when any card shows its goals. Measured rather than left to an [IntrinsicHeight] row, whose
  /// tight height trips a semantics assertion in Flutter when a seat fills.
  static double rowHeight(
    BuildContext context, {
    required Iterable<String> names,
    required double cardWidth,
    required bool seatTaken,
    required bool showsGoals,
  }) {
    double textHeight(String text, TextStyle? style, int maxLines) {
      final painter = TextPainter(
        text: TextSpan(
          text: text,
          style: DefaultTextStyle.of(context).style.merge(style),
        ),
        maxLines: maxLines,
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
      )..layout(maxWidth: math.max(0, cardWidth - _defaultPadding.horizontal));
      final height = painter.height;
      painter.dispose();
      return height;
    }

    final roleStyle = _roleStyle(context);
    final nameHeight = names
        .map((name) => textHeight(name, roleStyle, 2))
        .fold(0.0, math.max);
    // A card's last line: its goals or whoever holds the seat.
    final lastLineHeight = math.max(
      showsGoals ? _goalIconSize : 0.0,
      seatTaken ? textHeight('A', _personStyle, 1) : 0.0,
    );
    return _defaultPadding.vertical +
        2 * _underAvatarGap +
        _avatarSize +
        _underAvatarGap +
        nameHeight +
        (lastLineHeight > 0 ? _underAvatarGap + lastLineHeight : 0);
  }

  Widget _underAvatar(BuildContext context, Widget avatar) {
    final goals = this.goals;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: _underAvatarGap),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        spacing: _underAvatarGap,
        children: [
          avatar,
          Text(
            name,
            style: _roleStyle(context),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
          ),
          if (goals != null)
            ActivityStarRow(
              total: goals.length,
              earned: goals
                  .where((g) => completedGoalIds?.contains(g.id) ?? false)
                  .length,
              iconSize: _goalIconSize,
            )
          else if (userId != null)
            UserProfileName(
              userId: userId,
              fallback: userId!,
              style: _personStyle,
              colorize: true,
              textAlign: TextAlign.center,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final borderRadius = this.borderRadius ?? BorderRadius.circular(8.0);

    final profileAvatar = userId == null
        ? CircleAvatar(
            radius: _avatarSize / 2,
            backgroundColor: theme.colorScheme.primaryContainer,
            child: const Icon(Icons.person, size: 30.0),
          )
        : UserProfileAvatar(
            userId: userId!,
            size: _avatarSize,
            // The language badge reads the bot's room
            // member event, so it still needs the resolved
            // [User] — unlike the name and avatar, it
            // simply doesn't render when there is none.
            miniIcon: room != null && user?.id == BotName.byEnvironment
                ? BotSettingsLanguageIcon(user: user!)
                : null,
            presenceOffset: room != null && user?.id == BotName.byEnvironment
                ? const Offset(0, 0)
                : null,
          );

    final pick = onTap;
    final rovingId = this.rovingId;
    // The name line says who holds the seat, after the role. Read from the
    // avatar too, it would come first and twice.
    final avatar = ExcludeSemantics(
      excluding: pick != null && goals == null,
      child: profileAvatar,
    );
    final openMenu = pick == null && user != null
        ? () => showMemberActionsPopupMenu(
            context: context,
            user: user!,
            room: room,
          )
        : null;

    // Innermost, or the tap target's own cursor, plain on desktop, wins.
    final card = MouseRegion(
      cursor: pick != null || openMenu != null
          ? SystemMouseCursors.click
          : SystemMouseCursors.basic,
      child: AbsorbPointer(
        absorbing: !selectable,
        child: HoverBuilder(
          builder: (context, hovered) => Opacity(
            opacity: opacity,
            child: PulsingGlow(
              // Hover deliberately doesn't gate this. Flipping `enabled`
              // off stops the glow, so un-hovering left one card pulsing
              // against its neighbours (#9220).
              enabled: shimmer,
              // Picking a role is the only thing this page waits on, so
              // the cards pulse until one is picked (#10003).
              continuous: true,
              borderRadius: borderRadius,
              child: Container(
                alignment: nameUnderAvatar
                    ? Alignment.topCenter
                    : Alignment.center,
                padding: padding ?? _defaultPadding,
                decoration: BoxDecoration(
                  borderRadius: borderRadius,
                  color: (hovered || selected) && selectable
                      ? theme.colorScheme.surfaceContainerHighest
                      : theme.colorScheme.surfaceContainerLow,
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withAlpha(25),
                      blurRadius: 4.0,
                      offset: const Offset(0, 2),
                    ),
                  ],
                ),
                constraints: nameUnderAvatar
                    ? BoxConstraints(minHeight: minHeight)
                    : const BoxConstraints.tightFor(height: 125.0),
                child: nameUnderAvatar
                    ? _underAvatar(context, avatar)
                    : goals != null
                    ? Column(
                        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                        children: [
                          Text(
                            name,
                            style: const TextStyle(fontSize: 12.0),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.center,
                          ),
                          avatar,
                          ActivityStarRow(
                            total: goals!.length,
                            earned: goals!
                                .where(
                                  (g) =>
                                      completedGoalIds?.contains(g.id) ?? false,
                                )
                                .length,
                            iconSize: _goalIconSize,
                          ),
                        ],
                      )
                    : Column(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            name,
                            style: const TextStyle(fontSize: 12.0),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.center,
                          ),
                          avatar,
                          UserProfileName(
                            userId: userId,
                            fallback: L10n.of(context).openRoleLabel,
                            style: const TextStyle(fontSize: 12.0),
                            colorize: true,
                            textAlign: TextAlign.center,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
              ),
            ),
          ),
        ),
      ),
    );

    // The card is solid, so a click anywhere on it stays on it. On web with
    // the semantics tree on, clicks go to the semantics DOM, where a card with
    // no tap action (an open seat once a role is chosen) publishes nothing
    // clickable — the click fell through to the hero's play-video poster
    // beneath (#9287).
    return Semantics(
      container: true,
      hitTestBehavior: ui.SemanticsHitTestBehavior.opaque,
      child: pick != null
          // Not on the node above: that one takes clicks and never merges
          // with what is in it, so it would be a second, nameless button.
          ? Semantics(
              button: true,
              selected: selected,
              child: FocusRingTapTarget(
                onTap: pick,
                focusNode: rovingId == null
                    ? null
                    : RovingFocusGroup.nodeOf(context, rovingId),
                shape: RoundedRectangleBorder(borderRadius: borderRadius),
                child: card,
              ),
            )
          : GestureDetector(onTap: openMenu, child: card),
    );
  }
}
