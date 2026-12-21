import 'dart:async';

import 'package:flutter/foundation.dart';

import 'package:matrix/matrix.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/utils/init_with_restore.dart';

/// Why the homeserver ended this device's session.
enum ServerSignOutReason {
  /// The refresh token was refused (`403 refresh token isn't valid anymore`
  /// or `401 refresh token does not exist`). The SDK then signs out.
  refusedRenewal,

  /// A sync was answered `M_UNKNOWN_TOKEN` without `soft_logout`. The SDK
  /// then clears this device's copy without telling the server.
  unknownToken,
}

/// The homeserver, not the person, ended this device's session, and the SDK
/// signed the app out.
///
/// The SDK does this on its own and leaves only console lines, and the app
/// treats it like the Logout button. So until this report, a second tab's
/// renewal deleting the first tab's tokens, or a session ended on another
/// device, left no trace (#10070).
class ServerSignOutException implements Exception {
  final ServerSignOutReason reason;
  final MatrixException cause;

  const ServerSignOutException(this.reason, this.cause);

  @override
  String toString() =>
      'The homeserver ended this session (${reason.name}): '
      '${cause.errcode} ${cause.errorMessage}';
}

/// When this app last began ending a session on purpose, per client.
final Expando<DateTime> _chosenSignOutAt = Expando();

/// When a server sign-out was last reported, per client.
final Expando<DateTime> _reportedAt = Expando();

/// A refusal the SDK may sign out on, held until it does, per client.
final Expando<_HeldRefusal> _held = Expando();

class _HeldRefusal {
  final ServerSignOutReason reason;
  final MatrixException error;
  final StackTrace? stackTrace;
  final DateTime at = DateTime.now();

  _HeldRefusal(this.reason, this.error, this.stackTrace);
}

extension ServerSignOutReportExtension on Client {
  /// How long after [markSignOutChosen], or after a report, a refused token
  /// is not reported.
  static const chosenSignOutWindow = Duration(minutes: 2);

  /// How soon after a refusal a sign-out counts as caused by it. The SDK
  /// signs out straight after one.
  static const refusalSignOutWindow = Duration(seconds: 30);

  /// Call before ending a session on purpose: Logout, deleting the account,
  /// or the start-up sign-out of an account from the other environment.
  ///
  /// The SDK's `logout()` does not stop a sync already running. Once the
  /// server has ended the session, that sync is answered `M_UNKNOWN_TOKEN`
  /// like a session the server ended on its own. The mark expires, so a
  /// failed deletion does not silence a later real one for long.
  ///
  /// It also deletes the account's session backup, before the logout that
  /// may fail: else a database that later fails to open would be restored
  /// from it, to a session the learner ended (#9721).
  void markSignOutChosen() {
    _chosenSignOutAt[this] = DateTime.now();
    final name = clientName;
    unawaited(
      deleteSessionBackup(name).catchError(
        (Object e, StackTrace s) => ErrorHandler.logError(
          e: e,
          s: s,
          data: {'client_name': name, 'reason': 'session_backup_not_deleted'},
          level: SentryLevel.warning,
        ),
      ),
    );
  }

  /// Replaced by tests, where the platform keeps no session backup.
  @visibleForTesting
  static Future<void> Function(String clientName) deleteSessionBackup =
      InitWithRestoreExtension.deleteSessionBackup;

  bool get _signOutWasChosen => _within(_chosenSignOutAt[this]);

  /// One sign-out often shows twice: a renewal Synapse refuses with
  /// `M_UNKNOWN_TOKEN` inside the sync loop is also that sync's error.
  bool get _alreadyReported => _within(_reportedAt[this]);

  static bool _within(DateTime? at) =>
      at != null && DateTime.now().difference(at) < chosenSignOutWindow;

  /// [refreshAccessToken], noting a refusal for [watchServerSignOut].
  ///
  /// The SDK signs out after any [MatrixException] from its `onSoftLogout`
  /// callback and keeps the session after any other failure, such as being
  /// offline. So only a [MatrixException] is noted.
  Future<void> refreshAccessTokenReportingRefusal() async {
    try {
      await refreshAccessToken();
    } on MatrixException catch (e, s) {
      _hold(ServerSignOutReason.refusedRenewal, e, s);
      rethrow;
    }
  }

  void _hold(ServerSignOutReason reason, MatrixException e, StackTrace? s) {
    final held = _held[this];
    // The first refusal is the cause; a sync error after it is its echo.
    if (held != null &&
        DateTime.now().difference(held.at) < refusalSignOutWindow) {
      return;
    }
    _held[this] = _HeldRefusal(reason, e, s);
  }

  /// Reports the refusal behind a sign-out the server caused.
  ///
  /// A refusal is a refused renewal ([refreshAccessTokenReportingRefusal]) or
  /// a sync answered `M_UNKNOWN_TOKEN` without `soft_logout`; a soft logout
  /// goes to renewal instead. The SDK may keep the session after either:
  /// another tab sharing this one may have renewed it, and the SDK then
  /// takes that tab's token. So a refusal is only held, and reported when
  /// the app signs out soon after it. A sync that completes, or a sign-in,
  /// drops it. Returns a function that stops watching.
  Future<void> Function() watchServerSignOut() {
    final syncs = onSyncStatus.stream.listen((update) {
      if (update.status == SyncStatus.finished) {
        _held[this] = null;
        return;
      }
      final e = update.error?.exception;
      if (e is! MatrixException) return;
      if (e.error != MatrixError.M_UNKNOWN_TOKEN) return;
      if (e.raw['soft_logout'] == true) return;
      _hold(ServerSignOutReason.unknownToken, e, update.error?.stackTrace);
    });
    final signOuts = onLoginStateChanged.stream.listen(
      (state) {
        final held = _held[this];
        if (state == LoginState.loggedIn) _held[this] = null;
        if (state != LoginState.loggedOut || held == null) return;
        _held[this] = null;
        if (DateTime.now().difference(held.at) > refusalSignOutWindow) return;
        reportServerSignOut(held.reason, held.error, held.stackTrace);
      },
      // A failed start's error, which ClientStartup reports; sent on as it
      // is, its text quotes the statement that failed (#9721).
      // silent-ok: reported by ClientStartup.
      onError: (_) {},
    );
    return () async {
      await syncs.cancel();
      await signOuts.cancel();
    };
  }

  void reportServerSignOut(
    ServerSignOutReason reason,
    MatrixException e, [
    StackTrace? s,
  ]) {
    // silent-ok: the person ended this session; the server only agreed.
    if (_signOutWasChosen) return;
    // silent-ok: this sign-out was reported a moment ago.
    if (_alreadyReported) return;
    _reportedAt[this] = DateTime.now();
    unawaited(
      ErrorHandler.logError(
        e: ServerSignOutException(reason, e),
        s: s ?? StackTrace.current,
        level: SentryLevel.warning,
        tags: {'sign_out_reason': reason.name, 'errcode': e.errcode},
        data: {
          'reason': reason.name,
          'errcode': e.errcode,
          'error': e.errorMessage,
          'status': e.response?.statusCode,
        },
      ),
    );
  }
}
