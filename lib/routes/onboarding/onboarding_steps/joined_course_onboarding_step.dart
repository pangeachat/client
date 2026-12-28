import 'package:matrix/matrix.dart';

import 'package:fluffychat/routes/onboarding/onboarding_state_controller.dart';
import 'package:fluffychat/routes/onboarding/onboarding_steps/closing_onboarding_step.dart';
import 'package:fluffychat/routes/onboarding/onboarding_steps/onboarding_step.dart';

class JoinedCourseOnboardingStep extends OnboardingStep {
  const JoinedCourseOnboardingStep({
    required super.client,
    required super.state,
    required super.maxRemainingSteps,
  });

  /// A closing page can follow (closingOnboardingStep), so this page is not
  /// always the last step — [maxRemainingSteps] has to say so, or
  /// its button reads "Let's go" with a page still to come.
  static JoinedCourseOnboardingStep next({
    required Client client,
    required OnboardingStateController state,
  }) => JoinedCourseOnboardingStep(
    client: client,
    state: state,
    maxRemainingSteps: hasClosingOnboardingStep(state) ? 1 : 0,
  );

  @override
  Future<OnboardingStep?> execute() async =>
      closingOnboardingStep(client: client, state: state);

  @override
  OnboardingStep? skip() => closingOnboardingStep(client: client, state: state);
}
