import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'package:http/http.dart' show ClientException;
import 'package:matrix/matrix.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

import 'package:fluffychat/features/analytics_data/analytics_database.dart';
import 'package:fluffychat/features/authentication/email_link_not_clicked.dart';
import 'package:fluffychat/features/connection_status/device_offline_exception.dart';
import 'package:fluffychat/features/protected_courses/protected_refusal.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/config/environment.dart';
import 'package:fluffychat/pangea/common/network/pangea_http_exception.dart';
import 'package:fluffychat/pangea/common/network/requests.dart';
import 'package:fluffychat/pangea/common/utils/deferred_part_reload.dart';
import 'package:fluffychat/pangea/common/utils/renderer_crash_reload.dart';
import 'package:fluffychat/pangea/common/utils/repeated_error_counter.dart';
import 'package:fluffychat/pangea/common/utils/self_describing_error.dart';
import 'package:fluffychat/utils/platform_infos.dart';

class ErrorHandler {
  ErrorHandler();

  static Future<void> initialize() async {
    // Only a build positively identified as staging or production (see
    // Environment.sentryEnvironment) inits Sentry: local-dev and
    // misconfigured-build errors are visible in the console already, and
    // reporting them mislabelled buries staging/production signal (#8505).
    // Every capture below no-ops without init.
    final sentryEnvironment = Environment.sentryEnvironment;
    if (sentryEnvironment != null) {
      await startSentry(() async {
        await SentryFlutter.init(
          (options) => configureSentry(options, sentryEnvironment),
        );
        await applyBuildTags();
      });
    }

    // Error handling. Both global sinks route through [logError] rather than
    // capturing directly, so a failure arriving here gets the same severity
    // table and grouping key as one reported from a repo — a raw
    // [Sentry.captureException] gets neither.
    FlutterError.onError = onFlutterError;

    PlatformDispatcher.instance.onError = (exception, stack) {
      onUncaughtError(exception, stack);
      return true;
    };
  }

  /// Completes when Sentry has started; null when it is not starting.
  static Future<void>? _sentryStarting;

  /// Runs [start], during which [logError] holds its reports. Sentry drops a
  /// report made before it is ready, and on web that takes as long as
  /// downloading its script. The language list loads meanwhile, so its quick
  /// failures were never reported (#10125).
  ///
  /// Returns after [maxWait] even if [start] has not finished, so that the app
  /// opens when the script's host never answers (#10129). Reports stay held
  /// until [start] does finish.
  @visibleForTesting
  static Future<void> startSentry(
    Future<void> Function() start, {
    Duration maxWait = const Duration(seconds: 3),
  }) {
    final started = Completer<void>();
    _sentryStarting = started.future;
    Future<void> run() async {
      try {
        await start();
      } finally {
        _sentryStarting = null;
        started.complete();
      }
    }

    // silent-ok: Sentry itself is what is missing, so nothing can report it.
    return run().timeout(maxWait, onTimeout: () {});
  }

  /// The options [initialize] starts Sentry with. Split out so a test can
  /// start the real SDK on them.
  @visibleForTesting
  static void configureSentry(
    SentryFlutterOptions options,
    String environment,
  ) {
    options.dsn = Environment.sentryDsn;
    options.tracesSampleRate = 0.02;
    options.environment = environment;
    // To list the app's packages, the SDK reads every licence before it sends
    // the first error. If the NOTICES asset fails to load, that read never
    // ends and the error is lost (#10116). The list carries no versions.
    options.reportPackages = false;
  }

  /// Runs the app's startup, [body], so that an error no caller handled
  /// reaches [onUncaughtError] on web too.
  ///
  /// Flutter web stores [PlatformDispatcher.onError] but never calls it
  /// (flutter/flutter#100277), so on web the sink [initialize] installs is
  /// dead. An unawaited future's error escaped to the browser instead, where
  /// Sentry's JavaScript handler reported it with one runtime frame, no user
  /// and no grouping key — every unrelated `ClientException: Failed to fetch`
  /// landed in one catch-all issue (CLIENT-B01, #9190). A guarded zone keeps
  /// those errors in Dart. Off web [body] runs as is: [PlatformDispatcher]
  /// already covers it there.
  ///
  /// Errors raised outside Dart, such as from browser extensions or injected
  /// scripts, still arrive through Sentry's browser handler.
  ///
  /// [body] must initialize the binding and call `runApp` itself — Flutter
  /// requires the two to share a zone.
  ///
  /// [guard] is whether this is a web build. Tests set it, because the suite
  /// runs on the VM, where the web branch could not otherwise be exercised.
  static void runGuarded(
    void Function() body, {
    @visibleForTesting bool guard = kIsWeb,
  }) {
    if (guard) {
      runZonedGuarded(body, onUncaughtError);
    } else {
      body();
    }
  }

