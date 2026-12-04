import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';

import 'package:matrix/matrix.dart';

import 'package:fluffychat/config/app_config.dart';
import 'package:fluffychat/features/activity_sessions/activity_roles_room_extension.dart';
import 'package:fluffychat/features/activity_sessions/activity_room_extension.dart';
import 'package:fluffychat/features/join_codes/knocked_rooms_extension.dart';
import 'package:fluffychat/features/user/direct_chat_contacts_extension.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/utils/show_menu_long_press.dart';
import 'package:fluffychat/pangea/common/widgets/course_image_builder.dart';
import 'package:fluffychat/pangea/common/widgets/invited_chip.dart';
import 'package:fluffychat/pangea/common/widgets/roving_focus_group.dart';
import 'package:fluffychat/pangea/extensions/pangea_room_extension.dart';
import 'package:fluffychat/routes/chat_list/chat_list_item_subtitle.dart';
import 'package:fluffychat/routes/chat_list/unread_bubble.dart';
import 'package:fluffychat/routes/world/saved_activities_client_extension.dart';
import 'package:fluffychat/routes/world/world_map_ranking.dart';
import 'package:fluffychat/utils/matrix_sdk_extensions/matrix_locals.dart';
import 'package:fluffychat/utils/room_status_extension.dart';
import 'package:fluffychat/widgets/completed_stamp.dart';
import '../../config/themes.dart';
import '../../utils/date_time_extension.dart';
import '../../widgets/avatar.dart';

enum ArchivedRoomAction { delete, rejoin }

class ChatListItem extends StatelessWidget {
  final Room room;
  final Room? space;
  final bool activeChat;
  final void Function(BuildContext context)? onLongPress;
  final void Function()? onForget;
  final void Function() onTap;
  final String? filter;

  /// This row's id in the enclosing [RovingFocusGroup]: the chat list is one
  /// Tab stop, with the arrow keys moving between rows (#8877). Null for a
  /// row outside a group.
  final String? rovingId;
  // #Pangea
  final BorderRadius? borderRadius;

  /// Optional text-size overrides so an embedding page (e.g. the course
  /// page's Chats section) can match its own type ladder; null keeps the
  /// chat list's defaults.
  final double? titleFontSize;
  final double? subtitleFontSize;
  // Pangea#

