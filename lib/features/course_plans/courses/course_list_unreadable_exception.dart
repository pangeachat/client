import 'package:sentry_flutter/sentry_flutter.dart' show SentryLevel;

import 'package:fluffychat/features/course_plans/courses/course_missions_event.dart';
import 'package:fluffychat/features/quests/models/quest_plan_model.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/constants/can_do_term.dart';
import 'package:fluffychat/pangea/common/utils/self_describing_error.dart';

/// A course has no Can-Do list of its own that the app can read, so it shows
/// none: a course never shows its quest in place of its own list
/// (content-lifecycle, "Course spaces"; client#9828).
///
/// A course admin is asked to confirm the course's quest, which then rebuilds
/// the list ([questToConfirm]); meanwhile everyone else sees the error.
class CourseListUnreadableException implements SelfDescribingError {
  const CourseListUnreadableException({
    required this.problem,
    required this.roomId,
    required this.questId,
    this.questToConfirm,
  });

  final CourseListProblem problem;

  /// Null when the caller does not name the course's room.
  final String? roomId;
  final String questId;

  /// The course's quest, for a course admin to confirm once the app is sure
  /// the list is missing (the server has none either) or damaged, and the
  /// quest is still in the CMS. Null otherwise: the page offers a retry.
  final QuestPlan? questToConfirm;

  CourseListUnreadableException withQuestToConfirm(QuestPlan quest) =>
      CourseListUnreadableException(
        problem: problem,
        roomId: roomId,
        questId: questId,
        questToConfirm: quest,
      );

  /// The line shown above the next step: a missing list may still be a wait,
  /// until the server says it has none; a damaged one needs the admin.
  String message(L10n l10n) => switch (problem) {
    CourseListProblem.missing when questToConfirm != null =>
      l10n.courseCanDoListMissing(CanDoTerm.singular),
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

  /// One report per course per app session, from the course page or its
  /// preview.
  String get reportKey => 'course-list-unreadable:${roomId ?? questId}';

  /// The title of the report, so it names no room or quest.
  @override
  String toString() => 'CourseListUnreadableException: ${problem.name}';
}

/// The server has a Can-Do list for a course whose synced state has none:
/// the sync missed it. The page keeps its retry; the arrival reloads it.
class CourseListNotSyncedException implements SelfDescribingError {
  const CourseListNotSyncedException();

  @override
  SentryLevel? get reportLevel => SentryLevel.warning;

  @override
  Map<String, dynamic> get reportData => const {};

  @override
  String toString() => 'CourseListNotSyncedException';
}
