import 'dart:async';

import 'package:collection/collection.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/routes/chat/activity_sessions/course_ping_constants.dart';

extension CoursePingRoomExtension on Room {
  Future<Event?> get unreadCoursePingEvent async {
    try {
      final timeline = await getTimeline();
      // A learner's own ping must not notify them (#8610) — the badges this
      // feeds exist to draw OTHER coursemates to the session.
      final lastCoursePing = timeline.events.firstWhereOrNull(
        (e) => e.isCoursePing && e.senderId != client.userID,
      );
      if (lastCoursePing == null) return null;

      final lastRead = fullyRead;
      if (lastRead.isEmpty) return lastCoursePing;

      final event = await getEventById(lastRead);
      if (event == null ||
          lastCoursePing.originServerTs.isAfter(event.originServerTs)) {
        return lastCoursePing;
      }
      return null;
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
      return null;
    }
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
