import 'package:matrix/matrix.dart';
import 'package:sentry_flutter/sentry_flutter.dart' show SentryLevel;

import 'package:fluffychat/features/course_plans/courses/course_plan_room_extension.dart';
import 'package:fluffychat/features/languages/language_model.dart';
import 'package:fluffychat/features/languages/p_language_store.dart';
import 'package:fluffychat/pangea/common/utils/self_describing_error.dart';
import 'package:fluffychat/pangea/spaces/course_participants.dart';

/// "Change course" was asked to move a course with students to a plan in
/// another language (#10258). Nothing was written.
///
/// The picker lists only the course's language, so this is reached from a
/// link that names a plan directly, or when a student joined while the admin
/// was choosing.
class CourseLanguageLockedException implements SelfDescribingError {
  const CourseLanguageLockedException({
    required this.roomId,
    required this.courseLanguage,
    required this.planLanguage,
  });

  final String roomId;
  final String courseLanguage;
  final String planLanguage;

  @override
  SentryLevel? get reportLevel => SentryLevel.warning;

  @override
  Map<String, dynamic> get reportData => {
    'room_id': roomId,
    'course_language': courseLanguage,
    'plan_language': planLanguage,
  };

  @override
  String toString() => 'CourseLanguageLockedException';
}

extension CourseLanguageLock on Room {
  /// The language "Change course" is held to, or null when a plan in any
  /// language may be picked.
  ///
  /// A course is held to its language once a student has joined: their
  /// progress is kept per language, so a course moved to another language
  /// shows them none of it. An admin and the bot are not students, and
  /// neither is someone only invited or asking to join. A course with no
  /// language recorded has nothing to be held to.
  ///
  /// Throws when the member list cannot be loaded: the answer is then
  /// unknown, and the caller must not treat it as "no students".
  Future<LanguageModel?> lockedCourseLanguage() async {
    final code = coursePlan?.l2;
    if (code == null) return null;
    final joined = await requestParticipants([Membership.join], false, true);
    if (CourseParticipants.from(joined).members.isEmpty) return null;
    return PLanguageStore.byLangCode(code) ??
        LanguageModel(langCode: code, displayName: code);
  }

  /// Throws [CourseLanguageLockedException] when a plan in [planLanguage]
  /// would take this course out of the language it is held to. Regional
  /// variants of one language are the same language, as in the plan search.
  Future<void> checkCourseLanguageAllows(String planLanguage) async {
    final courseLanguage = coursePlan?.l2;
    if (courseLanguage == null ||
        _shortCode(courseLanguage) == _shortCode(planLanguage)) {
      return;
    }
    if (await lockedCourseLanguage() == null) return;
    throw CourseLanguageLockedException(
      roomId: id,
      courseLanguage: courseLanguage,
      planLanguage: planLanguage,
    );
  }
}

String _shortCode(String langCode) => langCode.split('-').first;
