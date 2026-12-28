import 'package:matrix/matrix.dart';

import 'package:fluffychat/routes/onboarding/onboarding_state_controller.dart';
import 'package:fluffychat/routes/onboarding/onboarding_steps/free_trial_step.dart';
import 'package:fluffychat/routes/onboarding/onboarding_steps/onboarding_step.dart';
import 'package:fluffychat/routes/onboarding/onboarding_steps/pro_gift_step.dart';

/// The page that closes onboarding after its questions, or null when the last
/// question ends it: the notice of Pro the account was given, else the
/// free-trial offer for an account still to be offered it
/// (onboarding.instructions.md).
OnboardingStep? closingOnboardingStep({
  required Client client,
  required OnboardingStateController state,
}) {
  final gifts = state.trialInfoProvider.proGiftsToAnnounce;
  if (gifts.isNotEmpty) {
    return ProGiftOnboardingStep(
      client: client,
      state: state,
      maxRemainingSteps: 0,
      gifts: gifts,
    );
  }
  if (state.trialInfoProvider.shouldShowTrialPage) {
    return FreeTrialOnboardingStep(
      client: client,
      state: state,
      maxRemainingSteps: 0,
    );
  }
  return null;
}

/// Whether a page follows the last question, so its button reads Next.
bool hasClosingOnboardingStep(OnboardingStateController state) =>
    state.trialInfoProvider.proGiftsToAnnounce.isNotEmpty ||
    state.trialInfoProvider.shouldShowTrialPage;
