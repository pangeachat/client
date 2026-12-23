import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/subscription/pro_gift/pro_gift.dart';
import 'package:fluffychat/features/subscription/repo_v2/subscription_status_response.dart';
import 'package:fluffychat/pangea/common/network/requests.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';

/// Which given Pro this account has been told about, kept in account data so
/// a second device does not repeat the notice.
extension ProGiftAnnouncements on Client {
  static const _refsKey = 'refs';

  static Set<String> _refsOf(Map<String, Object?>? content) {
    final refs = content?[_refsKey];
    return refs is List ? refs.whereType<String>().toSet() : {};
  }

  Set<String> get _locallyAnnouncedProGiftRefs =>
      _refsOf(accountData[PangeaEventTypes.announcedProGifts]?.content);

  /// The account's record, read from the server every time: this device's
  /// copy can be older than another device's save for as long as its sync
  /// lags, and a decision or a save made from it would repeat or drop a
  /// gift. Joined with this device's copy, which holds a save of its own
  /// that has not synced back. Throws when the server cannot be read.
  Future<Set<String>> _announcedProGiftRefs() async {
    final userId = userID;
    if (userId == null) throw const NotLoggedInException();
    final Map<String, Object?> content;
    try {
      content = await getAccountData(
        userId,
        PangeaEventTypes.announcedProGifts,
      );
    } on MatrixException catch (e) {
      if (e.error == MatrixError.M_NOT_FOUND) {
        return _locallyAnnouncedProGiftRefs;
      }
      rethrow;
    }
    return {..._refsOf(content), ..._locallyAnnouncedProGiftRefs};
  }

  /// The gifts in [status] not yet announced, by this device's copy of the
  /// record. Onboarding decides its pages with it; anything that announces
  /// over the app asks [unannouncedProGifts], which reads the account's own.
  List<ProGift> locallyUnannouncedProGifts(SubscriptionStatusResponse status) {
    final announced = _locallyAnnouncedProGiftRefs;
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
    final gifts = status.proGifts;
    if (gifts.isEmpty) return const [];
    final announced = await _announcedProGiftRefs();
    return gifts
        .where((gift) => !announced.contains(gift.entitlementRef))
        .toList();
  }

  /// Records [gifts] as announced, added to what the account already holds.
  Future<void> markProGiftsAnnounced(Iterable<ProGift> gifts) async {
    final content = {
      _refsKey: {
        ...await _announcedProGiftRefs(),
        for (final gift in gifts) gift.entitlementRef,
      }.toList(),
    };
    await setAccountData(userID!, PangeaEventTypes.announcedProGifts, content);
    // The device's copy follows only when the save syncs back; a status
    // refresh before then must not announce the same gift again.
    accountData[PangeaEventTypes.announcedProGifts] = BasicEvent(
      type: PangeaEventTypes.announcedProGifts,
      content: content,
    );
  }
}