  /// The sink for an error no caller handled: [PlatformDispatcher.onError]
  /// off web, the zone [runGuarded] opens on web.
  static void onUncaughtError(Object e, StackTrace s) =>
      _logUnhandledError(e, s);

  /// The [FlutterError.onError] sink. Overriding the default sink must not
  /// drop [FlutterError.presentError]: without it a debug build discards
  /// every framework error — no console output, no `flutter run` log line —
  /// and a rendering bug thrown on every frame produces nothing anywhere a
  /// developer looks (#8677). Release builds skip it, so their surfacing is
  /// exactly what it was: the Sentry report alone.
  ///
  /// [report] is whether this build reports framework errors to Sentry. Tests
  /// set it, because the suite runs as a debug desktop build, which does not.
  @visibleForTesting
  static Future<void> onFlutterError(
    FlutterErrorDetails details, {
    @visibleForTesting bool? report,
  }) async {
    if (kDebugMode) FlutterError.presentError(details);
    if (report ?? (!kDebugMode || PlatformInfos.isMobile)) {
      await _logUnhandledError(details.exception, details.stack);
    }
  }

  /// How many times each error has reached [onUncaughtError] or
  /// [onFlutterError] this session.
  static final _unhandledErrorCounts = RepeatedErrorCounter();

  static const String _repeatCountTag = 'repeat_count';

  /// [logError] for an error no caller handled, capped for one that repeats.
  /// A broken renderer throws the same error on every frame: one staging tab
  /// sent 165,427 events in 3.5 days and used up the org's Sentry quota
  /// (CLIENT-EZG, #9887). The first report carries the signal, so only the
  /// 1st, 10th, 100th, … occurrence is reported, each repeat with its count.
  static Future<void> _logUnhandledError(Object e, StackTrace? s) async {
    // Checked before counting, so an occurrence that is never reported does
    // not move a later one off its report.
    if (!shouldReport(e)) return;
    // Before the repeat cap, so a crash that could not reload at first gets
    // another try each time it throws. It is still reported.
    RendererCrashReload.instance.handle(e, s);
    final occurrences = _unhandledErrorCounts.record(e, s);
    // silent-ok: a repeat between powers of ten is counted, not reported; the
    // next report carries the count.
    if (!RepeatedErrorCounter.isReported(occurrences)) return;
    await logError(
      e: e,
      s: s,
      data: {},
      tags: occurrences == 1 ? null : {_repeatCountTag: '$occurrences'},
    );
  }

  @visibleForTesting
  static void resetUnhandledErrorCountsForTest() =>
      _unhandledErrorCounts.clear();

  /// Puts [Environment.sentryBuildTags] on the global scope, so every event
  /// says which build produced it — including the native crashes and app-start
  /// failures the SDK captures without passing through [logError], which a
  /// per-report tag would miss.
  @visibleForTesting
  static Future<void> applyBuildTags() async => Sentry.configureScope(
    (scope) => Environment.sentryBuildTags.forEach(scope.setTag),
  );

