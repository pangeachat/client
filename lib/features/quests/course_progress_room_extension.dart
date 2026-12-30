import 'dart:math';

import 'package:matrix/matrix.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

import 'package:fluffychat/features/analytics/client_analytics_extension.dart';
import 'package:fluffychat/features/course_plans/courses/course_plan_room_extension.dart';
import 'package:fluffychat/features/quests/can_do_stars.dart';
import 'package:fluffychat/features/quests/course_language_scope.dart';
import 'package:fluffychat/features/quests/course_progress_event.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';

/// A learner's analytics room as the home of their course progress records,
/// one per course, keyed by the course room id (client#9643), and of their
/// one stars record (#10087).
extension CourseProgressRoomExtension on Room {
  /// The record stored for [courseRoomId], or null when there is none or it
  /// can't be read.
  CourseProgressEvent? courseProgress(String courseRoomId) {
    final state = getState(PangeaEventTypes.courseProgress, courseRoomId);
    if (state == null) return null;
    final record = CourseProgressEvent.fromJson(state.content);
    if (record == null) {
      // Its dates can't be read, so they can't be kept; the next write
      // replaces the record.
      ErrorHandler.logErrorOnce(
        key: 'course-progress-unreadable:$courseRoomId',
        e: 'Stored course progress record could not be read',
        data: {'analyticsRoomId': id, 'courseRoomId': courseRoomId},
        level: SentryLevel.warning,
      );
    }
    return record;
  }

  /// Every course's record that can be read.
  List<CourseProgressEvent> get courseProgressRecords => [
    for (final courseRoomId
        in states[PangeaEventTypes.courseProgress]?.keys ?? const <String>[])
      ?courseProgress(courseRoomId),
  ];

  /// The learner's best XP and stars on each Can-Do, or null when none are
  /// stored yet.
  CanDoStars? get canDoStars => switch (getState(PangeaEventTypes.canDoStars)) {
    final state? => CanDoStars.fromJson(state.content),
    null => null,
  };

  /// Stores [stars] as the learner's.
  Future<void> setCanDoStars(CanDoStars stars) => client.setRoomStateWithKey(
    id,
    PangeaEventTypes.canDoStars,
    '',
    stars.toJson(),
  );

  /// Stores [record] as [courseRoomId]'s.
  Future<void> setCourseProgress(
    String courseRoomId,
    CourseProgressEvent record,
  ) => client.setRoomStateWithKey(
    id,
    PangeaEventTypes.courseProgress,
    courseRoomId,
    record.toJson(),
  );
}

/// The progress saved for a course in another language than the learner's
/// current one, which the app resolves no live progress for.
extension SavedCourseProgressClientExtension on Client {
  /// The record saved for [course], read from its language's analytics room
  /// as the client holds it now. Null for a course in the learner's
  /// language, one not joined, and when there is no record to read.
  CourseProgressEvent? savedCourseProgress(Room course) {
    if (course.membership != Membership.join ||
        CourseLanguageScope.courseInTargetLanguage(course)) {
      return null;
    }
    final language = CourseLanguageScope.courseLanguage(course);
    if (language == null) return null;
    return ownAnalyticsRoomLocal(lang: language)?.courseProgress(course.id);
  }

  /// The Can-Dos that record leaves complete, against the XP [course] asks
  /// for now. Null when there is no record, so a caller can tell "nothing
  /// saved" from "nothing complete".
  Set<String>? savedCompletedCanDos(Room course) {
    final record = savedCourseProgress(course);
    if (record == null) return null;
    final threshold = course.xpToCompleteMission;
    return {
      for (final MapEntry(key: id, value: canDo) in record.canDos.entries)
        if (max(canDo.bestXpIn(record.xpToComplete), canDo.breakdown.total) >=
            threshold)
          id,
    };
  }
}
