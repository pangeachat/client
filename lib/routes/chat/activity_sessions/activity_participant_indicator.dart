import 'dart:ui' as ui show SemanticsHitTestBehavior;

import 'package:flutter/material.dart';

import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/activity_sessions/activity_plan_model.dart';
import 'package:fluffychat/features/bot/utils/bot_name.dart';
import 'package:fluffychat/features/bot/widgets/bot_settings_language_icon.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/widgets/pulsing_glow.dart';
import 'package:fluffychat/pangea/common/widgets/user_profile_builder.dart';
import 'package:fluffychat/widgets/activity_star_row.dart';
import 'package:fluffychat/widgets/hover_builder.dart';
import 'package:fluffychat/widgets/users/member_actions_popup_menu_button.dart';

class ActivityParticipantIndicator extends StatelessWidget {
  final String name;
  final String? userId;
  final User? user;
  final Room? room;

  final VoidCallback? onTap;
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
    this.opacity = 1.0,
    this.padding,
    this.borderRadius,
    this.goals,
    this.completedGoalIds,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final borderRadius = this.borderRadius ?? BorderRadius.circular(8.0);

    final avatar = userId == null
        ? CircleAvatar(
            radius: 30.0,
            backgroundColor: theme.colorScheme.primaryContainer,
            child: const Icon(Icons.person, size: 30.0),
          )
        : UserProfileAvatar(
            userId: userId!,
            size: 60.0,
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

    final onTap =
        this.onTap ??
        (user != null
            ? () => showMemberActionsPopupMenu(
                context: context,
                user: user!,
                room: room,
              )
            : null);

    // The card is solid, so a click anywhere on it stays on it. On web with
    // the semantics tree on, clicks go to the semantics DOM, where a card with
    // no tap action (an open seat once a role is chosen) publishes nothing
    // clickable — the click fell through to the hero's play-video poster
    // beneath (#9287).
    return Semantics(
      container: true,
      hitTestBehavior: ui.SemanticsHitTestBehavior.opaque,
      child: MouseRegion(
        cursor: onTap != null
            ? SystemMouseCursors.click
            : SystemMouseCursors.basic,
        child: GestureDetector(
          onTap: onTap,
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
                    alignment: Alignment.center,
                    padding:
                        padding ??
                        const EdgeInsets.symmetric(
                          vertical: 4.0,
                          horizontal: 8.0,
                        ),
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
                    height: 125.0,
                    child: goals != null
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
                                          completedGoalIds?.contains(g.id) ??
                                          false,
                                    )
                                    .length,
                                iconSize: 22.0,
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
        ),
      ),
    );
  }
}
