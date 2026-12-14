import 'dart:async';

import 'package:matrix/matrix.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

import 'package:fluffychat/pangea/common/utils/error_handler.dart';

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

extension ServerSignOutReportExtension on Client {
  /// How long after [markSignOutChosen], or after a report, a refused token
  /// is not reported.
  static const chosenSignOutWindow = Duration(minutes: 2);

  /// How soon after a sync answered with an unknown token a sign-out counts
  /// as caused by it. The SDK clears the store straight after that sync.
  static const unknownTokenSignOutWindow = Duration(seconds: 30);

  /// Call before ending a session on purpose: Logout, deleting the account,
  /// or the start-up sign-out of an account from the other environment.
  ///
  /// The SDK's `logout()` does not stop a sync already running. Once the
  /// server has ended the session, that sync is answered `M_UNKNOWN_TOKEN`
  /// like a session the server ended on its own. The mark expires, so a
  /// failed deletion does not silence a later real one for long.
  void markSignOutChosen() => _chosenSignOutAt[this] = DateTime.now();

  bool get _signOutWasChosen => _within(_chosenSignOutAt[this]);

  /// One sign-out often shows twice: a renewal Synapse refuses with
  /// `M_UNKNOWN_TOKEN` inside the sync loop is also that sync's error.
  bool get _alreadyReported => _within(_reportedAt[this]);

  static bool _within(DateTime? at) =>
      at != null && DateTime.now().difference(at) < chosenSignOutWindow;

  /// [refreshAccessToken], reporting a refusal the SDK will sign out on.
  ///
  /// The SDK signs out after any [MatrixException] from its `onSoftLogout`
  /// callback and keeps the session after any other failure, such as being
  /// offline. So only a [MatrixException] is reported.
  Future<void> refreshAccessTokenReportingRefusal() async {
    try {
      await refreshAccessToken();
    } on MatrixException catch (e, s) {
      reportServerSignOut(ServerSignOutReason.refusedRenewal, e, s);
      rethrow;
    }
  }

  /// Reports a sign-out that follows a sync answered `M_UNKNOWN_TOKEN`
  /// without `soft_logout`. A soft logout goes to renewal instead, which
  /// [refreshAccessTokenReportingRefusal] covers.
  ///
  /// The SDK announces the sync's error before it decides what to do with
  /// it, and it may keep the session: another tab sharing this one may have
  /// renewed it, and the SDK then takes that tab's token. So the error is
  /// only remembered here, and reported when the app does sign out soon
  /// after it. Returns a function that stops watching.
  Future<void> Function() watchUnknownTokenSignOut() {
    MatrixException? pending;
    StackTrace? pendingStack;
    DateTime? pendingAt;
    final errors = onSyncStatus.stream.listen((update) {
      final e = update.error?.exception;
      if (e is! MatrixException) return;
      if (e.error != MatrixError.M_UNKNOWN_TOKEN) return;
      if (e.raw['soft_logout'] == true) return;
      pending = e;
      pendingStack = update.error?.stackTrace;
      pendingAt = DateTime.now();
    });
    final signOuts = onLoginStateChanged.stream.listen((state) {
      final e = pending;
      final at = pendingAt;
      if (state == LoginState.loggedIn) pending = null;
      if (state != LoginState.loggedOut || e == null || at == null) return;
      pending = null;
      if (DateTime.now().difference(at) > unknownTokenSignOutWindow) return;
      reportServerSignOut(ServerSignOutReason.unknownToken, e, pendingStack);
    });
    return () async {
      await errors.cancel();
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
