import 'dart:async';

import 'package:collection/collection.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/routes/chat/activity_sessions/course_ping_constants.dart';

extension CoursePingRoomExtension on Room {
  /// The newest unread ping from a coursemate, or null.
  Future<Event?> get unreadCoursePingEvent async =>
      (await unreadCoursePingEvents).firstOrNull;

  /// The unread pings from coursemates, newest first, one per pinged session:
  /// a second ping for the same session is the same seat still waiting.
  /// Empty when the read fails, which is reported; a caller that must tell a
  /// failure from "none" calls [loadUnreadCoursePingEvents].
  Future<List<Event>> get unreadCoursePingEvents async {
    try {
      return await loadUnreadCoursePingEvents();
    } catch (e, s) {
      // The badge stays off, but a read that failed is not "no unread ping".
      // Once per session: every course tile and badge rebuild reads this.
      unawaited(
        ErrorHandler.logErrorOnce(
          key: 'course-ping-unread',
          e: e,
          s: s,
          data: {'roomId': id},
        ),
      );
      return const [];
    }
  }

  /// [unreadCoursePingEvents], throwing when the read fails.
  Future<List<Event>> loadUnreadCoursePingEvents() async {
    final timeline = await getTimeline();
    // A learner's own ping must not notify them (#8610) — the badges this
    // feeds exist to draw OTHER coursemates to the session.
    final coursePings = timeline.events.where(
      (e) => e.isCoursePing && e.senderId != client.userID,
    );
    if (coursePings.isEmpty) return const [];

    final lastRead = fullyRead;
    final readEvent = lastRead.isEmpty ? null : await getEventById(lastRead);
    final sessionIds = <String?>{};
    return coursePings
        .where(
          (ping) =>
              readEvent == null ||
              ping.originServerTs.isAfter(readEvent.originServerTs),
        )
        .where((ping) => sessionIds.add(ping.coursePingSessionRoomId))
        .toList();
  }

  Future<void> sendActivityPing(
    String body, {
    required String activityId,
    required String sessionRoomId,
  }) => sendEvent({
    "body": body,
    "msgtype": MessageTypes.Text,
    CoursePingConstants.coursePingRoomId: sessionRoomId,
    CoursePingConstants.coursePingActivityId: activityId,
  });
}

extension CoursePingEventExtension on Event {
  String? get coursePingSessionRoomId =>
      content.tryGet<String>(CoursePingConstants.coursePingRoomId);

  String? get coursePingActivityId =>
      content.tryGet<String>(CoursePingConstants.coursePingActivityId);

  bool get isCoursePing =>
      type == EventTypes.Message &&
      messageType == MessageTypes.Text &&
      coursePingSessionRoomId != null &&
      coursePingActivityId != null;
}
