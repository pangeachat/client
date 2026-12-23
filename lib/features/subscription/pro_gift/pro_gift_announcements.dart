import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/subscription/pro_gift/pro_gift.dart';
import 'package:fluffychat/features/subscription/repo_v2/subscription_status_response.dart';
import 'package:fluffychat/features/user/server_account_data_extension.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';

/// Which given Pro this account has been told about, kept in account data so
/// a second device does not repeat the notice.
extension ProGiftAnnouncements on Client {
  static const _refsKey = 'refs';

  Set<String> get _announcedProGiftRefs {
    final refs =
        accountData[PangeaEventTypes.announcedProGifts]?.content[_refsKey];
    return refs is List ? refs.whereType<String>().toSet() : {};
  }

  /// The gifts in [status] not yet announced, by this device's copy of the
  /// record. Onboarding decides its pages with it; anything that announces
  /// over the app asks [unannouncedProGifts], which reads the account's own.
  List<ProGift> locallyUnannouncedProGifts(SubscriptionStatusResponse status) {
    final announced = _announcedProGiftRefs;
    return status.proGifts
        .where((gift) => !announced.contains(gift.entitlementRef))
        .toList();
  }

  /// The gifts in [status] this account has not been told about. Throws when
  /// the server cannot be read: nothing is then known about what another
  /// device announced, and a repeat is worse than a notice one open later.
  Future<List<ProGift>> unannouncedProGifts(
    SubscriptionStatusResponse status,
  ) async {
    if (status.proGifts.isEmpty) return const [];
    await readMissingAccountData(PangeaEventTypes.announcedProGifts);
    return locallyUnannouncedProGifts(status);
  }

  /// Records [gifts] as announced, added to what the account already holds.
  Future<void> markProGiftsAnnounced(Iterable<ProGift> gifts) async {
    await readMissingAccountData(PangeaEventTypes.announcedProGifts);
    final refs = {
      ..._announcedProGiftRefs,
      for (final gift in gifts) gift.entitlementRef,
    };
    final content = {_refsKey: refs.toList()};
    await setAccountData(userID!, PangeaEventTypes.announcedProGifts, content);
    // The device's copy follows only when the save syncs back; a status
    // refresh before then must not announce the same gift again.
    accountData[PangeaEventTypes.announcedProGifts] = BasicEvent(
      type: PangeaEventTypes.announcedProGifts,
      content: content,
    );
  }
}