  /// Whether [e] belongs in Sentry at all. [UnsubscribedException] does not:
  /// it is control flow — an unsubscribed user reaching a paid endpoint — and
  /// repos-and-error-handling.instructions.md states it is never reported.
  ///
  /// The invariant is enforced here, at the one sink, rather than by an
  /// `is! UnsubscribedException` guard at each call site. The guard had been
  /// copied to four sites while every hand-rolled repo that bypasses
  /// [BaseRepo], every `showFutureLoadingDialog`, and the global
  /// unhandled-async sink in [initialize] had no guard at all — so it reached
  /// production
  /// as `Instance of 'UnsubscribedException'` (CLIENT-E4T, #8373). A rule
  /// copied per call site drifts; a rule with one home cannot.
  static bool shouldReport(Object? e) {
    if (e is UnsubscribedException) return false;
    // silent-ok: no access token means the client is logged out. Reads that
    // run during logout land here, and nothing in code can fix that (#9738).
    if (e is NotLoggedInException) return false;
    // silent-ok: sign-out deleted the analytics store under a read that was
    // still running, the same race as above (#9802), or a reload closed the
    // store it replaced under one (#10085). A store closed by anything else
    // is still reported.
    if (e is AnalyticsDatabaseClosedException &&
        (e.closedBySignOut || e.closedByReload)) {
      return false;
    }
    // A request timeout while the app is not resumed describes the device's
    // sleep, not the network: the OS suspends the socket and every pending
    // timer fires together on wake (repos-and-error-handling § Severity policy; #9132).
    if (e is TimeoutException && _appNotResumed) return false;
    // silent-ok: a read declined because the device is offline. The banner
    // already says so, and an offline device reports nothing
    // (connection-status.instructions.md, "Reporting to the team").
    if (e is DeviceOfflineException) return false;
    // silent-ok: the learner confirmed an emailed link before clicking it.
    // The dialog tells them to click it; nothing in code can fix it.
    if (e is MatrixException && e.isEmailLinkNotYetClicked) return false;
    // silent-ok: a Protected course's control refusing an action is the
    // product working, and the app already tells the learner why
    // (CLIENT-F8E). `unavailable` (the server unable to read the controls)
    // and any control this client does not know are still reported.
    if (ProtectedRefusal.fromError(e)?.isDecision == true) return false;
    return true;
  }

  static bool get _appNotResumed {
    final state = WidgetsBinding.instance.lifecycleState;
    return state != null && state != AppLifecycleState.resumed;
  }

  /// Keys already reported this session via [logErrorOnce].
  static final Set<String> _reportedOnceKeys = {};

  /// The [SelfDescribingError]s already reported, so a failure that reaches
  /// two handlers is still one event.
  static final Expando<bool> _reportedErrors = Expando();

  /// The grouping key and session cap key for the expired-token condition.
  static const List<String> _expiredTokenFingerprint = [
    'pangea-auth',
    'expired-matrix-token',
  ];

  /// Whether [e] is an expired (or otherwise invalidated) Matrix access token
  /// surfacing as a failed call. One expired token fails every surface at
  /// once — each call in flight at app boot 401s before the SDK's soft-logout
  /// refresh lands — so the condition scattered into seven per-endpoint
  /// Sentry issues (CLIENT-EHD/-EBG/-EBK/-EBM/-EBH/-EED/-EBJ, #8698) at
  /// ~30 events/day. [logError] collapses everything matching here into one
  /// grouping ([_expiredTokenFingerprint]) and one report per app session.
  ///
  /// Four shapes, all the same condition:
  /// - the Matrix SDK's own `M_UNKNOWN_TOKEN` failure;
  /// - a choreo 401 — choreo validates the bearer via Synapse WhoAmI, and an
  ///   expired token makes that check itself 401;
  /// - a Pangea Synapse-module 401 — the homeserver rejecting the bearer
  ///   directly, under either of the module's path prefixes (the versioned
  ///   `/_synapse/client/pangea/v1/…` and the `unstable/org.pangea/…`
  ///   endpoints — `room_preview` there landed as its own per-endpoint
  ///   issue, CLIENT-EKC, #9061);
  /// - a CMS read answered 403 ([_isCmsReadDenied]) — the same rejection,
  ///   one hop later and mislabelled.
  ///
  /// Any other 401 or 403 (a 401 with no expired-token detail, a 403 on a
  /// write) keeps its own per-endpoint grouping and is never capped.
  static bool _isExpiredTokenError(Object e) {
    if (e is MatrixException) return e.error == MatrixError.M_UNKNOWN_TOKEN;
    if (e is! PangeaHttpException) return false;
    if (e.statusCode == 403) return _isCmsReadDenied(e);
    if (e.statusCode != 401) return false;
    return (e.detail?.contains('Matrix WhoAmI non-200 (401)') ?? false) ||
        e.path.startsWith('/_synapse/client/pangea') ||
        e.path.startsWith('/_synapse/client/unstable/org.pangea');
  }

  /// Whether [e] is a CMS read denied with Payload's generic 403. The CMS
  /// validates the bearer through its own Synapse whoami hop; a rejected
  /// token makes that hop 401, the auth strategy swallows it into "no user",
  /// and the read rule denies with a detail-less 403. Every collection the
  /// client reads admits any Matrix user, so on a read that 403 can only be
  /// the token — it landed in the same boot burst as the 401s, one hop later,
  /// as its own error-level issue (CLIENT-EBF, #8372). Writes are left out:
  /// their rules are per-role, so a 403 there can be a real permission bug
  /// and keeps the 403 row of the severity table.
  static bool _isCmsReadDenied(PangeaHttpException e) =>
      e.method == 'GET' && e.path.startsWith('/cms/api/');

