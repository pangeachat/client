import 'package:matrix/matrix.dart';

import 'package:fluffychat/pangea/common/network/requests.dart';

/// Per client, `<user id> <type>` of the account data its server answered
/// that the account has none of. Remembered for the session, so code that
/// asks on every navigation, as the onboarding decision does, asks once.
final Expando<Set<String>> _confirmedMissing = Expando();

extension ServerAccountDataExtension on Client {
  /// Fills in account data of [type] that this device's copy lacks, from the
  /// server, so a save or a decision made from it starts from what the account
  /// really holds.
  ///
  /// The device's copy can lack account data the account has while still
  /// holding its sync position, and a sync from there never sends it again.
  /// A save built on the missing value then replaced the account's own: a
  /// browser tab started without the account's `profile` saved one with no
  /// languages over it (#10068).
  ///
  /// Returns normally when the copy already has it, when the server's copy is
  /// now in [accountData], and when the server answers that the account has
  /// none (404), which leaves [accountData] without it. Throws when the server
  /// cannot be read, since nothing is then known about the account's copy.
  Future<void> readMissingAccountData(String type) async {
    if (accountData.containsKey(type)) return;
    final userId = userID;
    if (userId == null) throw const NotLoggedInException();
    final missing = _confirmedMissing[this] ??= {};
    if (missing.contains('$userId $type')) return;

    final Map<String, Object?> content;
    try {
      content = await getAccountData(userId, type);
    } on MatrixException catch (e) {
      if (e.error == MatrixError.M_NOT_FOUND) {
        if (userID == userId) missing.add('$userId $type');
        return;
      }
      rethrow;
    }

    // A sync that arrived while the request was out is at least as new.
    if (accountData.containsKey(type) || userID != userId) return;
    accountData[type] = BasicEvent(type: type, content: content);
  }
}
