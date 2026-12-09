import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import 'package:collection/collection.dart';
import 'package:scroll_to_index/scroll_to_index.dart';

import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/features/activity_sessions/activity_summary_room_extension.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/routes/chat/activity_sessions/activity_user_summaries_widget.dart';
import 'package:fluffychat/routes/chat/activity_sessions/goal_header_constants.dart';
import 'package:fluffychat/routes/chat/calls/chat_call_host.dart';
import 'package:fluffychat/routes/chat/chat.dart';
import 'package:fluffychat/routes/chat/message.dart';
import 'package:fluffychat/routes/chat/seen_by_row.dart';
import 'package:fluffychat/routes/chat/typing_indicators.dart';
import 'package:fluffychat/utils/matrix_sdk_extensions/filtered_timeline_extension.dart';
import 'package:fluffychat/utils/platform_infos.dart';

class ChatEventList extends StatelessWidget {
  final ChatController controller;

  const ChatEventList({super.key, required this.controller});

  /// Rows the sliver places before the first event: the typing/footer row at
  /// index 0 and [ActivityUserSummaries] at 1. The item builder subtracts this
  /// and [findChildIndexCallback] adds it back. The two must agree: when the
  /// callback is off by one, every list rebuild moves each keyed row to a slot
  /// whose builder yields a different key, so Flutter discards the row's
  /// element and inflates a new one, restarting every State inside it (#8837:
  /// the presence dot blinked on each send).
  static const int leadingRowCount = 2;

  /// Maps a row's [ValueKey] (its event id) back to its sliver index so a
  /// rebuild reuses the row's element instead of inflating a new one.
  static int? findChildIndexCallback(Key key, Map<String, int> indexByEventId) {
    // Called for every keyed row on every rebuild; keep it cheap.
    if (key is! ValueKey) return null;
    final eventId = key.value;
    if (eventId is! String) return null;
    final index = indexByEventId[eventId];
    if (index == null) return null;
    return index + leadingRowCount;
  }