  /// The grouping key and session cap key for a request that never reached a
  /// server.
  static const List<String> _noResponseFingerprint = [
    'pangea-network',
    'no-response',
  ];

  /// Whether [e] is a request that got no response at all — offline, DNS,
  /// CORS, a blocked request. `package:http` raises every one of those as a
  /// [ClientException] (on mobile it wraps the socket failure in one); a
  /// status code would mean a server answered. A dead connection fails every
  /// surface at once, the same shape as the expired token — one learner
  /// offline for seven seconds produced ten flag reports (CLIENT-EGM) on top
  /// of a 3,588-event catch-all (CLIENT-5XY, #8890) — so it collapses the same
  /// way: one grouping, one report per app session, warning per the
  /// no-response row of the severity table.
  static bool _isNoResponse(Object e) => e is ClientException;

  @visibleForTesting
  static void resetReportedOnceKeysForTest() => _reportedOnceKeys.clear();

  /// The [logErrorOnce] keys spent this session — how a test asserts that a
  /// degrade path actually reported rather than swallowing its failure.
  @visibleForTesting
  static Set<String> get reportedOnceKeysForTest =>
      Set.unmodifiable(_reportedOnceKeys);

  /// [logError], capped at one report per app session per [key]. For known
  /// recurring degrade paths — e.g. a joined course whose quest plan no longer
  /// resolves, retried on every sync (#8083) — the first event per session
  /// carries the signal (Sentry tallies affected users per issue); each repeat
  /// is pure event volume. Returns whether this call reported.
  ///
  /// [cause] is as for [logError].
  static Future<bool> logErrorOnce({
    required String key,
    required Object e,
    Object? cause,
    StackTrace? s,
    required Map<String, dynamic> data,
    SentryLevel? level,
    Map<String, String>? tags,
  }) async {
    // Checked before the key is spent, so suppressing control flow does not
    // consume the one report a genuine failure on this key is owed.
    if (!shouldReport(cause ?? e)) return false;
    if (!_reportedOnceKeys.add(key)) return false;
    await logError(
      e: e,
      cause: cause,
      s: s,
      data: data,
      level: level,
      tags: tags,
    );
    return true;
  }

