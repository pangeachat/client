import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/languages/p_language_store.dart';
import 'package:fluffychat/pangea/spaces/client_spaces_extension.dart';
import 'package:fluffychat/routes/onboarding/onboarding_client_extension.dart';
import 'package:fluffychat/routes/onboarding/onboarding_state_controller.dart';
import 'package:fluffychat/routes/onboarding/onboarding_steps/course_code_onboarding_step.dart';
import 'package:fluffychat/routes/onboarding/onboarding_steps/onboarding_step.dart';
import 'package:fluffychat/routes/onboarding/onboarding_steps/pick_cefr_level_onboarding_step.dart';
import 'package:fluffychat/routes/onboarding/onboarding_steps/pick_language_onboarding_step.dart';
import 'package:fluffychat/routes/onboarding/onboarding_steps/profile_setup_onboarding_step.dart';
import 'package:fluffychat/routes/onboarding/onboarding_steps/user_type_onboarding_step.dart';
import 'package:fluffychat/routes/onboarding/taught_course_answers.dart';
import 'package:fluffychat/routes/onboarding/user_type_enum.dart';

/// The pages onboarding opens with: the page it opens on last, the pages
/// before it behind Back. A new run opens on the profile page. An unfinished
/// one ([OnboardingClientExtension.onboardingUnfinished]) opens on the first
/// page whose data isn't saved to the account, with what is saved in [state]
/// (onboarding.instructions.md § What onboarding reads and saves). An account
/// that already teaches a course has pages of its own ([_taughtCoursesPath]).
///
/// The profile and level pages are told apart by their own marks, since
/// sign-up already sets a name and the profile has a default level. The
/// class-code page saves nothing to the account, so the languages decide. With
/// the level saved and no page left after it, the run opens on the level page,
/// whose Next ends onboarding.
List<OnboardingStep> resumedOnboardingPath(
  Client client,
  OnboardingStateController state,
) {
  if (client.taughtCourses.isNotEmpty) return _taughtCoursesPath(client, state);

  final profile = ProfileSetupOnboardingStep(
    client: client,
    state: state,
    maxRemainingSteps: 5,
  );
  if (!client.onboardingUnfinished) return [profile];

  final roleStep = UserTypeOnboardingStep(
    client: client,
    state: state,
    maxRemainingSteps: 4,
  );
  final role = state.userType;
  if (role == null) {
    return client.onboardingProfileSaved ? [profile, roleStep] : [profile];
  }

  final teacher = role == UserType.teacher;
  final codePath = [
    profile,
    roleStep,
    CourseCodeOnboardingStep(
      client: client,
      state: state,
      maxRemainingSteps: teacher ? 3 : 2,
    ),
  ];

  final settings = client.savedUserSettings;
  final base = PLanguageStore.byLangCode(settings?.sourceLanguage ?? '');
  final target = PLanguageStore.byLangCode(settings?.targetLanguage ?? '');
  if (base == null || target == null) return codePath;

  state
    ..setBaseLanguage(base)
    ..setTargetLanguage(target);
  final level = PickCefrLevelOnboardingStep(
    client: client,
    state: state,
    maxRemainingSteps: teacher ? 1 : 0,
  );
  final levelPath = [
    ...codePath,
    PickLanguageOnboardingStep(
      client: client,
      state: state,
      maxRemainingSteps: teacher ? 2 : 1,
    ),
    level,
  ];
  if (!client.onboardingLevelSaved) return levelPath;

  state.setLanguageLevel(settings?.cefrLevel);
  final next = level.nextStep(role);
  return next == null ? levelPath : [...levelPath, next];
}

/// The pages for an account that already teaches a course, when the set-up
/// page could not take every answer from its courses (TaughtCourseAnswers):
/// the languages page, starting on its course's language, and the level page
/// only when none of its courses teaches the language picked. Its role is
/// teacher unless it saved one, and nothing comes before or after these pages.
/// With its languages saved, the run opens on the level page, whose Next ends
/// onboarding.
List<OnboardingStep> _taughtCoursesPath(
  Client client,
  OnboardingStateController state,
) {
  state
    ..setFromTaughtCourses()
    ..setUserType(state.userType ?? UserType.teacher);

  final settings = client.savedUserSettings;
  final target = PLanguageStore.byLangCode(settings?.targetLanguage ?? '');
  if (target == null) {
    state.setTargetLanguage(
      TaughtCourseAnswers(
        client: client,
        courseProvider: state.courseProvider,
        accountUpdater: state.accountUpdater,
      ).latestLanguage,
    );
    return [
      PickLanguageOnboardingStep(
        client: client,
        state: state,
        maxRemainingSteps: 1,
      ),
    ];
  }

  state
    ..setBaseLanguage(PLanguageStore.byLangCode(settings?.sourceLanguage ?? ''))
    ..setTargetLanguage(target);
  if (client.onboardingLevelSaved) state.setLanguageLevel(settings?.cefrLevel);
  return [
    PickCefrLevelOnboardingStep(
      client: client,
      state: state,
      maxRemainingSteps: 0,
    ),
  ];
}
