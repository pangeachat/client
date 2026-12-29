import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/languages/p_language_store.dart';
import 'package:fluffychat/routes/onboarding/onboarding_client_extension.dart';
import 'package:fluffychat/routes/onboarding/onboarding_state_controller.dart';
import 'package:fluffychat/routes/onboarding/onboarding_steps/course_code_onboarding_step.dart';
import 'package:fluffychat/routes/onboarding/onboarding_steps/onboarding_step.dart';
import 'package:fluffychat/routes/onboarding/onboarding_steps/pick_cefr_level_onboarding_step.dart';
import 'package:fluffychat/routes/onboarding/onboarding_steps/pick_language_onboarding_step.dart';
import 'package:fluffychat/routes/onboarding/onboarding_steps/profile_setup_onboarding_step.dart';
import 'package:fluffychat/routes/onboarding/onboarding_steps/user_type_onboarding_step.dart';
import 'package:fluffychat/routes/onboarding/user_type_enum.dart';

/// The pages onboarding opens with: the page it opens on last, the pages
/// before it behind Back. A new run opens on the profile page. An unfinished
/// one ([OnboardingClientExtension.onboardingUnfinished]) opens on the first
/// page whose data isn't saved to the account, with what is saved in [state]
/// (onboarding.instructions.md § What onboarding reads and saves).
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
  // The role page sends someone already in a course past the class-code page
  // (#10384), so a resumed run doesn't put that page back.
  final codePath = [
    profile,
    roleStep,
    if (state.courseProvider.getJoinedCourseRoomId() == null)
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