  /// Reports [e] to Sentry at [level], defaulting to the one severity table
  /// ([PangeaHttpException.severityOf]): a timeout, a request that never
  /// reached a server, and the routine statuses (401, 404, 410, 429) are
  /// warnings, everything else — including any other failure carrying no HTTP
  /// status — an error. Severity is a property of the
  /// failure, not of the author's judgment at the call site, so it is decided
  /// here rather than at each of ~240 reporting sites, which is where it
  /// drifted before (repos-and-error-handling.instructions.md § Severity
  /// policy). An explicit [level] still wins: a caller with context the
  /// failure lacks may escalate.
  ///
  /// There is deliberately no `m:` message parameter. One existed and was
  /// silently dropped whenever [e] was non-null — `captureException(e ?? ...)`
  /// only ever read it in the no-exception case — so 37 call sites passed a
  /// hand-written message that reached `debugPrint` and nothing else, and
  /// searching Sentry for one of our own strings returned nothing (#8660).
  /// Put the description in [e] instead; it is what Sentry actually reports.
  ///
  /// [e] is required for the same reason: a report with no error attached
  /// carried no information the moment `m` stopped backing it.
  ///
  /// [tags] are searchable in Sentry, unlike [data], which rides a breadcrumb.
  ///
  /// A [PangeaHttpException] additionally reaches Sentry with an explicit
  /// grouping key ([PangeaHttpException.fingerprintOf]) so it lands in an issue
  /// per status + endpoint. Sentry groups by stack trace otherwise, and these
  /// all share one frame in [Requests], so every HTTP failure in the app
  /// collapsed into a single catch-all issue (#8469).
  ///
  /// A [SelfDescribingError] adds its own data to the report, and is reported
  /// once however many handlers pass it here.
  ///
  /// [cause] is the failure [e] stands in for, when [e] is a fixed error sent
  /// in its place because the failure's own text can carry something that
  /// must not reach Sentry (a room id that is a credential for a call). Only
  /// [e] is sent; [cause] decides, as if it were reported itself, whether to
  /// report at all, the default level, and the once-per-session collapse of
  /// an expired token or a request that never reached a server, so a stand-in
  /// cannot report an outage a second time.
  static Future<void> logError({
    required Object e,
    Object? cause,
    StackTrace? s,
    required Map<String, dynamic> data,
    SentryLevel? level,
    Map<String, String>? tags,
  }) async {
    final failure = cause ?? e;
    if (!shouldReport(failure)) return;
    // silent-ok: the page is reloading, which is the fix. If the part fails
    // again after the reload, that failure is reported.
    if (DeferredPartReload.instance.handle(failure)) return;
    if (cause != null) level ??= PangeaHttpException.severityOf(cause);

    if (e is SelfDescribingError) {
      if (_reportedErrors[e] ?? false) return;
      _reportedErrors[e] = true;
    }

    // One condition is one report regardless of which call surfaced it. An
    // expired token or a connection that never reaches a server fails every
    // in-flight call at once, so each collapses into a single grouping and
    // one report per app session ([logErrorOnce] semantics — the first event
    // carries the signal, Sentry tallies users) at warning, per the 401 and
    // no-response rows of the severity table.
    final collapsed = _isExpiredTokenError(failure)
        ? _expiredTokenFingerprint
        : _isNoResponse(failure)
        ? _noResponseFingerprint
        : null;
    if (collapsed != null && !_reportedOnceKeys.add(collapsed.last)) return;

    debugPrint("error message: $e");
    final stackTrace = s ?? StackTrace.current;

    void send() => _send(
      e,
      stackTrace: stackTrace,
      data: data,
      level: level,
      collapsed: collapsed,
      tags: tags,
    );
    // Not awaited: the app may be in use while Sentry is still starting, and
    // a caller that awaits its report must not be held up with it.
    final starting = _sentryStarting;
    if (starting == null) {
      send();
    } else {
      unawaited(starting.then((_) => send()));
    }
  }

  static void _send(
    Object e, {
    required StackTrace stackTrace,
    required Map<String, dynamic> data,
    required SentryLevel? level,
    required List<String>? collapsed,
    required Map<String, String>? tags,
  }) {
    // A self-describing error carries data that no call site has to pass,
    // such as an undecodable response's status and lengths.
    final reported = e is SelfDescribingError
        ? {...data, ...e.reportData}
        : data;
    Sentry.addBreadcrumb(Breadcrumb(data: reported));
    debugPrint(reported.toString());

    Sentry.captureException(
      e,
      stackTrace: stackTrace,
      withScope: (scope) {
        scope.level =
            level ??
            (e is SelfDescribingError ? e.reportLevel : null) ??
            (collapsed != null
                ? SentryLevel.warning
                : PangeaHttpException.severityOf(e));
        final fingerprint = collapsed ?? PangeaHttpException.fingerprintOf(e);
        if (fingerprint != null) scope.fingerprint = fingerprint;
        tags?.forEach(scope.setTag);
      },
    );
  }
}

class ErrorCopy {
  Object error;
  ErrorCopy(this.error);

  int? get errorCode => PangeaHttpException.statusCodeOf(error);

  String toLocalizedString(BuildContext context) {
    try {
      final L10n l10n = L10n.of(context);

      if (error is TimeoutException) {
        return l10n.errorTryAgainSoon;
      }

      switch (errorCode) {
        // Waiting is the remedy, so the generic "try again later" default
        // would overstate the outage (#8705).
        case 429:
          return l10n.errorRateLimited;
        case 502:
        case 504:
        case 500:
          return l10n.error502504Desc;
        case 520:
          return l10n.error520Desc;
        case 404:
          return l10n.error404Desc;
        case 405:
          return l10n.error405Desc;
        case 601:
          return l10n.errorDisableITUserDesc;
        case 602:
          return l10n.errorDisableIGCUserDesc;
        case 603:
          return l10n.errorDisableITClassDesc;
        case 604:
          return l10n.errorDisableIGCClassDesc;
        default:
          return l10n.errorTryAgainLater;
      }
    } catch (e, s) {
      ErrorHandler.logError(e: e, s: s, data: {});
      return L10n.of(context).errorTryAgainLater;
    }
  }
}
