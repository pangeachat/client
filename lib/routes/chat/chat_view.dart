import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import 'package:badges/badges.dart';
import 'package:collection/collection.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/features/activity_sessions/activity_mode.dart';
import 'package:fluffychat/features/activity_sessions/activity_plan_repo.dart';
import 'package:fluffychat/features/activity_sessions/activity_roles_room_extension.dart';
import 'package:fluffychat/features/activity_sessions/activity_room_extension.dart';
import 'package:fluffychat/features/activity_sessions/activity_summary_room_extension.dart';
import 'package:fluffychat/features/activity_sessions/play_level.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/extensions/pangea_room_extension.dart';
import 'package:fluffychat/pangea/extensions/unread_rooms_client_extension.dart';
import 'package:fluffychat/routes/chat/activity_sessions/activity_chat_background.dart';
import 'package:fluffychat/routes/chat/activity_sessions/activity_finished_status_message.dart';
import 'package:fluffychat/routes/chat/activity_sessions/activity_goal_band.dart';
import 'package:fluffychat/routes/chat/activity_sessions/activity_rating_card.dart';
import 'package:fluffychat/routes/chat/activity_sessions/activity_session_start_page.dart';
import 'package:fluffychat/routes/chat/activity_sessions/activity_stats_menu.dart';
import 'package:fluffychat/routes/chat/activity_sessions/bot_call_panel.dart';
import 'package:fluffychat/routes/chat/activity_sessions/goal_header_model.dart';
import 'package:fluffychat/routes/chat/activity_sessions/hard_session_call_bar.dart';
import 'package:fluffychat/routes/chat/calls/chat_call_buttons.dart';
import 'package:fluffychat/routes/chat/calls/chat_call_host.dart';
import 'package:fluffychat/routes/chat/chat.dart';
import 'package:fluffychat/routes/chat/chat_app_bar_list_tile.dart';
import 'package:fluffychat/routes/chat/chat_app_bar_title.dart';
import 'package:fluffychat/routes/chat/chat_details/chat_context_menu_action.dart';
import 'package:fluffychat/routes/chat/chat_event_list.dart';
import 'package:fluffychat/routes/chat/chat_floating_action_button.dart';
import 'package:fluffychat/routes/chat/chat_input_bar.dart';
import 'package:fluffychat/routes/chat/discussions/discussion_join_cta.dart';
import 'package:fluffychat/routes/chat/pinned_events.dart';
import 'package:fluffychat/routes/chat/protected_send_gate.dart';
import 'package:fluffychat/routes/chat_list/chat_list.dart';
import 'package:fluffychat/routes/world/analytics_header_avatar.dart';
import 'package:fluffychat/utils/account_config.dart';
import 'package:fluffychat/utils/localized_exception_extension.dart';
import 'package:fluffychat/widgets/future_loading_dialog.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:fluffychat/widgets/mxc_image.dart';
import 'package:fluffychat/widgets/unread_rooms_badge.dart';
import '../../utils/stream_extension.dart';

class ChatView extends StatelessWidget {
  final ChatController controller;

  const ChatView(this.controller, {super.key});

  List<Widget> _appBarActions(BuildContext context) {
    if (controller.room.isArchived) {
      return [];
    }

    // On a narrow screen the chat is a full-screen surface, so the floating
    // analytics nav bar is not mounted — the chat's own app bar hosts the
    // analytics avatar instead (routing.instructions.md → Single-column
    // analytics nav bar). Column mode has the top-right cluster; no avatar.
    // An activity session's header carries the same More menu as any other
    // chat — its own Invite and Download ride in it, but so does everything
    // the chat-list row's long-press menu offers. Calling is a regular-chat
    // affordance only.
    final isSession = controller.room.showActivityChatUI;

    // An activity session leaves the analytics avatar out: its title row
    // holds the goal diamonds, and the avatar crowded them (#9929).
    final analyticsAvatar = FluffyThemes.isColumnMode(context) || isSession
        ? null
        : const AnalyticsHeaderAvatar();

    // Whether calling is offered at all is ChatCallButtons' own decision, not a
    // condition written here: this list cannot be mounted without a live
    // ChatController, so a gate at this site is a gate no test can reach.
    final space = controller.room.pangeaSpaceParents.firstOrNull;
    return [
      if (!isSession) ChatCallButtons(controller.room),
      // Search and chat details used to be icons of their own here. They now
      // sit in this More menu, alongside every action the chat-list row's
      // long-press menu offers, so none of them needs a long-press to reach.
      PopupMenuButton<ChatContextAction>(
        useRootNavigator: true,
        itemBuilder: (itemContext) => chatContextMenuItems(
          itemContext,
          room: controller.room,
          space: space,
          source: ChatMenuSource.chatHeader,
        ),
        // A leave or delete closes the panel from the chat page, not from
        // this header: once the leave, or the kick a delete sends first,
        // lands in sync, a session's seat is empty and the chat shows its
        // start page in place of this header (#10223, as #9417 for the
        // waiting room).
        onSelected: (action) => handleChatContextAction(
          action,
          context: context,
          outerContext: controller.context,
          room: controller.room,
          space: space,
          source: ChatMenuSource.chatHeader,
        ),
      ),
      ?analyticsAvatar,
    ];
  }

