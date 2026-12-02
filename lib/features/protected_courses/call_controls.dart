import 'package:fluffychat/features/protected_courses/protected_courses_extension.dart';

/// Whether the server would refuse this account a call in a direct message
/// with [other], read from its own Protected course [status]: the client's
/// copy of synapse-pangea-chat's rule (student_invitations/controls.py),
/// which stays the authority. Every managing course must allow the call (the
/// strictest wins), and a course the account admins does not count. Each one
/// asks its `calls` control inside the course when [other] is a member of it,
/// outside otherwise. [other] can always be called when it is one of
/// [alwaysReachable] (the bot, support) or an admin of any managing course.
///
/// True only when the client is sure: an unread status, a membership it has
/// not loaded ([isMember] null) where the two controls differ, or an admin
/// check it cannot answer ([isAdmin] null) leaves the button, and a refusal
/// then says why when the call is placed.
bool callRefusedByControls(
  ProtectedCourseStatus? status,
  String other, {
  required Set<String> alwaysReachable,
  required bool? Function(String courseId) isMember,
  required bool? Function(String courseId) isAdmin,
}) {
  if (status == null || status.courses.isEmpty) return false;
  if (alwaysReachable.contains(other)) return false;
  for (final course in status.courses) {
    if (isAdmin(course.roomId) != false) return false;
  }
  for (final course in status.courses) {
    if (course.isAdmin) continue;
    final refused = switch (isMember(course.roomId)) {
      true => course.inCourseCalls == false,
      false => course.outsideCalls == false,
      null => course.inCourseCalls == false && course.outsideCalls == false,
    };
    if (refused) return true;
  }
  return false;
}
