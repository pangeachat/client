import 'package:sentry_flutter/sentry_flutter.dart' show SentryLevel;

import 'package:fluffychat/features/course_plans/courses/course_missions_event.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/constants/can_do_term.dart';
import 'package:fluffychat/pangea/common/utils/self_describing_error.dart';

/// A course has no Can-Do list of its own that the app can read, so it shows
/// none: a course never shows its quest in place of its own list
/// (content-lifecycle, "Course spaces"; client#9828).
///
/// A missing list is fixed by any course admin opening the course, whose app
/// saves it from the quest; meanwhile a student is told to try again. A
/// damaged list waits for an admin to choose the quest again.
class CourseListUnreadableException implements SelfDescribingError {
  const CourseListUnreadableException({
    required this.problem,
    required this.roomId,
    required this.questId,
  });

  final CourseListProblem problem;

  /// Null for a course previewed before joining.
  final String? roomId;
  final String questId;

  /// The line shown above the next step: a missing list is a wait, a damaged
  /// one needs the admin.
  String message(L10n l10n) => switch (problem) {
    CourseListProblem.missing => l10n.courseCanDoListUnavailable(
      CanDoTerm.singular,
    ),
    CourseListProblem.damaged => l10n.courseCanDoListUnreadable(
      CanDoTerm.singular,
    ),
  };

  /// A course its members cannot use is an error whatever the cause.
  @override
  SentryLevel? get reportLevel => SentryLevel.error;

  @override
  Map<String, dynamic> get reportData => {
    'room_id': ?roomId,
    'quest_id': questId,
  };

  /// One report per course per app session, whichever surface finds it
  /// first: the course page or the map's rebuild.
  String get reportKey => 'course-list-unreadable:${roomId ?? questId}';

  /// The title of the report, so it names no room or quest.
  @override
  String toString() => 'CourseListUnreadableException: ${problem.name}';
}
