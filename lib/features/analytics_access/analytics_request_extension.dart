import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/analytics_access/course_settings_extension.dart';
import 'package:fluffychat/features/analytics_access/grant_analytics_access_extension.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';

/// The requests waiting on one of the learner's analytics rooms, and their
/// answers. A request is for one course: whoever asked is on that course's
/// `pangea.course_share` record, or knocks on the room with the course as the
/// reason, which is all an older chat server or dashboard does.
extension AnalyticsRequestExtension on Room {
  /// Who asked for [course], each once.
  List<User> analyticsRequestsFor(Room course) {
    final knocking = _knocksFor(course);
    final shown = {for (final user in knocking) user.id};
    return [
      ...knocking,
      for (final id in askedOnRecordFor(course))
        if (!shown.contains(id)) course.unsafeGetUserFromMemoryOrFallback(id),
    ];
  }

  /// The admins of [course] whose request its record holds. None once the
  /// learner shares with the course. Someone who is no longer an admin keeps
  /// their name there, but it no longer counts.
  Set<String> askedOnRecordFor(Room course) {
    final record = getState(PangeaEventTypes.courseShare, course.id);
    if (record == null || record.senderId != client.userID) return const {};
    if (record.content['by'] != null) return const {};
    final asked = record.content.tryGetList<String>('asked');
    return course.teacherIds.intersection({...?asked});
  }

  /// Shares with [course], answering [userIds], who asked for it. The server
  /// lets in every admin of the course for any one of them, and that ends the
  /// others' requests, so one is named; someone below admin comes in only by
  /// name.
  Future<void> allowAnalyticsRequests(
    Room course,
    Iterable<String> userIds,
  ) async {
    final teacherIds = course.teacherIds;
    for (final id in [
      ...userIds.where(teacherIds.contains).take(1),
      ...userIds.where((id) => !teacherIds.contains(id)),
    ]) {
      await client.grantInstructorAnalyticsAccess(
        course.id,
        this.id,
        instructorId: id,
      );
    }
  }

  /// Turns down everyone who asked for [course]. An older chat server has
  /// their knocks alone, so there the knocks are removed.
  Future<void> denyAnalyticsRequests(Room course) async {
    if (await client.denyAnalyticsAccess(course.id, id)) return;
    await Future.wait(_knocksFor(course).map((user) => kick(user.id)));
  }

  List<User> _knocksFor(Room course) => getParticipants([
    Membership.knock,
  ]).where((user) => user.content['reason'] == course.id).toList();
}
