import 'dart:async';

import 'package:flutter/foundation.dart';

import 'package:matrix/matrix.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

import 'package:fluffychat/features/user/user_constants.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';

/// This device's copy of the account lacked joined rooms or saved settings
/// that the server has, so the client loaded the whole account again.
///
/// On web every tab shares one copy. When two tabs renew the same session,
/// the homeserver refuses the second renewal, and that tab signs out and
/// clears the copy. The other tab keeps running from memory. It saves its
/// sync position after every sync and its sign-in at its next renewal, but
/// never the rooms and account data that have not changed. A tab started
/// from that copy resumes after the position, so the server never sends the
/// missing courses and settings again (#10070).
class IncompleteLocalStoreException implements Exception {
  const IncompleteLocalStoreException();

  @override
  String toString() =>
      "This device's copy of the account lacked joined rooms or saved "
      'settings the server has; loading the account again from the server';
}

/// Per client, the accounts already checked this session. Start-up code can
/// ask more than once; one check is enough, and two at once could each
/// reload the account.
final Expando<Set<String>> _checked = Expando();

extension LocalStoreCheckExtension on Client {
  /// How long the check waits for a sync to bring a room or the settings
  /// the server has but this copy lacks, before counting them as missing.
  @visibleForTesting
  static Duration syncWait = const Duration(seconds: 10);

  /// Compares this device's copy of the account with the server, once the
  /// first sync is done, and loads the whole account again when the copy
  /// lacks a joined room or the saved settings. Returns whether it did.
  ///
  /// A missing piece of the copy never comes back on its own: later syncs
  /// carry only changes. So the check reads the server, not a marker in the
  /// copy, which later syncs can restore while rooms are still missing.
  /// The settings are compared with the stored copy, not with
  /// [accountData], which code reading the server may have filled in.
  ///
  /// The reload empties the room list until its full sync is stored, so an
  /// open chat shows as unavailable for that time. That is the price of a
  /// copy that would otherwise stay incomplete for good.
  ///
  /// A failed request leaves the account unchecked, so a later call tries
  /// again.
  Future<bool> reloadIfLocalStoreIncomplete() async {
    final startUserId = userID;
    if (startUserId == null) return false;
    final checked = _checked[this] ??= {};
    if (!checked.add(startUserId)) return false;
    try {
      return await _reloadIfIncomplete(startUserId);
    } catch (_) {
      checked.remove(startUserId);
      rethrow;
    }
  }

  Future<bool> _reloadIfIncomplete(String userId) async {
    await firstSyncReceived;
    if (userID != userId || prevBatch == null) return false;

    var missingRooms = await _joinedRoomsMissingHere();
    var missingSettings = await _settingsMissingHere(userId);
    if (missingRooms.isNotEmpty || missingSettings) {
      // A room joined, or settings saved, while the requests were out
      // arrive in the next sync.
      await onSync.stream.first.timeout(
        syncWait,
        onTimeout: () => SyncUpdate(nextBatch: ''),
      );
      missingRooms = await _joinedRoomsMissingHere();
      missingSettings = await _settingsMissingHere(userId);
    }

    if (missingRooms.isEmpty && !missingSettings) return false;
    if (userID != userId) return false;

    await clearCache();
    ErrorHandler.logError(
      e: const IncompleteLocalStoreException(),
      s: StackTrace.current,
      level: SentryLevel.warning,
      data: {
        'missing_room_count': missingRooms.length,
        'missing_settings': missingSettings,
      },
    );
    return true;
  }

  Future<List<String>> _joinedRoomsMissingHere() async {
    final joined = await getJoinedRooms();
    return joined.where((id) => getRoomById(id) == null).toList();
  }

  /// Whether the server has the account's settings and the stored copy
  /// does not.
  Future<bool> _settingsMissingHere(String userId) async {
    final stored = await database.getAccountData();
    if (stored.containsKey(UserConstants.userProfile)) return false;
    try {
      await getAccountData(userId, UserConstants.userProfile);
      return true;
    } on MatrixException catch (e) {
      // silent-ok: the server has no settings either, so the copy is not
      // missing them.
      if (e.error == MatrixError.M_NOT_FOUND) return false;
      rethrow;
    }
  }
}
