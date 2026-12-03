import 'package:flutter/material.dart';

import 'package:matrix/matrix.dart';

import 'package:fluffychat/config/pangea_colors.dart';
import 'package:fluffychat/features/bot/utils/bot_name.dart';
import 'package:fluffychat/features/course_plans/courses/course_plan_room_extension.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/widgets/focus_ring_tap_target.dart';
import 'package:fluffychat/pangea/common/widgets/role_badge.dart';
import 'package:fluffychat/pangea/common/widgets/roving_focus_group.dart';
import 'package:fluffychat/pangea/extensions/localized_display_name_extension.dart';
import 'package:fluffychat/utils/text_scaler_extension.dart';
import 'package:fluffychat/widgets/avatar.dart';
import 'package:fluffychat/widgets/users/course_member_stats.dart';
import 'package:fluffychat/widgets/users/level_display_name.dart';
import 'package:fluffychat/widgets/users/member_actions_popup_menu_button.dart';

/// One participant's member card: avatar (with a chat's top-3 ring),
/// the permission/membership badge across the avatar's top edge, name, and —
/// unless [showStats] is off — the member's stars and level in the course's
/// language. A space with no course language recorded — anything created
/// before it was written to room state — falls back to the learner chip
/// ([LevelDisplayName]), which shows their own language pair. Tapping the
/// avatar opens the member actions menu. Shared by a chat's full participant
/// list (RoomParticipantsSection) and the course's Participants section
/// (course-participants.instructions.md), where the stats are off.
class ParticipantCard extends StatelessWidget {
  static const double width = 100.0;

  /// The stats line grows with the text until it is as wide as the card, at
  /// about this scale (#9948). Larger text would only shrink its icons.
  static const double _maxStatsTextScale = 1.5;

  final User user;
  final Room room;

  /// A chat's top-3 ring, resolved by the surrounding list via
  /// [leaderboardGradientFor].
  final LinearGradient? gradient;

  /// This card's id in the enclosing [RovingFocusGroup]: a member list is one
  /// Tab stop, with the arrow keys moving between its cards
  /// (accessibility.instructions.md, "One Tab stop per list"). Null for a card
  /// outside a group.
  final String? rovingId;

  final bool showStats;

  const ParticipantCard({
    required this.user,
    required this.room,
    this.gradient,
    this.rovingId,
    this.showStats = true,
    super.key,
  });

  /// Display order within a participants list: the bot last, then admins,
  /// then joined, invited, and knocking members.
  static int displayCompare(User a, User b) {
    final aIsBot = a.id == BotName.byEnvironment;
    final bIsBot = b.id == BotName.byEnvironment;
    if (aIsBot != bIsBot) {
      return aIsBot ? 1 : -1;
    }

    int rankOf(User p) {
      if (p.powerLevel == 100) return 0;
      switch (p.membership) {
        case Membership.join:
          return 1;
        case Membership.invite:
          return 2;
        case Membership.knock:
          return 3;
        default:
          return 4;
      }
    }

    // Deterministic within a rank: List.sort is not stable, and callers hand
    // in a level-sorted list whose order the tie-break must not scramble.
    final byRank = rankOf(a).compareTo(rankOf(b));
    return byRank != 0 ? byRank : a.id.compareTo(b.id);
  }

  /// The ring for [user]: its position among [leaders] (the level-sorted top
  /// three), unless the user is the bot or has no level to rank by.
  static LinearGradient? leaderboardGradientFor(
    BuildContext context,
    User user,
    List<User> leaders, {
    required bool hasLevel,
  }) {
    final leaderIndex = leaders.indexOf(user);
    if (leaderIndex == -1) return null;
    if (user.id == BotName.byEnvironment || !hasLevel) return null;
    final theme = Theme.of(context);
    final color = switch (leaderIndex) {
      0 => theme.pangea.goldFixedDim,
      1 => Colors.grey[400]!,
      2 => Colors.brown[400]!,
      _ => null,
    };
    if (color == null) return null;
    return LinearGradient(
      colors: [color, Colors.white, color],
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    final courseLanguage = room.coursePlan?.l2;

    final badgeType = RoleBadgeType.forMember(user);

    final statsStyle = theme.textTheme.labelSmall;
    final statsHeight =
        20.0 *
        MediaQuery.textScalerOf(context)
            .clamp(minScaleFactor: 1.0, maxScaleFactor: _maxStatsTextScale)
            .factorAt(statsStyle?.fontSize ?? 11.0);

    final rovingId = this.rovingId;
    // One node for the card: its name, badge and stats, with the avatar's
    // focus and tap merged in, announced as a button.
    return Semantics(
      container: true,
      button: true,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12.0),
        child: SizedBox(
          width: width,
          child: Opacity(
            opacity: user.membership == Membership.join ? 1.0 : 0.5,
            child: Column(
              spacing: 4.0,
              children: [
                Stack(
                  alignment: Alignment.center,
                  clipBehavior: Clip.none,
                  children: [
                    if (gradient != null)
                      ExcludeSemantics(
                        child: CircleAvatar(
                          radius: width / 2,
                          child: Container(
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              gradient: gradient,
                            ),
                          ),
                        ),
                      )
                    else
                      SizedBox(height: width, width: width),
                    Builder(
                      builder: (context) {
                        // Focusable and Enter/Space-activatable, where a bare
                        // GestureDetector took a mouse only (#9154). The ring
                        // hugs the avatar. Over a top-3 ring it is
                        // two-tone, because gold cannot show against gold.
                        return FocusRingTapTarget(
                          onTap: () => showMemberActionsPopupMenu(
                            context: context,
                            user: user,
                            room: room,
                          ),
                          focusNode: rovingId == null
                              ? null
                              : RovingFocusGroup.nodeOf(context, rovingId),
                          shape: const CircleBorder(),
                          twoToneRing: gradient != null,
                          child: ExcludeSemantics(
                            child: Avatar(
                              mxContent: user.avatarUrl,
                              name: user.localizedDisplayname(L10n.of(context)),
                              size: width - 6.0,
                              presenceUserId: user.id,
                              presenceOffset: const Offset(0, 0),
                              presenceSize: 18.0,
                            ),
                          ),
                        );
                      },
                    ),
                    // Straddles the avatar's top edge (#9109), rising into the
                    // card's top padding instead of reserving a row below the
                    // stats that most cards leave empty. Taps fall through to
                    // the avatar beneath.
                    if (badgeType != null)
                      Positioned(
                        top: 0,
                        left: 0,
                        right: 0,
                        child: FractionalTranslation(
                          translation: const Offset(0, -0.5),
                          child: Center(
                            child: IgnorePointer(
                              // Grows with the text until it is as wide as the
                              // card.
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: RoleBadge(badgeType),
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
                Text(
                  user.localizedDisplayname(L10n.of(context)),
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: theme.colorScheme.primary,
                    fontWeight: FontWeight.bold,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
                if (showStats)
                  MediaQuery.withClampedTextScaling(
                    maxScaleFactor: _maxStatsTextScale,
                    child: SizedBox(
                      height: statsHeight,
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: courseLanguage != null
                            ? CourseMemberStats(
                                userId: user.id,
                                langCode: courseLanguage,
                                textStyle: statsStyle,
                              )
                            : LevelDisplayName(
                                userId: user.id,
                                textStyle: statsStyle,
                                showFlags: false,
                              ),
                      ),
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
