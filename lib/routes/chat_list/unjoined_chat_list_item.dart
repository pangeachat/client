import 'package:flutter/material.dart';

import 'package:collection/collection.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/config/app_config.dart';
import 'package:fluffychat/features/analytics_access/join_room_analytics_access_handler.dart';
import 'package:fluffychat/features/protected_courses/room_controls.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/widgets/roving_focus_group.dart';
import 'package:fluffychat/widgets/avatar.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:fluffychat/widgets/public_room_bottom_sheet.dart';

class UnjoinedChatListItem extends StatelessWidget {
  final SpaceRoomsChunk$2 chunk;
  final VoidCallback onTap;
  final double? titleFontSize;
  final double? subtitleFontSize;

  /// This row's id in the enclosing [RovingFocusGroup]. Null outside a group.
  final String? rovingId;

  const UnjoinedChatListItem({
    super.key,
    required this.chunk,
    required this.onTap,
    this.rovingId,
    this.titleFontSize,
    this.subtitleFontSize,
  });

  /// Offers to join [chunk], a child of [course], and returns the joined
  /// room's id, or null if the user backed out.
  static Future<String?> join(
    BuildContext context,
    Room course,
    SpaceRoomsChunk$2 chunk,
  ) async {
    final joinResp = await PublicRoomBottomSheet.show(
      context: context,
      chunk: chunk,
      via: course.spaceChildren
          .firstWhereOrNull((child) => child.roomId == chunk.roomId)
          ?.via,
      // Course chats this account's teacher has turned off: the sheet says
      // so instead of offering a Join the server refuses.
      refusal: () => course.joinChildRefusal(chunk.roomId),
    );
    if (joinResp == null || !context.mounted) return null;

    final room = course.client.getRoomById(joinResp.roomId);
    if (room == null) return null;

    return JoinRoomAnalyticsAccessHandler(joinResp, room).handle(context);
  }

  @override
  Widget build(BuildContext context) {
    final displayname =
        chunk.name ?? chunk.canonicalAlias ?? L10n.of(context).emptyChat;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 1),
      child: Material(
        borderRadius: BorderRadius.circular(AppConfig.borderRadius),
        clipBehavior: Clip.hardEdge,
        child: ListTile(
          visualDensity: const VisualDensity(vertical: -0.5),
          contentPadding: const EdgeInsets.symmetric(horizontal: 8),
          onTap: onTap,
          focusNode: rovingId == null
              ? null
              : RovingFocusGroup.nodeOf(context, rovingId!),
          leading: Avatar(
            mxContent: chunk.avatarUrl,
            name: displayname,
            userId: Matrix.of(
              context,
            ).client.getRoomById(chunk.roomId)?.directChatMatrixID,
            borderRadius: chunk.roomType == 'm.space'
                ? BorderRadius.circular(AppConfig.borderRadius / 2)
                : null,
          ),
          title: Row(
            children: [
              Expanded(
                child: Text(
                  displayname,
                  style: TextStyle(fontSize: titleFontSize),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              Text(
                chunk.numJoinedMembers.toString(),
                style: TextStyle(
                  fontSize: 13,
                  color: Theme.of(context).textTheme.bodyMedium!.color,
                ),
              ),
              const SizedBox(width: 4),
              const Icon(Icons.people_outlined, size: 14),
            ],
          ),
          subtitle: Text(
            chunk.topic ??
                L10n.of(context).countParticipants(chunk.numJoinedMembers),
            style: TextStyle(fontSize: subtitleFontSize),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ),
    );
  }
}
