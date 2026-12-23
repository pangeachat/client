import 'package:fluffychat/features/subscription/pro_gift/pro_gift.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/routes/onboarding/onboarding_steps/onboarding_step.dart';

/// Onboarding's last page for an account that was given Pro: the one-time
/// notice, in place of the free-trial offer.
class ProGiftOnboardingStep extends OnboardingStep {
  final List<ProGift> gifts;

  const ProGiftOnboardingStep({
    required super.client,
    required super.state,
    required super.maxRemainingSteps,
    required this.gifts,
  });

  @override
  bool get customView => true;

  /// A failed save does not hold the person in onboarding; the app then
  /// announces the gift once more on its next open.
  @override
  Future<OnboardingStep?> execute() async {
    try {
      await state.trialInfoProvider.markProGiftsAnnounced(gifts);
    } catch (e, s) {
      ErrorHandler.logError(e: e, s: s, data: {});
    }
    return null;
  }

  @override
  OnboardingStep? skip() {
    throw StateError("Cannot skip the Pro gift onboarding step");
  }
}