  @override
  Widget build(BuildContext context) {
    // In-session activity surfaces read room.activityPlan, which for a v3
    // reference room hydrates asynchronously (ActivityPlanRepo). Rebuild the
    // subtree when the plan lands so it isn't blank until an unrelated sync.
    // Settings changes rebuild it too: the activity-image background setting
    // decides whether the wallpaper shows (ChatController.showWallpaper). So do
    // account config updates, which carry the wallpaper, its opacity and blur.
    return StreamBuilder(
      stream: controller.room.client.applicationAccountConfigUpdates,
      builder: (context, _) => ListenableBuilder(
        listenable: Listenable.merge([
          ActivityPlanRepo.instance,
          AppSettings.changes,
          // The goal band is sized to what it shows, which follows the
          // current goal and whether its text is expanded. Opening the list
          // does not change it: the band and the list listen to that
          // themselves, so the chat does not rebuild.
          controller.activeGoalNotifier,
          controller.activityController.goalTextExpanded,
          // Progress toward a goal fills its diamond in the band and in the
          // open goal list.
          controller.choreographer.orchestratorController.awardedGoalsVersion,
        ]),
        // A Hard session's call being saved changes what the band says, and
        // so its height: read once here for both.
        builder: (context, _) =>
            CallSavingGap(room: controller.room, builder: _buildContent),
      ),
    );
  }

