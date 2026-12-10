import 'package:collection/collection.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/course_plans/courses/course_plan_model.dart';
import 'package:fluffychat/features/course_plans/courses/course_plan_room_extension.dart';
import 'package:fluffychat/features/languages/language_model.dart';
import 'package:fluffychat/features/languages/p_language_store.dart';
import 'package:fluffychat/pangea/spaces/client_spaces_extension.dart';
import 'package:fluffychat/routes/onboarding/account_updater.dart';
import 'package:fluffychat/routes/onboarding/course_provider.dart';
import 'package:fluffychat/routes/onboarding/onboarding_client_extension.dart';
import 'package:fluffychat/routes/onboarding/onboarding_steps/course_join_step.dart';
import 'package:fluffychat/routes/onboarding/user_type_enum.dart';
import 'package:fluffychat/routes/settings/settings_learning/language_level_type_enum.dart';

/// Onboarding's answers for an account that already teaches a course, such as
/// one made on the teacher dashboard, taken from its courses instead of asked
/// (onboarding.instructions.md): it teaches, it speaks the device's language,
/// and it teaches its course's language at its course's level. The onboarding
/// pages ask only what the courses can't answer.
class TaughtCourseAnswers {
  final Client client;
  final CourseProvider courseProvider;
  final AccountUpdater accountUpdater;

  const TaughtCourseAnswers({
    required this.client,
    required this.courseProvider,
    required this.accountUpdater,
  });

  /// The language the account's course with the latest activity records, the
  /// one the languages page starts on.
  LanguageModel? get latestLanguage =>
      client.taughtCourses.map(_recordedLanguage).nonNulls.firstOrNull;

  /// Saves every answer from the courses and finishes onboarding. Returns false
  /// and saves no answer when a page has to ask: the courses teach different
  /// languages, the course teaches the device's language or records none, or
  /// its content didn't load. The run is then marked started, so the pages
  /// resume it ([OnboardingClientExtension.setsUpFromTaughtCourses]).
  Future<bool> saveAll() async {
    final quest = await _soleQuest();
    final base =
        PLanguageStore.byLangCode(
          client.savedUserSettings?.sourceLanguage ?? '',
        ) ??
        CourseJoinStep.deviceLanguage;
    final target = PLanguageStore.byLangCode(quest?.targetLanguage ?? '');
    if (quest == null || !CourseJoinStep.canUseCourseLanguage(target, base)) {
      await OnboardingClientExtension.saveMark(
        'started',
        client.markOnboardingStarted(),
      );
      return false;
    }

    await accountUpdater.updateProfile((profile) {
      return profile.copyWith(
        userSettings: profile.userSettings.copyWith(
          sourceLanguage: base!.langCode,
          targetLanguage: target!.langCode,
          cefrLevel: quest.cefrLevel,
          selfIdentifiedRole: client.selfIdentifiedRole ?? UserType.teacher,
        ),
      );
    });
    await OnboardingClientExtension.saveMark(
      'finished',
      client.markOnboardingFinished(),
    );
    return true;
  }

  /// The level of the account's course that teaches [language], the one with
  /// the latest activity, or null when none does or its content didn't load.
  Future<LanguageLevelTypeEnum?> levelFor(LanguageModel language) async {
    final course = client.taughtCourses.firstWhereOrNull(
      (course) =>
          _recordedLanguage(course)?.langCodeShort == language.langCodeShort,
    );
    if (course == null) return null;

    final quest = await courseProvider.getCourseByRoomId(course.id);
    if (quest == null) return null;
    final questLanguage = PLanguageStore.byLangCode(quest.targetLanguage);
    return questLanguage?.langCodeShort == language.langCodeShort
        ? quest.cefrLevel
        : null;
  }

  /// The content of the course the answers come from: the one with the latest
  /// activity, preferring one that records its language. Null when the
  /// account's courses record different languages, so the person picks one.
  Future<CoursePlanModel?> _soleQuest() async {
    final courses = client.taughtCourses;
    final languages = courses
        .map(_recordedLanguage)
        .nonNulls
        .map((language) => language.langCodeShort)
        .toSet();
    if (languages.length > 1) return null;

    final course =
        courses.firstWhereOrNull((c) => _recordedLanguage(c) != null) ??
        courses.firstOrNull;
    if (course == null) return null;
    return courseProvider.getCourseByRoomId(course.id);
  }

  static LanguageModel? _recordedLanguage(Room course) =>
      PLanguageStore.byLangCode(course.coursePlan?.l2 ?? '');
}
