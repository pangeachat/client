import 'package:matrix/matrix.dart';

import 'package:fluffychat/routes/chat/activity_sessions/course_ping_constants.dart';

extension CoursePingRoomExtension on Room {
  /// The unread pings from coursemates, newest first, one per pinged session:
  /// a second ping for the same session is the same seat still waiting.
  /// Throws when the read fails, so a caller can tell a failure from "none".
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