  Widget _buildContent(BuildContext context, bool callSaving) {
    final theme = Theme.of(context);
    if (controller.room.membership == Membership.invite) {
      showFutureLoadingDialog(
        context: context,
        future: () => controller.room.join(),
        exceptionContext: ExceptionContext.joinRoom,
      );
    }
    final bottomSheetPadding = FluffyThemes.isColumnMode(context) ? 16.0 : 8.0;
    final scrollUpBannerEventId = controller.scrollUpBannerEventId;

    final accountConfig = Matrix.of(context).client.applicationAccountConfig;
    final activityBackgroundUrl = controller.room.activityPlan?.ownImageURL;

    return PopScope(
      canPop:
          controller.selectedEvents.isEmpty &&
          !controller.showEmojiPicker &&
          controller.activeThreadId == null,
      onPopInvokedWithResult: (pop, _) async {
        if (pop) return;
        if (controller.selectedEvents.isNotEmpty) {
          controller.clearSelectedEvents();
        } else if (controller.showEmojiPicker) {
          controller.emojiPickerAction();
        } else if (controller.activeThreadId != null) {
          controller.closeThread();
        }
      },
      child: StreamBuilder(
        stream: controller.room.client.onRoomState.stream
            .where((update) => update.roomId == controller.room.id)
            .rateLimit(const Duration(seconds: 1)),
        builder: (context, snapshot) => FutureBuilder(
          future: controller.loadTimelineFuture,
          builder: (BuildContext context, snapshot) {
            // #Pangea
            if (controller.room.showsActivityStartPage) {
              return ActivitySessionStartPage(
                activityId: controller.room.activityId!,
                roomId: controller.roomId,
                parentId: controller.room.courseParent?.id,
              );
            }
            // Pangea#
            var appbarBottomHeight = 0.0;
            final activeThreadId = controller.activeThreadId;
            final showGoalBand = GoalHeaderModel(controller.room).visible;
            if (activeThreadId != null) {
              appbarBottomHeight += ChatAppBarListTile.fixedHeight;
            }
            if (controller.room.pinnedEventIds.isNotEmpty &&
                activeThreadId == null) {
              appbarBottomHeight += ChatAppBarListTile.fixedHeight;
            }
            if (scrollUpBannerEventId != null && activeThreadId == null) {
              appbarBottomHeight += ChatAppBarListTile.fixedHeight;
            }
            // In a live session these rows sit at the top of the chat body
            // rather than in the app bar, so the goal list drops over them
            // and the app bar keeps its height while the list opens (#9929).
            final barRowsHeight = showGoalBand ? 0.0 : appbarBottomHeight;
            // The goal band's height follows the pane's width, since its
            // text wraps to it.
            return LayoutBuilder(
              builder: (context, constraints) {
                final goalBandHeight = showGoalBand
                    ? ActivityGoalBand.heightFor(
                        context,
                        room: controller.room,
                        activeGoal: controller.activeGoalNotifier.value,
                        callSaving: callSaving,
                        width: constraints.maxWidth,
                        expanded: controller
                            .activityController
                            .goalTextExpanded
                            .value,
                        maxHeight: constraints.maxHeight * 0.3,
                      )
                    : 0.0;
                final barRows = <Widget>[
                  PinnedEvents(controller),
                  if (activeThreadId != null)
                    SizedBox(
                      height: ChatAppBarListTile.fixedHeight,
                      child: Center(
                        child: TextButton.icon(
                          onPressed: () =>
                              controller.scrollToEventId(activeThreadId),
                          icon: const Icon(Icons.message),
                          label: Text(L10n.of(context).replyInThread),
                          style: TextButton.styleFrom(
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(4),
                            ),
                          ),
                        ),
                      ),
                    ),
                  if (scrollUpBannerEventId != null && activeThreadId == null)
                    ChatAppBarListTile(
                      leading: IconButton(
                        color: theme.colorScheme.onSurfaceVariant,
                        icon: const Icon(Icons.close),
                        tooltip: L10n.of(context).close,
                        onPressed: () {
                          controller.discardScrollUpBannerEventId();
                          controller.setReadMarker();
                        },
                      ),
                      title: L10n.of(context).jumpToLastReadMessage,
                      trailing: TextButton(
                        onPressed: () {
                          controller.scrollToEventId(scrollUpBannerEventId);
                          controller.discardScrollUpBannerEventId();
                        },
                        child: Text(L10n.of(context).jump),
                      ),
                    ),
                ];
                // Dark while an activity call's panel fills the pane below.
                Widget headerTheme(Widget child) => CallHeaderTheme(
                  roomId: controller.room.id,
                  docksUnderGoals: controller.room.docksCallUnderGoals,
                  child: child,
                );
                final appBar = AppBar(
                  automaticallyImplyLeading: false,
                  // A live session's title row holds only its media chip, so
                  // it runs slimmer than a chat's (#9929).
                  toolbarHeight: showGoalBand
                      ? (FluffyThemes.isColumnMode(context) ? 56.0 : 48.0)
                      : null,
                  leading: controller.selectMode
                      ? IconButton(
                          icon: const Icon(Icons.close),
                          onPressed: controller.clearSelectedEvents,
                          tooltip: L10n.of(context).close,
                        )
                      : activeThreadId != null
                      ? IconButton(
                          icon: const Icon(Icons.close),
                          onPressed: controller.closeThread,
                          tooltip: L10n.of(context).backToMainChat,
                        )
                      // #Pangea
                      : controller.widget.backButton != null
                      // Center so the injected close/back control keeps its
                      // natural square size instead of being stretched to the
                      // leading slot's tight height (72 in column mode, per
                      // appBarTheme.toolbarHeight). A stretched M3 IconButton's
                      // StadiumBorder hover overlay renders as a tall pill rather
                      // than a circle (#7656). Mirrors the default BackButton
                      // branch below, which is likewise Center-wrapped.
                      ? Center(child: controller.widget.backButton!)
                      // : FluffyThemes.isColumnMode(context)
                      // ? null
                      // Pangea#
                      : StreamBuilder<Object>(
                          stream: Matrix.of(context).client.onSync.stream.where(
                            (syncUpdate) => syncUpdate.hasRoomUpdate,
                          ),
                          // #Pangea
                          // builder: (context, _) => UnreadRoomsBadge(
                          //   filter: (r) => r.id != controller.roomId,
                          //   badgePosition: BadgePosition.topEnd(end: 8, top: 4),
                          //   child: const Center(child: BackButton()),
                          // ),
                          builder: (context, _) => Center(
                            child: SizedBox(
                              height: kToolbarHeight,
                              child: UnreadRoomsBadge(
                                rooms: Matrix.of(context).client.unreadRooms
                                    .where((r) => r.id != controller.roomId)
                                    .toList(),
                                badgePosition: BadgePosition.topEnd(
                                  end: 8,
                                  top: 9,
                                ),
                                child: const Center(child: BackButton()),
                              ),
                            ),
                          ),
                          // Pangea#
                        ),
                  titleSpacing: 0,
                  title: ChatAppBarTitle(controller),
                  actions: _appBarActions(context),
                  bottom: PreferredSize(
                    preferredSize: Size.fromHeight(
                      barRowsHeight + goalBandHeight,
                    ),
                    child: Column(
                      mainAxisSize: .min,
                      children: [
                        if (showGoalBand)
                          ActivityGoalBand(
                            room: controller.room,
                            activeGoalNotifier: controller.activeGoalNotifier,
                            visibilityNotifier: controller
                                .activityController
                                .showActivityDropdown,
                            setShowDropdown:
                                controller.activityController.setShowDropdown,
                            expandedNotifier:
                                controller.activityController.goalTextExpanded,
                            callSaving: callSaving,
                            height: goalBandHeight,
                            sessionXpBoard:
                                controller.activityController.sessionXpBoard,
                          ),
                        if (!showGoalBand) ...barRows,
                      ],
                    ),
                  ),
                );
                return Scaffold(
                  appBar: PreferredSize(
                    preferredSize: appBar.preferredSize,
                    child: headerTheme(appBar),
                  ),
                  // #Pangea
                  // floatingActionButton:
                  //     controller.showScrollDownButton &&
                  //         controller.selectedEvents.isEmpty
                  //     ? Padding(
                  //         padding: const EdgeInsets.only(bottom: 56.0),
                  //         child: FloatingActionButton(
                  //           onPressed: controller.scrollDown,
                  //           heroTag: null,
                  //           mini: true,
                  //           backgroundColor: theme.colorScheme.surface,
                  //           foregroundColor: theme.colorScheme.onSurface,
                  //           child: const Icon(Icons.arrow_downward_outlined),
                  //         ),
                  //       )
                  //     : null,
                  // #Pangea - FAB moved into body Stack to sit above bottom bar
                  // Pangea#
                  // body: DropTarget(
                  //   onDragDone: controller.onDragDone,
                  //   onDragEntered: controller.onDragEntered,
                  //   onDragExited: controller.onDragExited,
                  //   child: Stack(
                  body: Stack(
                    // Pangea#
                    children: <Widget>[
                      if (controller.showWallpaper)
                        ExcludeSemantics(
                          // #Pangea: decorative blurred wallpaper, not content. // Pangea#
                          child: Opacity(
                            opacity: accountConfig.wallpaperOpacity ?? 0.5,
                            child: ImageFiltered(
                              imageFilter: ui.ImageFilter.blur(
                                sigmaX: accountConfig.wallpaperBlur ?? 0.0,
                                sigmaY: accountConfig.wallpaperBlur ?? 0.0,
                              ),
                              child: MxcImage(
                                cacheKey: accountConfig.wallpaperUrl.toString(),
                                uri: accountConfig.wallpaperUrl,
                                fit: BoxFit.cover,
                                height: MediaQuery.sizeOf(context).height,
                                width: MediaQuery.sizeOf(context).width,
                                isThumbnail: false,
                                placeholder: (_) => Container(),
                              ),
                            ),
                          ),
                        ),
                      if (activityBackgroundUrl != null)
                        Positioned.fill(
                          child: ActivityChatBackground(
                            imageUrl: activityBackgroundUrl,
                            blur: accountConfig.wallpaperBlur ?? 0.0,
                            mediaVisibility:
                                controller.activityController.mediaVisibility,
                            scrollController: controller.scrollController,
                          ),
                        ),
                      Column(
                        children: <Widget>[
                          if (showGoalBand)
                            Material(
                              color:
                                  theme.appBarTheme.backgroundColor ??
                                  theme.colorScheme.surface,
                              child: Column(
                                mainAxisSize: .min,
                                children: barRows,
                              ),
                            ),
                          // #Pangea
                          // Expanded(
                          //   child: GestureDetector(
                          //     onTap: controller.clearSingleSelectedEvent,
                          //     child: ChatEventList(controller: controller),
                          //   ),
                          // ),
                          // Keyed so the list keeps its state when the goal
                          // band above and the bar below change in one frame.
                          Expanded(
                            key: const ValueKey('chat-timeline'),
                            child: Stack(
                              children: [
                                GestureDetector(
                                  child: ListenableBuilder(
                                    listenable:
                                        controller.timelineUpdateNotifier,
                                    builder: (context, _) {
                                      return ChatEventList(
                                        controller: controller,
                                      );
                                    },
                                  ),
                                  // Pangea#
                                ),
                                // #Pangea
                                // A minimized call of this session docks at
                                // the top of the chat, under the goal header.
                                if (controller.room.docksCallUnderGoals)
                                  Positioned(
                                    top: 0,
                                    left: 0,
                                    right: 0,
                                    child: DockedCallTile(
                                      roomId: controller.room.id,
                                    ),
                                  ),
                                // Pangea#
                                Positioned(
                                  right: 8,
                                  bottom: 8,
                                  child: ChatFloatingActionButton(
                                    controller: controller,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          // Pangea#
                          // #Pangea
                          // if (controller.showScrollDownButton)
                          //   Divider(height: 1, color: theme.dividerColor),
                          ListenableBuilder(
                            listenable: controller.scrollController,
                            builder: (context, _) {
                              if (controller.scrollController.hasClients &&
                                  controller.scrollController.position.pixels >
                                      0) {
                                return Divider(
                                  height: 1,
                                  color: theme.dividerColor,
                                );
                              } else {
                                return const SizedBox.shrink();
                              }
                            },
                          ),
                          // Pangea#
                          if (controller.room.isExtinct)
                            Container(
                              margin: EdgeInsets.all(bottomSheetPadding),
                              width: double.infinity,
                              child: ElevatedButton.icon(
                                icon: const Icon(Icons.chevron_right),
                                label: Text(L10n.of(context).enterNewChat),
                                onPressed: controller.goToNewRoomAction,
                              ),
                            )
                          // #Pangea
                          // else if (controller.room.canSendDefaultMessages &&
                          //     controller.room.membership == Membership.join)
                          //   Container(
                          //     margin: EdgeInsets.all(bottomSheetPadding),
                          //     constraints: const BoxConstraints(
                          //       maxWidth: FluffyThemes.maxTimelineWidth,
                          //     ),
                          //     alignment: Alignment.center,
                          //     child: Material(
                          //       clipBehavior: Clip.hardEdge,
                          //       color: controller.selectedEvents.isNotEmpty
                          //           ? theme.colorScheme.tertiaryContainer
                          //           : theme.colorScheme.surfaceContainerHigh,
                          //       borderRadius: const BorderRadius.all(
                          //         Radius.circular(24),
                          //       ),
                          //       child: controller.room.isAbandonedDMRoom == true
                          //           ? Row(
                          //               mainAxisAlignment: .spaceEvenly,
                          //               children: [
                          //                 TextButton.icon(
                          //                   style: TextButton.styleFrom(
                          //                     padding: const EdgeInsets.all(16),
                          //                     foregroundColor:
                          //                         theme.colorScheme.error,
                          //                   ),
                          //                   icon: const Icon(
                          //                     Icons.archive_outlined,
                          //                   ),
                          //                   onPressed: controller.leaveChat,
                          //                   label: Text(L10n.of(context).leave),
                          //                 ),
                          //                 TextButton.icon(
                          //                   style: TextButton.styleFrom(
                          //                     padding: const EdgeInsets.all(16),
                          //                   ),
                          //                   icon: const Icon(
                          //                     Icons.forum_outlined,
                          //                   ),
                          //                   onPressed: controller.recreateChat,
                          //                   label: Text(
                          //                     L10n.of(context).reopenChat,
                          //                   ),
                          //                 ),
                          //               ],
                          //             )
                          //           : Column(
                          //               mainAxisSize: .min,
                          //               children: [
                          //                 ReplyDisplay(controller),
                          //                 ChatInputRow(controller),
                          //                 ChatEmojiPicker(controller),
                          //               ],
                          //             ),
                          //     ),
                          //   ),
                          // #Pangea
                          // A Hard session is played by call with typing
                          // off, so a seated learner whose seat is not
                          // finished gets the call bar in place of the
                          // composer (text and voice messages both off),
                          // whatever their send permission.
                          else if (controller.room.membership ==
                                  Membership.join &&
                              controller.room.playLevel == PlayLevel.hard &&
                              controller.room.isActiveInActivity)
                            HardSessionCallBar(
                              key: ValueKey(controller.room.id),
                              room: controller.room,
                            )
                          // Pangea#
                          else if (controller.room.canSendMessages &&
                              controller.room.membership == Membership.join &&
                              (controller.room.activityPlan == null ||
                                  !controller.room.showActivityChatUI ||
                                  controller.room.writesInActivity))
                            ProtectedSendGate(
                              room: controller.room,
                              padding: bottomSheetPadding,
                              child: ChatInputBar(
                                controller: controller,
                                padding: bottomSheetPadding,
                              ),
                            )
                          else if (controller.room.activityPlan != null &&
                              controller.room.showActivityChatUI &&
                              !controller.room.writesInActivity) ...[
                            // Post-play rating prompt (#7194) — pinned above the
                            // finished-status bar; manages its own visibility
                            // (finished role, not yet rated, not dismissed).
                            ActivityRatingCard(room: controller.room),
                            ActivityFinishedStatusMessage(
                              activityController: controller.activityController,
                            ),
                            // A student in a discussion room without a seat in
                            // it takes part only through Join.
                            if (controller.room.seatlessStudentInDiscussion &&
                                controller.room.activityId != null)
                              Padding(
                                padding: const EdgeInsets.all(12.0),
                                child: DiscussionJoinCta(
                                  course: controller.room.client.getRoomById(
                                    controller.room.discussionCourseId ?? '',
                                  ),
                                  activityId: controller.room.activityId!,
                                  activity: controller.room.activityPlan,
                                ),
                              ),
                          ],
                          // Pangea#
                        ],
                      ),
                      // #Pangea
                      // if (controller.dragging)
                      //   Container(
                      //     color: theme.scaffoldBackgroundColor.withAlpha(230),
                      //     alignment: Alignment.center,
                      //     child: const Icon(Icons.upload_outlined, size: 100),
                      //   ),
                      // Pangea#
                      // #Pangea
                      // The active call, rendered inside this chat's pane —
                      // expanded panel or minimized top tile. The goal
                      // header sits in the app bar above the pane (#9929),
                      // so the call's content starts at the pane's top.
                      ChatCallHost(
                        roomId: controller.room.id,
                        docksUnderGoals: controller.room.docksCallUnderGoals,
                      ),
                      // A call with Pangea Bot, in the same place (Phase 3).
                      BotCallHost(
                        roomId: controller.room.id,
                        docksUnderGoals: controller.room.docksCallUnderGoals,
                      ),
                      // The goal list drops over the chat, and over a call
                      // played for this activity.
                      headerTheme(
                        ActivityStatsMenu(
                          room: controller.room,
                          visibilityNotifier: controller
                              .activityController
                              .showActivityDropdown,
                          setShowDropdown:
                              controller.activityController.setShowDropdown,
                          activeGoalNotifier: controller.activeGoalNotifier,
                        ),
                      ),
                      // Pangea#
                    ],
                  ),
                );
              },
            );
          },
        ),
      ),
    );
  }
}