  const ChatListItem(
    this.room, {
    this.activeChat = false,
    required this.onTap,
    this.onLongPress,
    this.onForget,
    this.filter,
    this.space,
    this.rovingId,
    super.key,
    // #Pangea
    this.borderRadius,
    this.titleFontSize,
    this.subtitleFontSize,
    // Pangea#
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final rovingId = this.rovingId;
    final focusNode = rovingId == null
        ? null
        : RovingFocusGroup.nodeOf(context, rovingId);

    final isMuted = room.pushRuleState != PushRuleState.notify;
    final typingText = room.getLocalizedTypingText(context);
    final lastEvent = room.lastEvent;
    final ownMessage = lastEvent?.senderId == room.client.userID;
    final unread = room.isUnread;
    final directChatMatrixId = room.directChatMatrixID;
    final isDirectChat = directChatMatrixId != null;
    final hasNotifications = room.notificationCount > 0;
    // The selected row is a raised neutral surface, not an accent fill: the
    // same `surfaceContainerHigh` the settings list marks its active row
    // with, and the tone the row's default `onSurface` ink is paired with.
    // `secondaryContainer` under the fidelity scheme is a saturated tint that
    // read as a highlight over the whole tile rather than a selection.
    final backgroundColor = activeChat
        ? theme.colorScheme.surfaceContainerHigh
        : null;
    final displayname = room.getLocalizedDisplayname(
      MatrixLocals(L10n.of(context)),
    );
    final filter = this.filter;
    if (filter != null &&
        !room.matchesChatSearch(filter, MatrixLocals(L10n.of(context)))) {
      return const SizedBox.shrink();
    }

    // #Pangea
    if (filter != null && filter.isNotEmpty && room.isSpace) {
      return const SizedBox.shrink();
    }
    // Pangea#

    final needLastEventSender = lastEvent == null
        ? false
        : room.getState(EventTypes.RoomMember, lastEvent.senderId) == null;
    final space = this.space;

    // #Pangea
    // The row's accessible name, composed once for every row shape: only the
    // non-empty parts, joined with no trailing separator (#8745). The visible
    // texts it covers are excluded from semantics below so no row reads them
    // a second time.
    final timestampText = !room.isSpace && room.membership != Membership.invite
        ? room.latestEventReceivedTime.localizedTimeShort(context)
        : null;
    final isThreadPreview =
        typingText.isEmpty &&
        room.lastEvent?.relationshipType == RelationshipTypes.thread;
    final previewText = ChatListItemSubtitle.semanticText(context, room);
    // When there are notifications, the count bubble at the row's end already
    // announces "Unread: N" — the bare word is only for a room marked unread
    // without a count.
    final String chatSemanticsLabel = [
      displayname,
      if (unread && !hasNotifications) L10n.of(context).unread,
      ?timestampText,
      if (isThreadPreview) L10n.of(context).thread,
      if (previewText != null && previewText.isNotEmpty) previewText,
    ].join(', ');

    final isPendingInvite = room.isPendingInvite;
    // Pangea#

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 1),
      child: Material(
        borderRadius: BorderRadius.circular(AppConfig.borderRadius),
        clipBehavior: Clip.hardEdge,
        color: backgroundColor,
        child: FutureBuilder(
          future: room.name.isEmpty ? room.loadHeroUsers() : null,
          builder: (context, _) {
            // The row is ONE button (#8767): nothing interactive nests
            // inside its semantics node, because ARIA's
            // presentational-children rule lets AT flatten or skip controls
            // nested in a role=button. The avatar is decorative — clicking
            // it opens the chat like the rest of the row — and the context
            // menu is reached by long-pressing the row (press-and-hold
            // works with a mouse as well). The one remaining live control, the
            // archive page's delete button, renders in an overlay above the
            // tile — a semantic sibling of the row button — while an
            // invisible same-size copy holds its layout slot.
            // An activity session's row wears the room's avatar — the
            // activity's first image, else its video's poster, set at launch
            // (ActivityPlanModel.sessionAvatarURL) — as a rounded square in
            // the session's state frame, with the completed stamp on its
            // corner when the learner is replaying an activity they've
            // saved. The course avatar on it is whatever [space] the caller
            // passes; the app-wide list passes the last listing course it
            // found, which of several is an open question (activities
            // .instructions.md, "Activity session chat list rows"). Finished
            // sessions never reach a list (isHiddenRoom), so every activity
            // row here is a live one. A listed room is never saved itself,
            // so a saved session of its activity is another room's.
            final isActivity = room.isActivitySession;
            final activityFrame = !isActivity
                ? null
                : (room.isActivityStarted
                          ? ActivityPinState.ongoingActive
                          : ActivityPinState.ongoingPending)
                      .bodyColor(context);
            final activityId = room.activityId;
            final replaying =
                isActivity &&
                activityId != null &&
                room.client.hasSavedSessionOf(activityId);
            final leadingAvatar = ExcludeSemantics(
              child: SizedBox(
                width: Avatar.defaultSize,
                height: Avatar.defaultSize,
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    if (space != null)
                      Positioned(
                        top: 0,
                        left: 0,
                        child: CourseImageBuilder.room(
                          room: space,
                          builder: (context, image) => Avatar(
                            border: BorderSide(
                              width: 2,
                              color:
                                  backgroundColor ?? theme.colorScheme.surface,
                            ),
                            borderRadius: BorderRadius.circular(
                              AppConfig.borderRadius / 4,
                            ),
                            mxContent: image,
                            size: Avatar.defaultSize * 0.75,
                            name: space.getLocalizedDisplayname(),
                            // #Pangea
                            userId: space.directChatMatrixID,
                            animate: true,
                            // Pangea#
                          ),
                        ),
                      ),
                    Positioned(
                      bottom: 0,
                      right: 0,
                      child: Avatar(
                        border: activityFrame != null
                            ? BorderSide(width: 3, color: activityFrame)
                            : space == null
                            ? room.isSpace
                                  ? BorderSide(
                                      width: 1,
                                      color: theme.dividerColor,
                                    )
                                  : null
                            : BorderSide(
                                width: 2,
                                color:
                                    backgroundColor ??
                                    theme.colorScheme.surface,
                              ),
                        // #Pangea
                        // borderRadius: room.isSpace
                        //     ? BorderRadius.circular(
                        //         AppConfig.borderRadius / 4,
                        //       )
                        //     : null,
                        borderRadius:
                            borderRadius ??
                            (activityFrame != null
                                ? BorderRadius.circular(10.0)
                                : null) ??
                            (room.isSpace
                                ? BorderRadius.circular(
                                    AppConfig.borderRadius / 4,
                                  )
                                : null),
                        // Pangea#
                        mxContent: room.avatar,
                        size: space != null
                            ? Avatar.defaultSize * 0.75
                            : Avatar.defaultSize,
                        name: displayname,
                        presenceUserId: directChatMatrixId,
                        presenceBackgroundColor: backgroundColor,
                      ),
                    ),
                    if (replaying)
                      const Positioned(
                        top: -2,
                        right: -2,
                        child: CompletedStamp(size: 18.0),
                      ),
                  ],
                ),
              ),
            );

            // No decline button on invite rows: tapping the row opens the
            // accept/decline dialog (onChatTap), so the trash icon was a
            // second, nested path to the same choice (#8767).
            final Widget? trailingButton = onForget == null
                ? null
                : IconButton(
                    // #Pangea
                    tooltip: L10n.of(context).delete,
                    // Pangea#
                    icon: const Icon(Icons.delete_outlined),
                    onPressed: onForget,
                  );

            return Stack(
              children: [
                // The long-press is announced, not just present: TalkBack
                // reads the hint override ("double tap and hold to show more
                // options"), and — since iOS ignores hint overrides — the
                // same menu is also a named custom action in the VoiceOver
                // actions rotor and TalkBack's actions menu. The web engine
                // publishes neither, so the row opts in to ShowMenuLongPress.
                Semantics(
                  identifier: onLongPress == null
                      ? null
                      : ShowMenuLongPress.semanticsIdentifier,
                  onLongPressHint: onLongPress == null
                      ? null
                      : L10n.of(context).showMoreOptionsHint,
                  customSemanticsActions: onLongPress == null
                      ? null
                      : {
                          CustomSemanticsAction(
                            label: L10n.of(context).moreOptions,
                          ): () =>
                              onLongPress?.call(context),
                        },
                  child: ListTile(
                    focusNode: focusNode,
                    visualDensity: const VisualDensity(vertical: -0.5),
                    contentPadding: const EdgeInsets.symmetric(horizontal: 8),
                    onLongPress: () => onLongPress?.call(context),
                    leading: leadingAvatar,
                    // An invisible copy of the overlay button reserves exactly
                    // its size, so the title/subtitle wrap as before.
                    trailing: trailingButton == null
                        ? null
                        : ExcludeFocus(
                            child: ExcludeSemantics(
                              child: IgnorePointer(
                                child: Opacity(
                                  opacity: 0,
                                  child: trailingButton,
                                ),
                              ),
                            ),
                          ),
                    title: Semantics(
                      label: chatSemanticsLabel,
                      child: ExcludeSemantics(
                        child: Row(
                          // Pangea#
                          children: <Widget>[
                            Expanded(
                              child: Text(
                                displayname,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                softWrap: false,
                                style: TextStyle(
                                  fontSize: titleFontSize,
                                  fontWeight: unread || room.hasNewMessages
                                      ? FontWeight.w500
                                      : null,
                                ),
                              ),
                            ),
                            if (isMuted)
                              const Padding(
                                padding: EdgeInsets.only(left: 4.0),
                                child: Icon(
                                  Icons.notifications_off_outlined,
                                  size: 16,
                                ),
                              ),
                            if (room.isFavourite)
                              Padding(
                                padding: EdgeInsets.only(
                                  right: hasNotifications ? 4.0 : 0.0,
                                ),
                                child: Icon(
                                  Icons.push_pin,
                                  size: 16,
                                  color: theme.colorScheme.primary,
                                ),
                              ),
                            if (!room.isSpace &&
                                room.membership != Membership.invite)
                              Padding(
                                padding: const EdgeInsets.only(left: 4.0),
                                child: Text(
                                  room.latestEventReceivedTime
                                      .localizedTimeShort(context),
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: theme.colorScheme.onSurfaceVariant,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                    // #Pangea
                    subtitle: Row(
                      // Pangea#
                      crossAxisAlignment: .start,
                      mainAxisAlignment: .center,
                      children: <Widget>[
                        if (typingText.isEmpty &&
                            ownMessage &&
                            room.lastEvent?.status.isSending == true) ...[
                          const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator.adaptive(
                              strokeWidth: 2,
                            ),
                          ),
                          const SizedBox(width: 4),
                        ],
                        AnimatedSize(
                          clipBehavior: Clip.hardEdge,
                          duration: FluffyThemes.animationDuration,
                          curve: FluffyThemes.animationCurve,
                          child: typingText.isNotEmpty
                              ? Padding(
                                  padding: const EdgeInsets.only(right: 4.0),
                                  child: Icon(
                                    Icons.edit_outlined,
                                    color: theme.colorScheme.secondary,
                                    size: 16,
                                  ),
                                )
                              : room.lastEvent?.relationshipType ==
                                    RelationshipTypes.thread
                              ? ExcludeSemantics(
                                  child: Container(
                                    decoration: BoxDecoration(
                                      border: Border.all(
                                        color: theme.colorScheme.outline,
                                      ),
                                      borderRadius: BorderRadius.circular(
                                        AppConfig.borderRadius,
                                      ),
                                    ),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8.0,
                                    ),
                                    margin: const EdgeInsets.only(right: 4.0),
                                    child: Row(
                                      mainAxisSize: .min,
                                      children: [
                                        Icon(
                                          Icons.message_outlined,
                                          size: 12,
                                          color: theme
                                              .colorScheme
                                              .onSurfaceVariant,
                                        ),
                                        const SizedBox(width: 4),
                                        Text(
                                          L10n.of(context).thread,
                                          style: TextStyle(
                                            fontSize: 12,
                                            color: theme
                                                .colorScheme
                                                .onSurfaceVariant,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                )
                              : const SizedBox.shrink(),
                        ),
                        Expanded(
                          // #Pangea: a pending invite wears the same gold "Invited"
                          // pill an invited course tile wears, so an activity invite
                          // is as hard to walk past here as it is in the Courses hub
                          // (#8191) — it replaces the grey "Invite chat" line, which
                          // said the same thing in the colour of everything else.
                          // `isPendingInvite`, not the raw membership: an approved
                          // knock arrives as an invite too, and keeps the plain
                          // subtitle rather than claiming someone invited them.
                          child: isPendingInvite
                              ? const Align(
                                  alignment: Alignment.centerLeft,
                                  child: ExcludeSemantics(child: InvitedChip()),
                                )
                              // Pangea#
                              : room.isSpace &&
                                    room.membership == Membership.join
                              ? ExcludeSemantics(
                                  child: Text(
                                    // #Pangea
                                    // L10n.of(
                                    //   context,
                                    // ).countChats(room.spaceChildren.length),
                                    L10n.of(
                                      context,
                                    ).countChats(room.spaceChildCount),
                                    // Pangea#
                                    style: TextStyle(
                                      fontSize: subtitleFontSize,
                                      color: theme.colorScheme.onSurfaceVariant,
                                    ),
                                  ),
                                )
                              : typingText.isNotEmpty
                              ? ExcludeSemantics(
                                  child: Text(
                                    typingText,
                                    style: TextStyle(
                                      fontSize: subtitleFontSize,
                                      // primary is 4.3:1 on the active tile's
                                      // fill; the fill's own ink reads there.
                                      color: activeChat
                                          ? theme
                                                .colorScheme
                                                .onSecondaryContainer
                                          : theme.colorScheme.primary,
                                    ),
                                    maxLines: 1,
                                    softWrap: false,
                                  ),
                                )
                              // #Pangea
                              : room.lastEvent != null
                              ? ChatListItemSubtitle(
                                  room: room,
                                  style: TextStyle(
                                    fontSize: subtitleFontSize,
                                    fontWeight: unread || room.hasNewMessages
                                        ? FontWeight.bold
                                        : null,
                                    color: theme.colorScheme.onSurfaceVariant,
                                  ),
                                )
                              // Pangea#
                              : FutureBuilder(
                                  key: ValueKey(
                                    '${lastEvent?.eventId}_${lastEvent?.type}_${lastEvent?.redacted}',
                                  ),
                                  future: needLastEventSender
                                      ? lastEvent.calcLocalizedBody(
                                          MatrixLocals(L10n.of(context)),
                                          hideReply: true,
                                          hideEdit: true,
                                          plaintextBody: true,
                                          removeMarkdown: true,
                                          withSenderNamePrefix:
                                              (!isDirectChat ||
                                              directChatMatrixId !=
                                                  room.lastEvent?.senderId),
                                        )
                                      : null,
                                  initialData: lastEvent
                                      ?.calcLocalizedBodyFallback(
                                        MatrixLocals(L10n.of(context)),
                                        hideReply: true,
                                        hideEdit: true,
                                        plaintextBody: true,
                                        removeMarkdown: true,
                                        withSenderNamePrefix:
                                            (!isDirectChat ||
                                            directChatMatrixId !=
                                                room.lastEvent?.senderId),
                                      ),
                                  builder: (context, snapshot) => ExcludeSemantics(
                                    child: Text(
                                      room.membership == Membership.invite
                                          ? room
                                                    .getState(
                                                      EventTypes.RoomMember,
                                                      room.client.userID!,
                                                    )
                                                    ?.content
                                                    .tryGet<String>('reason') ??
                                                (isDirectChat
                                                    ? L10n.of(
                                                        context,
                                                      ).newChatRequest
                                                    // #Pangea
                                                    // : L10n.of(context).inviteGroupChat)
                                                    : L10n.of(
                                                        context,
                                                      ).inviteChat)
                                          // Pangea#
                                          : snapshot.data ??
                                                L10n.of(context).noMessagesYet,
                                      softWrap: false,
                                      maxLines: room.notificationCount >= 1
                                          ? 2
                                          : 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: subtitleFontSize,
                                        color: unread || room.hasNewMessages
                                            ? theme.colorScheme.onSurface
                                            : theme
                                                  .colorScheme
                                                  .onSurfaceVariant,
                                        decoration:
                                            room.lastEvent?.redacted == true
                                            ? TextDecoration.lineThrough
                                            : null,
                                      ),
                                    ),
                                  ),
                                ),
                        ),
                        const SizedBox(width: 8),
                        UnreadBubble(room: room),
                      ],
                    ),

                    onTap: onTap,
                  ),
                ),
                if (trailingButton != null)
                  PositionedDirectional(
                    end: 8,
                    top: 0,
                    bottom: 0,
                    child: Center(child: trailingButton),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}
