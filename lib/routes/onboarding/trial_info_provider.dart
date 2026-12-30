import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/subscription/pro_gift/pro_gift.dart';
import 'package:fluffychat/features/subscription/pro_gift/pro_gift_announcements.dart';
import 'package:fluffychat/features/subscription/repo_v2/subscription_status_response.dart';
import 'package:fluffychat/routes/onboarding/onboarding_client_extension.dart';

/// What onboarding's last page is decided from: the free-trial offer, or the
/// notice of Pro the account was given.
abstract class TrialInfoProvider {
  bool get shouldShowTrialPage;

  Future<void> setShowedTrialPage();

  /// The Pro this account was given and has not been told about, which the
  /// last page announces in place of the trial offer.
  List<ProGift> get proGiftsToAnnounce;

  Future<void> markProGiftsAnnounced(List<ProGift> gifts);
}

class ClientTrialInfoProvider implements TrialInfoProvider {
  final Client client;
  final bool inTrialWindow;

  /// The subscription status the app already loaded, or null while it is
  /// loading or failed. Called when a step is decided, not at construction:
  /// the status may still be loading when onboarding starts.
  final SubscriptionStatusResponse? Function() subscriptionStatus;

  /// Whether a seat invitation is still unsettled: stored and not yet
  /// opened, or opened and waiting for the teacher's approval. Read when a
  /// step is decided, like [subscriptionStatus].
  final bool Function() invitationWaiting;

  const ClientTrialInfoProvider({
    required this.client,
    required this.inTrialWindow,
    required this.subscriptionStatus,
    required this.invitationWaiting,
  });

  /// An account with a paid plan, a seat or a comp already has access, and a
  /// student whose seat may still come must not spend the trial meanwhile, so
  /// the free-trial offer is skipped for both.
  @override
  bool get shouldShowTrialPage =>
      inTrialWindow &&
      !client.showedTrialPage &&
      subscriptionStatus()?.hasActiveNonTrialAccess != true &&
      !invitationWaiting();

  @override
  Future<void> setShowedTrialPage() => client.setShowedTrialPage();

  @override
  List<ProGift> get proGiftsToAnnounce {
    final status = subscriptionStatus();
    return status == null
        ? const []
        : client.locallyUnannouncedProGifts(status);
  }

  @override
  Future<void> markProGiftsAnnounced(List<ProGift> gifts) =>
      client.markProGiftsAnnounced(gifts);
}

class MockTrialInfoProvider implements TrialInfoProvider {
  @override
  bool get shouldShowTrialPage => false;

  @override
  Future<void> setShowedTrialPage() async {}

  @override
  List<ProGift> get proGiftsToAnnounce => const [];

  @override
  Future<void> markProGiftsAnnounced(List<ProGift> gifts) async {}
}
