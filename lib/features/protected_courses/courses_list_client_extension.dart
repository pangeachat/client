import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/protected_courses/protected_course_status_store.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/spaces/client_spaces_extension.dart';

/// The most courses a managed student who cannot join other courses can have
/// with no Courses list: the rail and the phone bar show each course instead,
/// and the bar has room for two, the shortcut and the Courses item's place
/// (managed-accounts.instructions.md).
const int maxCoursesWithoutCoursesList = 2;

/// Whether this account's Courses list is shown, and what the rail, the phone
/// bar and the app tour show in its place.
extension CoursesListClientExtension on Client {
  /// Whether a course invitation waits for this account.
  bool get hasCourseInvite =>
      rooms.any((r) => r.isSpace && r.membership == Membership.invite);

  /// This account's joined courses, in the Courses list's order.
  List<Room> joinedCoursesInListOrder(L10n l10n) => [
    for (final course in sortedCourses(l10n))
      if (course.membership == Membership.join) course,
  ];

  Iterable<Room> get _joinedCourses =>
      rooms.where((r) => r.isSpace && r.membership == Membership.join);

  /// Whether the Courses list itself is hidden: for a managed student who
  /// cannot join other courses and has no more than
  /// [maxCoursesWithoutCoursesList] courses, the list would only repeat them.
  /// Kept while a course invitation waits: the Courses list is where an
  /// invited course is opened.
  bool get hidesCoursesList =>
      ProtectedCourseStatusStore.instance.hidesAddCourse(userID) &&
      !hasCourseInvite &&
      _joinedCourses.length <= maxCoursesWithoutCoursesList;

  /// The course the app tour's Courses step opens while the list is hidden:
  /// the first in the list's order, which is the rail's first course and the
  /// phone bar's shortcut. Null while the list is shown.
  Room? coursesTourCourse(L10n l10n) =>
      hidesCoursesList ? joinedCoursesInListOrder(l10n).firstOrNull : null;

  /// Whether the app tour's Courses step has nothing to point at, so it is
  /// skipped: the list is hidden and there is no course in its place.
  bool get skipsCoursesTourStep => hidesCoursesList && _joinedCourses.isEmpty;
}
