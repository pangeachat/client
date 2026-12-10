import 'package:fluffychat/features/protected_courses/protected_courses_extension.dart';

/// The client's copy of synapse-pangea-chat's control rules
/// (student_invitations/controls.py), which stay the authority. The app reads
/// them only to stop offering what the server would refuse; each answer is
/// the refusing control (`<group>.<name>`, as a refusal names it) or null.
///
/// Every answer is a refusal only when the client is sure: anything it cannot
/// read keeps the control on screen, and the server's refusal then says why.

/// Whether this account's own controls, read from its Protected course
/// [status], refuse [name] (`dms` or `calls`) with [other] in a direct
/// message. Every managing course must allow it (the strictest wins), and a
/// course the account admins does not count. Each one asks its control
/// inside the course when [other] is a member of it, outside otherwise.
/// [other] can always be reached when it is one of [alwaysReachable] (the
/// bot, support) or an admin of any managing course.
///
/// A membership the client has not loaded ([isMember] null) where the two
/// controls differ, or an admin check it cannot answer ([isAdmin] null), is
/// no refusal.
String? personRefusedByControls(
  ProtectedCourseStatus? status,
  String other,
  String name, {
  required Set<String> alwaysReachable,
  required bool? Function(String courseId) isMember,
  required bool? Function(String courseId) isAdmin,
}) {
  if (status == null || status.courses.isEmpty) return null;
  if (alwaysReachable.contains(other)) return null;
  for (final course in status.courses) {
    if (isAdmin(course.roomId) != false) return null;
  }
  for (final course in status.courses) {
    if (course.isAdmin) continue;
    final inside = course.allows(ProtectedControls.inCourse, name) == false;
    final outside = course.allows(ProtectedControls.outside, name) == false;
    switch (isMember(course.roomId)) {
      case true when inside:
        return '${ProtectedControls.inCourse}.$name';
      case false when outside:
        return '${ProtectedControls.outside}.$name';
      case null when inside && outside:
        // Off either way: the in-course wording, which says only what is
        // off, is true wherever the other person is.
        return '${ProtectedControls.inCourse}.$name';
      default:
        continue;
    }
  }
  return null;
}

/// Whether this account's own controls refuse sending an image, video or
/// sticker (controls.py `_media`) in a room the courses [owners] own (none:
/// outside every course), with [other] when it is a room of two. A direct
/// message no course owns reads [other] as [personRefusedByControls] does;
/// elsewhere each managing course asks `in_course.media` when it owns the
/// room, `outside.media` otherwise. Never with [other] when it is one of
/// [alwaysReachable] or an admin of a managing course; an admin check the
/// client cannot answer ([isAdmin] null) is no refusal. A course that leaves
/// `media` out allows it.
String? mediaRefusedByControls(
  ProtectedCourseStatus? status,
  String? other,
  Set<String> owners, {
  required Set<String> alwaysReachable,
  required bool? Function(String courseId) isMember,
  required bool? Function(String courseId) isAdmin,
}) {
  if (status == null || status.courses.isEmpty) return null;
  if (other != null) {
    if (owners.isEmpty) {
      return personRefusedByControls(
        status,
        other,
        ProtectedControls.media,
        alwaysReachable: alwaysReachable,
        isMember: isMember,
        isAdmin: isAdmin,
      );
    }
    if (alwaysReachable.contains(other)) return null;
    for (final course in status.courses) {
      if (isAdmin(course.roomId) != false) return null;
    }
  }
  for (final course in status.courses) {
    if (course.isAdmin) continue;
    final group = owners.contains(course.roomId)
        ? ProtectedControls.inCourse
        : ProtectedControls.outside;
    if (course.allows(group, ProtectedControls.media) == false) {
      return '$group.${ProtectedControls.media}';
    }
  }
  return null;
}

/// [personRefusedByControls] for a call, as the call button asks it.
bool callRefusedByControls(
  ProtectedCourseStatus? status,
  String other, {
  required Set<String> alwaysReachable,
  required bool? Function(String courseId) isMember,
  required bool? Function(String courseId) isAdmin,
}) =>
    personRefusedByControls(
      status,
      other,
      ProtectedControls.calls,
      alwaysReachable: alwaysReachable,
      isMember: isMember,
      isAdmin: isAdmin,
    ) !=
    null;

/// Whether this account's own controls refuse taking part in [roomId], a
/// room the courses [owners] own (`in_room` on the server): joining it,
/// sending in it. A managing course's own space is always allowed. A room
/// whose owners all manage the account is inside them, and only their
/// `in_course.other_courses` applies; a room any other course owns is another
/// course to every managing course, each asking its outside control.
///
/// [owners] the client cannot confirm are left out, which only ever drops a
/// refusal: more owners never allow more.
String? roomRefusedByControls(
  ProtectedCourseStatus? status,
  String roomId,
  Set<String> owners,
) {
  if (status == null || owners.isEmpty) return null;
  final mine = {for (final course in status.courses) course.roomId};
  var others = status.courses.where((c) => c.roomId != roomId);
  if (owners.every(mine.contains)) {
    others = others.where((c) => owners.contains(c.roomId));
  }
  for (final course in others) {
    if (course.isAdmin) continue;
    final group = owners.contains(course.roomId)
        ? ProtectedControls.inCourse
        : ProtectedControls.outside;
    if (course.allows(group, ProtectedControls.otherCourses) == false) {
      return '$group.${ProtectedControls.otherCourses}';
    }
  }
  return null;
}

/// A Protected course both this account and the other person in a direct
/// message are in, as this account's client reads it.
class SharedProtectedCourse {
  /// Whether the other person is joined to it and not one of its admins:
  /// every such member is managed by it. Null when the client cannot tell.
  final bool? otherIsManagedMember;

  /// The course's own `in_course` control for the action, from its state.
  final bool inCourseAllows;

  const SharedProtectedCourse({
    required this.otherIsManagedMember,
    required this.inCourseAllows,
  });
}

/// Whether the other person's controls refuse [name] with this account, as
/// far as this account can see them: only through a Protected course they
/// share, whose state this account reads. Someone outside every course
/// managing the other person sees nothing of their controls (`/mine` answers
/// only for the caller), so for them this is always null and the server's
/// refusal says why.
///
/// Every joined member a course does not count as an admin is managed by
/// it, since a student who declines is removed. The one exception is a
/// student still being asked after the course turned Protected, who is not
/// managed until they accept; for that short window this can hide an action
/// the server would allow (owner: rare cases are not chased).
///
/// An admin of any Protected course is left out: they can always reach the
/// course's managed students, including ones who left it and stay managed,
/// whom their client cannot list. So is [viewerAlwaysReachable] (the bot,
/// support).
String? theirControlsRefuse(
  Iterable<SharedProtectedCourse> shared,
  String name, {
  required bool viewerAdminsAProtectedCourse,
  required bool viewerAlwaysReachable,
}) {
  if (viewerAdminsAProtectedCourse || viewerAlwaysReachable) return null;
  for (final course in shared) {
    if (course.otherIsManagedMember == true && !course.inCourseAllows) {
      return '${ProtectedControls.inCourse}.$name';
    }
  }
  return null;
}