  @override
  Widget build(BuildContext context) {
    final timeline = controller.timeline;

    if (timeline == null) {
      return const Center(child: CupertinoActivityIndicator());
    }
    final horizontalPadding = FluffyThemes.isColumnMode(context) ? 8.0 : 0.0;

    final events = timeline.events.filterByVisibleInGui(
      threadId: controller.activeThreadId,
    );
    final animateInEventIndex = controller.animateInEventIndex;

    // create a map of eventId --> index to greatly improve performance of
    // ListView's findChildIndexCallback
    final thisEventsKeyMap = <String, int>{};
    for (var i = 0; i < events.length; i++) {
      thisEventsKeyMap[events[i].eventId] = i;
    }

    final hasWallpaper = controller.showWallpaper;

    return SelectionArea(
      // #Pangea
      // child: ListView.custom(
      child: NotificationListener<ScrollMetricsNotification>(
        onNotification: (_) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            // The list can detach (or the controller can be disposed) between
            // the notification and this callback — leaving the chat, switching
            // threads, or the timeline going null. Reading position then throws.
            if (!controller.mounted ||
                !controller.scrollController.hasClients) {
              return;
            }
            try {
              final scrollable =
                  controller.scrollController.position.maxScrollExtent > 0;
              controller.scrollableNotifier.value = scrollable;
              controller.activityController.mediaVisibility.markLayoutChanged();
            } catch (e, s) {
              ErrorHandler.logError(e: e, s: s, data: {});
            }
          });
          return true;
        },
        child: ListView.custom(
          // Pangea#
          padding: EdgeInsets.only(
            top: 16,
            bottom: 8,
            left: horizontalPadding,
            right: horizontalPadding,
          ),
          reverse: true,
          controller: controller.scrollController,
          keyboardDismissBehavior: PlatformInfos.isIOS
              ? ScrollViewKeyboardDismissBehavior.onDrag
              : ScrollViewKeyboardDismissBehavior.manual,
          childrenDelegate: SliverChildBuilderDelegate(
            (BuildContext context, int i) {
              // Footer to display read receipts and typing indicator:
              if (i == 0) {
                if (timeline.canRequestFuture) {
                  return Center(
                    child: TextButton.icon(
                      onPressed: timeline.isRequestingFuture
                          ? null
                          : controller.requestFuture,
                      // #Pangea
                      // icon: timeline.isRequestingFuture
                      //     ? CircularProgressIndicator.adaptive(strokeWidth: 2)
                      //     : const Icon(Icons.arrow_downward_outlined),
                      icon: SizedBox(
                        height: 24.0,
                        width: 24.0,
                        child: timeline.isRequestingFuture
                            ? CircularProgressIndicator.adaptive(strokeWidth: 2)
                            : const Icon(Icons.arrow_downward_outlined),
                      ),
                      // Pangea#
                      label: Text(L10n.of(context).loadMore),
                    ),
                  );
                }
                return Column(
                  mainAxisSize: .min,
                  children: [
                    SeenByRow(controller),
                    TypingIndicators(controller),
                  ],
                );
              }

              // Request history button or progress indicator:
              // #Pangea
              if (i == events.length + 3) {
                // Extra top spacer on activities so all content can scroll
                // above the floating activity goals header. The header is gone
                // once the summary carries the goals, and so is the spacer.
                // A minimized call docked under the header adds its height.
                if (!controller.room.showsFloatingGoalHeader) {
                  return const SizedBox.shrink();
                }
                if (!controller.room.docksCallUnderGoals) {
                  return const SizedBox(
                    height: GoalHeaderConstants.contentClearance,
                  );
                }
                return DockedCallSpacer(
                  roomId: controller.room.id,
                  clearance: GoalHeaderConstants.contentClearance,
                );
              }

              // if (i == events.length + 1) {
              if (i == events.length + 2) {
                // Pangea#
                if (controller.activeThreadId != null) {
                  return const SizedBox.shrink();
                }
                return Builder(
                  builder: (context) {
                    final visibleIndex = timeline.events.lastIndexWhere(
                      (event) =>
                          !event.isCollapsedState && event.isVisibleInGui,
                    );
                    if (visibleIndex > timeline.events.length - 50) {
                      // #Pangea
                      // WidgetsBinding.instance.addPostFrameCallback(
                      //   controller.requestHistory,
                      // );
                      // Pangea#
                    }
                    return Center(
                      child: TextButton.icon(
                        onPressed: timeline.isRequestingHistory
                            ? null
                            : controller.requestHistory,
                        // #Pangea
                        // icon: timeline.isRequestingHistory
                        //     ? CircularProgressIndicator.adaptive(strokeWidth: 2)
                        //     : const Icon(Icons.arrow_upward_outlined),
                        icon: SizedBox(
                          height: 24.0,
                          width: 24.0,
                          child: timeline.isRequestingHistory
                              ? CircularProgressIndicator.adaptive(
                                  strokeWidth: 2,
                                )
                              : const Icon(Icons.arrow_upward_outlined),
                        ),
                        // Pangea#
                        label: Text(L10n.of(context).loadMore),
                      ),
                    );
                  },
                );
              }
              // #Pangea
              if (i == 1) {
                return ActivityUserSummaries(controller: controller);
              }
              // Pangea#

              // #Pangea
              // i--;
              i -= leadingRowCount;
              // Pangea#

              // The message at this index:
              final event = events[i];
              final animateIn =
                  animateInEventIndex != null &&
                  timeline.events.length > animateInEventIndex &&
                  event == timeline.events[animateInEventIndex];

              final nextEvent = i + 1 < events.length ? events[i + 1] : null;
              final previousEvent = i > 0 ? events[i - 1] : null;

              // Collapsed state event
              final canExpand =
                  event.isCollapsedState &&
                  nextEvent?.isCollapsedState == true &&
                  previousEvent?.isCollapsedState != true;
              final isCollapsed =
                  event.isCollapsedState &&
                  previousEvent?.isCollapsedState == true &&
                  !controller.expandedEventIds.contains(event.eventId);

              // #Pangea
              final nextIsCollapsed =
                  nextEvent?.isCollapsedState == true &&
                  !controller.expandedEventIds.contains(nextEvent?.eventId);
              // Pangea#

              return AutoScrollTag(
                key: ValueKey(event.eventId),
                index: i,
                controller: controller.scrollController,
                child: Message(
                  event,
                  animateIn: animateIn,
                  resetAnimateIn: () {
                    controller.animateInEventIndex = null;
                  },
                  onSwipe: () => controller.replyAction(replyTo: event),
                  // #Pangea
                  onInfoTab: (_) => {},
                  // onInfoTab: controller.showEventInfo,
                  // Pangea#
                  onMention: () => controller.sendController.text +=
                      '${event.senderFromMemoryOrFallback.mention} ',
                  highlightMarker:
                      controller.scrollToEventIdMarker == event.eventId,
                  // #Pangea
                  // onSelect: controller.onSelectMessage,
                  onSelect: (_) {},
                  // Pangea#
                  scrollToEventId: (String eventId) =>
                      controller.scrollToEventId(eventId),
                  longPressSelect: controller.selectedEvents.isNotEmpty,
                  // #Pangea
                  controller: controller,
                  isButton: event.eventId == controller.buttonEventID,
                  canRefresh: event.eventId == controller.refreshEventID,
                  // Pangea#
                  selected: controller.selectedEvents.any(
                    (e) => e.eventId == event.eventId,
                  ),
                  singleSelected:
                      controller.selectedEvents.singleOrNull?.eventId ==
                      event.eventId,
                  onEdit: () => controller.editSelectedEventAction(),
                  timeline: timeline,
                  displayReadMarker:
                      i > 0 && controller.readMarkerEventId == event.eventId,
                  nextEvent: nextEvent,
                  previousEvent: previousEvent,
                  wallpaperMode: hasWallpaper,
                  scrollController: controller.scrollController,
                  isCollapsed: isCollapsed,
                  enterThread: controller.activeThreadId == null
                      ? controller.enterThread
                      : null,
                  onExpand: canExpand
                      ? () => controller.expandEventsFrom(
                          event,
                          !controller.expandedEventIds.contains(event.eventId),
                        )
                      : null,
                  // #Pangea
                  moreEventButtonExpands: nextIsCollapsed,
                  // Pangea#
                ),
              );
            },
            // #Pangea
            // childCount: events.length + 2,
            childCount: events.length + 4,
            // Pangea#
            findChildIndexCallback: (key) =>
                findChildIndexCallback(key, thisEventsKeyMap),
          ),
        ),
      ),
    );
  }
}
