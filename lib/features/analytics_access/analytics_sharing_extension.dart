import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/analytics/client_analytics_extension.dart';
import 'package:fluffychat/features/analytics_access/course_settings_extension.dart';
import 'package:fluffychat/features/analytics_access/join_room_analytics_access_extension.dart';
import 'package:fluffychat/features/bot/utils/bot_name.dart';
import 'package:fluffychat/features/course_plans/courses/course_plan_room_extension.dart';
import 'package:fluffychat/pangea/common/network/pangea_http_exception.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/pangea/extensions/pangea_room_extension.dart';
import 'package:fluffychat/pangea/spaces/space_constants.dart';

/// A joined course with those of its teachers the learner shares their
/// analytics with.
class SharedCourse {
  final Room course;
  final List<User> teachers;

  const SharedCourse({required this.course, required this.teachers});
}

/// Who the learner shares their analytics with, as Learning settings lists it:
/// each course with its teachers, then everyone else who can see them, whom
/// the learner may remove (course-analytics-access.instructions.md).
class AnalyticsSharing {
  final List<SharedCourse> courses;
  final List<User> others;

  const AnalyticsSharing({required this.courses, required this.others});

  bool get isEmpty => courses.isEmpty && others.isEmpty;
}

/// Who can see the learner's analytics, and taking that away when the learner
/// leaves a course or removes someone (course-analytics-access.instructions.md).
extension AnalyticsSharingClientExtension on Client {
  /// Everyone joined to one of the learner's analytics rooms, grouped by the
  /// joined courses they teach; those who teach none of them are [others]. A
  /// course waiting for the learner's first analytics ([_awaitsAnalytics]) is
  /// listed with all its teachers.
  Future<AnalyticsSharing> analyticsSharing() async {
    final viewers = await _joinedMembers(allMyAnalyticsRooms);
    final teaching = <String>{};
    final courses = <SharedCourse>[];
    for (final course in _joinedCourses()) {
      final teacherIds = _teacherIds(course);
      teaching.addAll(teacherIds);
      final sharedWith = {
        if (await _awaitsAnalytics(course)) ...await _joinedMembers([course]),
        ...viewers,
      };
      final teachers = [for (final id in teacherIds) ?sharedWith[id]];
      if (teachers.isNotEmpty) {
        courses.add(SharedCourse(course: course, teachers: teachers));
      }
    }
    return AnalyticsSharing(
      courses: courses,
      others: [
        for (final viewer in viewers.values)
          if (!teaching.contains(viewer.id)) viewer,
      ],
    );
  }

  /// Whether [course] requires the learner's analytics before they have any in
  /// its language. [grantAnalyticsAccessByAnalyticsRoom] lets its teachers into
  /// the analytics room their first ones make, so it counts as shared from the
  /// join. Once that room exists, who is in it says whether it is shared: a
  /// course that began to require analytics later is not let into it.
  Future<bool> _awaitsAnalytics(Room course) async {
    if (!course.requiresMyAnalytics || course.coursePlan == null) return false;
    final lang = await getCourseLanguage(course);
    if (lang == null) {
      ErrorHandler.logErrorOnce(
        key: 'shared-course-language:${course.id}',
        e: "Course language unresolved; left off the shared courses",
        data: {
          "course_room_id": course.id,
          "course_id": course.coursePlan?.uuid,
        },
      );
      return false;
    }
    return ownAnalyticsRoomLocal(lang: lang) == null;
  }

  /// Fires when [analyticsSharing] may answer differently: someone joined or
  /// left one of the learner's courses or analytics rooms. A course's teachers
  /// are let into the analytics a moment after the learner joins the course.
  Stream<SyncUpdate> get onAnalyticsSharingChanged => onSync.stream.where(
    (update) =>
        update.rooms?.leave?.isNotEmpty == true ||
        update.rooms?.join?.entries.any((entry) {
              final room = getRoomById(entry.key);
              final ownAnalytics = room?.isAnalyticsRoomOfUser(userID!) == true;
              if (room?.isSpace != true && !ownAnalytics) return false;
              return [
                ...?entry.value.state,
                ...?entry.value.timeline?.events,
              ].any(
                (e) =>
                    e.type == EventTypes.RoomMember &&
                    // Making the room is no news: the teachers come next.
                    !(ownAnalytics && e.stateKey == userID),
              );
            }) ==
            true,
  );

  /// Takes [userId] out of every one of the learner's analytics rooms. Offered
  /// only for someone who teaches none of the learner's courses, since a
  /// course's teachers seeing its students is a condition of membership. A
  /// failure is thrown to the caller, which shows it.
  Future<void> removeAnalyticsViewer(String userId) async {
    for (final analyticsRoom in allMyAnalyticsRooms) {
      final members = await analyticsRoom.requestParticipants([
        Membership.join,
        Membership.invite,
      ]);
      if (members.any((u) => u.id == userId)) {
        await analyticsRoom.kick(userId);
      }
    }
  }

  /// When the learner leaves [course], its teachers stop seeing their
  /// analytics: each is removed from the learner's analytics rooms, unless
  /// they also teach another course the learner is in
  /// ("Leaving stops the sharing"). Runs once the leave has gone through: the
  /// left course keeps its state, so its teachers can still be read. A
  /// teacher who cannot be removed is reported and the rest still are.
  Future<void> removeCourseTeachersFromAnalytics(Room course) async {
    final stillTeaching = {
      for (final other in _joinedCourses())
        if (other.id != course.id) ..._teacherIds(other),
    };
    final leaving = _teacherIds(course).difference(stillTeaching);
    if (leaving.isEmpty) return;

    for (final analyticsRoom in allMyAnalyticsRooms) {
      final members = await analyticsRoom.requestParticipants([
        Membership.join,
        Membership.invite,
      ]);
      for (final member in members.where((u) => leaving.contains(u.id))) {
        try {
          await analyticsRoom.kick(member.id);
        } catch (e, s) {
          ErrorHandler.logError(
            e: e,
            s: s,
            data: {
              "course_id": course.id,
              "analytics_room_id": analyticsRoom.id,
            },
            level: PangeaHttpException.severityOf(e),
          );
        }
      }
    }
  }

  /// A snapshot: [analyticsSharing] awaits, and sync replaces rooms meanwhile.
  List<Room> _joinedCourses() =>
      rooms.where((r) => r.isSpace && r.membership == Membership.join).toList();

  /// A course's teachers by power level, which is always in local state, unlike
  /// the member list: everyone at admin level but the bot and the learner.
  Set<String> _teacherIds(Room course) {
    final users = course
        .getState(EventTypes.RoomPowerLevels)
        ?.content
        .tryGetMap<String, Object?>('users');
    return {
      for (final entry in users?.entries ?? <MapEntry<String, Object?>>[])
        if (entry.value is int &&
            (entry.value as int) >= SpaceConstants.powerLevelOfAdmin &&
            entry.key != BotName.byEnvironment &&
            entry.key != userID)
          entry.key,
    };
  }

  /// Everyone but the learner and the bot joined to one of [rooms], by id.
  Future<Map<String, User>> _joinedMembers(List<Room> rooms) async => {
    for (final room in rooms)
      for (final user in await room.requestParticipants([Membership.join]))
        if (user.id != userID && user.id != BotName.byEnvironment)
          user.id: user,
  };
}
