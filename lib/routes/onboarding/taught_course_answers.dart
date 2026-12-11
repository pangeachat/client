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

  /// How long a course's content may take to load before a page asks
  /// instead: well inside the set-up page's own limit, so a slow server
  /// leads to the languages page rather than to set-up failing.
  final Duration questReadTimeout;

  const TaughtCourseAnswers({
    required this.client,
    required this.courseProvider,
    required this.accountUpdater,
    this.questReadTimeout = const Duration(seconds: 10),
  });

  /// The language the account's course with the latest activity records, the
  /// one the languages page starts on.
  LanguageModel? get latestLanguage =>
      client.taughtCourses.map(_recordedLanguage).nonNulls.firstOrNull;

  /// Saves every answer from the courses and finishes onboarding. Returns false
  /// and saves no answer when a page has to ask: the courses may teach
  /// different languages, the course teaches the device's language or records
  /// none, or its content didn't load in time. The run is then marked started,
  /// so the pages resume it
  /// ([OnboardingClientExtension.setsUpFromTaughtCourses]).
  Future<bool> saveAll() async {
    final quest = await _soleQuest();
    final base =
        PLanguageStore.byLangCode(
          client.savedUserSettings?.sourceLanguage ?? '',
        ) ??
        CourseJoinStep.deviceLanguage;
    final target = PLanguageStore.byLangCode(quest?.targetLanguage ?? '');
    if (quest == null || !CourseJoinStep.canUseCourseLanguage(target, base)) {
      await client.saveOnboardingMark(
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
    await client.saveOnboardingMark(
      'finished',
      client.markOnboardingFinished(),
    );
    return true;
  }

  /// The level of the account's course with the latest activity that teaches
  /// [language] and whose content loads, or null when none does.
  Future<LanguageLevelTypeEnum?> levelFor(LanguageModel language) async {
    // A course that records no language may teach this one too.
    final candidates = client.taughtCourses.where((course) {
      final recorded = _recordedLanguage(course);
      return recorded == null ||
          recorded.langCodeShort == language.langCodeShort;
    });
    // Read together, so the person waits for one read at most.
    final quests = await Future.wait(candidates.map(_quest));
    return quests
        .firstWhereOrNull(
          (quest) =>
              PLanguageStore.byLangCode(
                quest?.targetLanguage ?? '',
              )?.langCodeShort ==
              language.langCodeShort,
        )
        ?.cefrLevel;
  }

  /// The content of the course the answers come from, the one with the latest
  /// activity. Null when the account teaches more than one course and they
  /// don't all record the same language, so the person picks one.
  Future<CoursePlanModel?> _soleQuest() async {
    final courses = client.taughtCourses;
    if (courses.isEmpty) return null;
    final languages = courses
        .map((course) => _recordedLanguage(course)?.langCodeShort)
        .toSet();
    if (courses.length > 1 &&
        (languages.length > 1 || languages.contains(null))) {
      return null;
    }
    return _quest(courses.first);
  }

  /// [course]'s content, or null when it didn't load in time.
  Future<CoursePlanModel?> _quest(Room course) => courseProvider
      .getCourseByRoomId(course.id)
      // silent-ok: content slower than this counts as content that didn't
      // load, and a page asks; a load that fails is reported by the course
      // provider.
      .timeout(questReadTimeout, onTimeout: () => null);

  static LanguageModel? _recordedLanguage(Room course) =>
      PLanguageStore.byLangCode(course.coursePlan?.l2 ?? '');
}
