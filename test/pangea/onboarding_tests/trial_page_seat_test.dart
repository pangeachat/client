import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart' as matrix;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:fluffychat/features/subscription/repo_v2/subscription_status_response.dart';
import 'package:fluffychat/routes/onboarding/trial_info_provider.dart';

/// An account that already has Pro (a seat, a comp or a paid plan) is not
/// offered the free trial during onboarding ("7 DAYS FREE / Claim your
/// trial"): it has its access. The decision reads the subscription status the
/// app already loaded.
void main() {
  sqfliteFfiInit();

  SubscriptionStatusResponse status(List<Map<String, dynamic>> entitlements) =>
      SubscriptionStatusResponse.fromJson({
        'access_level': 'full',
        'entitlements': entitlements,
        'trial_eligible': true,
        'trial_claimed': false,
      });

  Map<String, dynamic> entitlement(String type, {String state = 'active'}) => {
    'entitlementRef': '$type:1',
    'type': type,
    'status': state,
    'ends_at': DateTime.now().add(const Duration(days: 30)).toIso8601String(),
  };

  group('SubscriptionStatusResponse.hasActiveNonTrialAccess', () {
    test('an active seat, comp or paid plan counts', () {
      for (final type in ['seat', 'comp', 'paid']) {
        expect(
          status([entitlement(type)]).hasActiveNonTrialAccess,
          isTrue,
          reason: type,
        );
      }
    });

    test('no access, ended access, or only a trial does not', () {
      for (final entitlements in [
        <Map<String, dynamic>>[],
        [entitlement('seat', state: 'canceled')],
        [entitlement('comp', state: 'expired')],
        [entitlement('trial')],
      ]) {
        expect(
          status(entitlements).hasActiveNonTrialAccess,
          isFalse,
          reason: '$entitlements',
        );
      }
    });
  });

  group('ClientTrialInfoProvider.shouldShowTrialPage', () {
    late matrix.Client client;

    setUp(() async {
      client = matrix.Client(
        'trial-page-seat',
        database: await matrix.MatrixSdkDatabase.init(
          'trial-page-seat',
          database: await databaseFactoryFfi.openDatabase(':memory:'),
          sqfliteFactory: databaseFactoryFfi,
        ),
      );
    });

    ClientTrialInfoProvider provider({
      SubscriptionStatusResponse? Function()? subscriptionStatus,
      bool invitationWaiting = false,
    }) => ClientTrialInfoProvider(
      client: client,
      inTrialWindow: true,
      subscriptionStatus: subscriptionStatus ?? () => status([]),
      invitationWaiting: () => invitationWaiting,
    );

    test('an account given Pro or paying for it skips the trial page', () {
      for (final type in ['seat', 'comp', 'paid']) {
        expect(
          provider(
            subscriptionStatus: () => status([entitlement(type)]),
          ).shouldShowTrialPage,
          isFalse,
          reason: type,
        );
      }
    });

    test('without Pro the trial page shows as before', () {
      expect(provider().shouldShowTrialPage, isTrue);
      expect(
        provider(
          subscriptionStatus: () => status([entitlement('trial')]),
        ).shouldShowTrialPage,
        isTrue,
        reason: 'the trial the app claimed at signup is what the page offers',
      );
    });

    test('a status that has not loaded does not hide the trial page', () {
      expect(
        provider(subscriptionStatus: () => null).shouldShowTrialPage,
        isTrue,
      );
    });

    // Rough edge #1 (hand test 2026-10-28): a student who signed up through
    // an invitation with a different address waits for the teacher's
    // approval. They have no seat yet, but must not be offered (and so burn)
    // the trial while the seat may still come.
    test('a student whose seat invitation is not settled yet skips the '
        'trial page', () {
      expect(provider(invitationWaiting: true).shouldShowTrialPage, isFalse);
    });

    test('the status is read when the step is decided, not when onboarding '
        'starts (it may still be loading then)', () {
      SubscriptionStatusResponse? loaded;
      final p = provider(subscriptionStatus: () => loaded);
      expect(p.shouldShowTrialPage, isTrue);
      loaded = status([entitlement('seat')]);
      expect(p.shouldShowTrialPage, isFalse);
    });
  });
}
