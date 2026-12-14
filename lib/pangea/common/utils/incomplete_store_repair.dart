import 'package:matrix/matrix.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

import 'package:fluffychat/pangea/common/utils/error_handler.dart';

/// A local Matrix store that holds a sync position but not the account data
/// every full sync writes.
///
/// It comes from two web tabs sharing one store (#10070). When both renew the
/// same session, the homeserver refuses the second renewal, and that tab
/// signs out and clears the shared store. The other tab keeps running from
/// memory. It saves its sync position after every sync and its sign-in at its
/// next renewal, but never the rooms and account data that have not changed.
/// A tab started from that store resumes after the position, so the server
/// never sends the missing settings and courses again.
class IncompleteStoreException implements Exception {
  const IncompleteStoreException();

  @override
  String toString() =>
      'The local store had a sync position but no push rules; '
      'cleared it so the account is loaded again from the server';
}

/// The account data type every full sync writes. Synapse always sends the
/// user's push rules in a sync without `since`, so a store that has synced
/// from the start has this entry.
const _alwaysSyncedAccountData = 'm.push_rules';

/// Clears the room and account cache of [database] when it holds a sync
/// position but lacks [_alwaysSyncedAccountData], so the client loads the
/// whole account again with a full sync instead of resuming. Returns whether
/// it did.
///
/// Must run before the client's `init`, which resumes from the stored
/// position. Sign-in details and encryption keys stay.
Future<bool> repairIncompleteStore(
  DatabaseApi database,
  String clientName,
) async {
  final client = await database.getClient(clientName);
  if (client == null || client['prev_batch'] == null) return false;

  final accountData = await database.getAccountData();
  if (accountData.containsKey(_alwaysSyncedAccountData)) return false;

  // Cleared first, so the report only says what happened. A failed clear is
  // the caller's to report.
  await database.clearCache();
  ErrorHandler.logError(
    e: const IncompleteStoreException(),
    s: StackTrace.current,
    level: SentryLevel.warning,
    data: {
      'client_name': clientName,
      'signed_in': client['token'] != null,
      'account_data_count': accountData.length,
    },
  );
  return true;
}
