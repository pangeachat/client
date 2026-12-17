import 'package:flutter_test/flutter_test.dart';
import 'package:get_storage/get_storage.dart';

import 'package:fluffychat/features/notifications/notifications_request_repo.dart';
import 'package:fluffychat/features/subscription/repo_v2/subscription_management_repo.dart';
import 'package:fluffychat/pangea/common/constants/local.key.dart';
import 'package:fluffychat/routes/chat_list/app_version_util.dart';
import 'storage_clearing_harness.dart';

/// What the device remembers about a checkout in progress and about prompts
/// the learner has already answered has nothing to do with their languages. A
/// language change erased it: a payment made during the change went unnoticed
/// until the next app start, and dismissed prompts came straight back.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const userId = '@learner:example.org';

  final harness = StorageClearingHarness();
  setUpAll(() async {
    await harness.setUpAll();
    await GetStorage.init('subscription_storage');
    await GetStorage.init('version_storage');
  });
  tearDownAll(harness.tearDownAll);

  Future<void> saveState() async {
    await harness.start();
    await SubscriptionManagementRepo.setBeganPayment('month');
    await SubscriptionManagementRepo.setLaunchedBillingPortal();
    await SubscriptionManagementRepo.setDismissedPaywall();
    await NotificationsRequestRepo.updateRequestTimestamp(userId);
    await GetStorage(
      'version_storage',
    ).write(PLocalKey.showedUpdateDialog, DateTime.now().toIso8601String());
  }

  for (final MapEntry(key: name, value: update) in languageSwitches.entries) {
    testWidgets('a $name-language switch keeps it', (tester) async {
      await tester.runAsync(() async {
        await saveState();
        await harness.switchLanguage(update);

        expect(SubscriptionManagementRepo.getBeganPayment(), isTrue);
        expect(SubscriptionManagementRepo.getBeganPaymentPlanId(), 'month');
        expect(SubscriptionManagementRepo.getLaunchedBillingPortal(), isTrue);
        expect(SubscriptionManagementRepo.getDismissedPaywall(), isTrue);
        expect(await NotificationsRequestRepo.canShowRequest(userId), isFalse);
        expect(AppVersionUtil.showedUpdateDialog, isNotNull);
      });
    });
  }

  testWidgets('logging out erases it', (tester) async {
    final context = await harness.pumpLogoutContext(tester);
    await tester.runAsync(() async {
      await saveState();
      await harness.logOut(context);

      expect(SubscriptionManagementRepo.getBeganPayment(), isFalse);
      expect(SubscriptionManagementRepo.getBeganPaymentPlanId(), isNull);
      expect(SubscriptionManagementRepo.getLaunchedBillingPortal(), isFalse);
      expect(SubscriptionManagementRepo.getDismissedPaywall(), isFalse);
      expect(await NotificationsRequestRepo.canShowRequest(userId), isTrue);
      expect(AppVersionUtil.showedUpdateDialog, isNull);
    });
  });
}
