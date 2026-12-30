import 'package:flutter/material.dart';

import 'package:badges/badges.dart' as b;
import 'package:matrix/matrix.dart';

import 'package:fluffychat/config/pangea_colors.dart';
import 'package:fluffychat/features/attention_badges/count_badge.dart';
import 'package:fluffychat/features/join_codes/knocked_rooms_extension.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/extensions/unread_rooms_client_extension.dart';

class UnreadRoomsBadge extends StatelessWidget {
  /// The rooms this badge counts, narrowed by the caller from
  /// [UnreadRoomsClientExtension.unreadRooms].
  final List<Room> rooms;
  final b.BadgePosition? badgePosition;
  final Widget? child;

  const UnreadRoomsBadge({
    super.key,
    required this.rooms,
    this.badgePosition,
    this.child,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    // At least one of the counted rooms is an invitation waiting on the
    // learner, so the badge wears the invited gold instead of the ordinary
    // unread purple — the same colour the invited course tile wears, so an
    // unanswered invite reads the same wherever it surfaces (#8191). It still
    // carries the full unread count: the gold says something about what is in
    // the count, it doesn't change the count.
    //
    // `isPendingInvite` excludes an approved knock, which arrives wearing
    // `Membership.invite` but is the learner's own request coming back
    // answered. Same test the chat list row's chip uses, so a gold badge
    // always has a gold row behind it.
    final hasInvite = rooms.any((r) => r.isPendingInvite);
    return CountBadge(
      count: rooms.length,
      badgeColor: hasInvite
          ? theme.pangea.goldFixedDim
          : theme.colorScheme.primary,
      textColor: hasInvite
          ? theme.pangea.onGoldFixed
          : theme.colorScheme.onPrimary,
      semanticsLabel: L10n.of(context).unreadLabel,
      position: badgePosition,
      child: child,
    );
  }
}
