import 'dart:async';

import 'package:flutter/material.dart';

import 'package:go_router/go_router.dart';
import 'package:matrix/matrix.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

import 'package:fluffychat/features/analytics_data/analytics_data_service.dart';
import 'package:fluffychat/features/authentication/server_sign_out_report.dart';
import 'package:fluffychat/features/shared_signin/shared_signin_web.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/utils/init_with_restore.dart';
import 'package:fluffychat/widgets/adaptive_dialogs/show_ok_cancel_alert_dialog.dart';
import 'package:fluffychat/widgets/fluffy_chat_app.dart';
import 'package:fluffychat/widgets/future_loading_dialog.dart';
import 'package:fluffychat/widgets/matrix.dart';

void pLogoutAction(BuildContext context, {bool? isDestructiveAction}) async {
  // Capture THE account being logged out AND its analytics service up front —
  // BEFORE the confirmation dialog and any other await — so save/flush/logout
  // all target this account even if the active client switches during the flow
  // (never the wrong account's analytics via the active getter).
  final matrix = Matrix.of(context);
  final client = matrix.client;
  final analytics = matrix.analyticsServiceFor(client.clientName);

  // Only the Log out button goes on. The dialog also closes with no answer, on
  // a tap outside it, Escape, Back, or a page change beneath it, such as
  // account setup finishing while it is open; none of those is a yes.
  if (await showOkCancelAlertDialog(
        useRootNavigator: false,
        context: context,
        title: L10n.of(context).areYouSureYouWantToLogout,
        message: L10n.of(context).dontForgetPassword,
        okLabel: L10n.of(context).logout,
        cancelLabel: L10n.of(context).cancel,
      ) !=
      OkCancelResult.ok) {
    return;
  }

  final redirect = client.onLoginStateChanged.stream
      .where((state) => state != LoginState.loggedIn)
      .first
      .then((_) {
        final route = FluffyChatApp.router.state.fullPath;
        if (route == null || !route.contains("/home")) {
          context.go("/home");
        }
      })
      .timeout(const Duration(seconds: 30));

  // Signs this browser out of the teacher dashboard too, at its next visit
  // (owner, 2026-11-16): set before anything here can fail or time out.
  SharedSignIn.markSignedOutOfBoth();
  await showFutureLoadingDialog(
    context: context,
    future: () => logoutAccount(matrix, client, analytics: analytics),
  );
  await redirect;
}

/// Signs [client] out of this device the app's normal way: notifications
/// cleared, cached analytics saved and the final dosage span flushed while the
/// bearer is still valid, then the logout ([saveFlushAndLogout]). Used by the
/// Logout button and by the teacher dashboard's sign-out (admin-dash#235).
/// [analytics] is captured by a caller that must pin it before any await.
Future<void> logoutAccount(
  MatrixState matrix,
  Client client, {
  AnalyticsDataService? analytics,
}) async {
  final service = analytics ?? matrix.analyticsServiceFor(client.clientName);
  await matrix.backgroundPush?.cancelAllNotifications();
  await saveFlushAndLogout(
    // before wiping out locally cached construct data, save it to the server —
    // the CAPTURED account's service, not the active-client getter.
    // No course progress check: it reads outlines over the network, and
    // the save is time-boxed ahead of the logout.
    saveAnalytics: () =>
        service?.updateService.sendLocalAnalyticsToAnalyticsRoom(
          checkCourseProgress: false,
        ) ??
        Future.value(),
    // NON-destructive flush of the final dosage span while the bearer is still
    // valid; the loggedOut listener disposes the services once logout lands.
    flushTelemetry: () => matrix.flushAccountTelemetry(client.clientName),
    logout: () => logOutIfSignedIn(client),
  );
}

/// Logs [client] out unless it is already signed out.
///
/// The save and flush before it can end the session on their own: a token the
/// server already revoked answers M_UNKNOWN_TOKEN and the SDK signs the account
/// out. A second logout then has no token to send and throws (CLIENT-FB2).
/// An account already signed out is where this was going, so it returns.
@visibleForTesting
Future<void> logOutIfSignedIn(Client client) async {
  if (!client.isLogged()) return;
  client.markSignOutChosen();
  await client.logout();
  // Else a database that later fails to open would be restored from it, to a
  // session the learner ended (#9721).
  try {
    await InitWithRestoreExtension.deleteSessionBackup(client.clientName);
  } catch (e, s) {
    ErrorHandler.logError(
      e: e,
      s: s,
      data: {'client_name': client.clientName},
      level: SentryLevel.warning,
    );
  }
}

/// The logout ordering: save cached analytics, then NON-DESTRUCTIVELY flush this
/// account's final dosage span, and only THEN log out — the flush must run while
/// the bearer is still valid (logout invalidates it). Save and flush are
/// best-effort and MUST NOT block or fail the logout:
///  - they are guarded INDEPENDENTLY, so a failing save can't skip the flush;
///  - the analytics save is time-boxed (its network write is otherwise
///    unbounded and would hang the whole logout), with the abandoned future
///    detached so a late failure never surfaces as unhandled; and
///  - logout always runs afterward.
/// The actual service disposal happens on the `loggedOut` listener once logout
/// is confirmed (so a failed logout doesn't tear down a still-live account).
/// Extracted so the ordering is unit-testable.
@visibleForTesting
Future<void> saveFlushAndLogout({
  required Future<void> Function() saveAnalytics,
  required Future<void> Function() flushTelemetry,
  required Future<void> Function() logout,
  Duration saveTimeout = const Duration(seconds: 8),
}) async {
  // Future.sync so a SYNCHRONOUS throw from saveAnalytics is also captured (and
  // can't skip the flush + logout), not just an async rejection.
  final save = Future.sync(saveAnalytics);
  try {
    await save.timeout(saveTimeout);
  } catch (_) {
    // Swallow failure/timeout and detach the abandoned save so a late error
    // from a timed-out write never surfaces as an unhandled async error.
    unawaited(save.catchError((_) {}));
  }
  try {
    await flushTelemetry();
  } catch (_) {
    // Best-effort — never block or fail the logout on the dosage flush.
  }
  await logout();
}
