import 'package:sentry_flutter/sentry_flutter.dart' show SentryLevel;

import 'package:fluffychat/pangea/common/network/pangea_http_exception.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';

/// A read that was suppressed by a [RateLimitPause] rather than attempted.
///
/// Typed so a caller can tell "we deliberately did not ask" from "the request
/// failed": the two want opposite handling on a display surface — a failure
/// may empty it, a suppression must leave what is already there alone. The
/// `toString()` matters for the same reason it does on `MissingQuestException`
/// — without it any report arrives in Sentry as
/// `Instance of 'RateLimitedException'` (repos-and-error-handling doc).
class RateLimitedException implements Exception {
  @override
  String toString() =>
      'RateLimitedException: read suppressed — the backend returned 429';
}

/// A repo-wide pause after the backend rate-limits us (HTTP 429).
///
/// A 429 is a statement about RATE, not about the key that happened to see it,
/// so it pauses every read on the budget rather than that one key. Per-key
/// backoff structurally cannot honour it: the world map hydrates one key per
/// visible pin, so K keys each backing off independently still emit
/// K/cooldown requests — at the 2026-08-04 incident's K=104 that is 104/min
/// against a 60/min budget, still saturated. Only a pause that ignores the key
/// restores the invariant "we stop when the server says stop", independent of
/// K. `ActivityPlanRepo` reached the same conclusion first (#8160); the
/// mechanism was extracted here and every holder now shares [choreoReads]
/// rather than keeping its own copy.
///
/// **One instance per budget, never one global instance.** The boundary that
/// matters is the budget, not the class or the repo: reads the same limiter
/// counts together share an instance, and reads it counts apart never do. The
/// instances that exist are static fields here, so the set is readable in one
/// place instead of inferred from which repo happens to hold what.
class RateLimitPause {
  RateLimitPause({this.duration = defaultDuration});

  /// The one pause for choreo's activity-read budget.
  ///
  /// Every read it covers — the activity plan and its batch form, the quest
  /// listing, the map's bbox query — is metered by the server against a single
  /// `read` budget. Holding one pause per repo would mean a 429 on the quest
  /// listing left the plan reads hammering on until they earned their own,
  /// which honours the rate statement on neither: the server said stop, not
  /// "stop asking this way". Deliberately not wider — choreo meters the
  /// subscription surface separately, so an activity 429 must never stall
  /// checkout, and the LLM endpoints have their own budget again.
  static final RateLimitPause choreoReads = RateLimitPause();

  /// Matches the window choreo's limiter meters over.
  static const Duration defaultDuration = Duration(seconds: 60);

  final Duration duration;

  /// Earliest wall-clock time reads on this budget may resume.
  DateTime? _until;

  /// The clock for every pause and for the backoff state that travels with
  /// them. Backoff is wall-clock, so tests would otherwise need real delays.
  ///
  /// One seam for the whole subsystem, on purpose: a holder that kept its own
  /// left a test advancing one clock while the other stayed frozen, so the
  /// pause never lapsed and the failure read as broken suppression logic rather
  /// than as clocks out of step. Assigned only by tests — it is not marked
  /// `@visibleForTesting` because `ActivityPlanRepo` must READ it from another
  /// library to stay on the same clock, and the annotation would forbid exactly
  /// the thing that keeps them in agreement.
  static DateTime Function() now = DateTime.now;

  /// Whether reads on this budget are currently suppressed. Clears itself once
  /// the window has lapsed — a throttle is transient, never terminal.
  bool get isPaused {
    final until = _until;
    if (until == null) return false;
    if (now().isBefore(until)) return true;
    _until = null;
    return false;
  }

  /// How long reads on this budget still have to wait; zero when not paused.
  Duration get remaining =>
      isPaused ? _until!.difference(now()) : Duration.zero;

  /// Whether [error] means the backend throttled us — a 429, or a read a
  /// pause suppressed. The one test display surfaces use to pick the
  /// "wait a moment and try again" copy over their own failure copy, which
  /// would otherwise misdirect (a throttle is not a connection problem, and
  /// retrying later than a minute is not needed) (#8705).
  static bool isRateLimited(Object? error) =>
      error is RateLimitedException ||
      PangeaHttpException.statusCodeOf(error) == 429;

  /// Starts the pause when [error] is the backend asking us to stop (429).
  /// Any other failure says something about the request, not about our rate:
  /// pausing on those would let one bad row take down every read on the
  /// budget.
  ///
  /// Waits exactly as long as the server's `Retry-After` says, falling back to
  /// [duration] only when it sent none. Guessing is what the fallback is for,
  /// and guessing short is expensive: a 429 costs the server ~100x less than a
  /// success, so retrying early adds load precisely when it should be shedding
  /// it (the 2026-08-04 staging latch).
  void recordFailure(Object? error) {
    if (PangeaHttpException.statusCodeOf(error) == 429) {
      _until = now().add(PangeaHttpException.retryAfterOf(error) ?? duration);
    }
  }

  /// The [_until] this pause's suppression was last reported for. Distinct
  /// from [_until] itself: a pause is armed and cleared many times over a
  /// session (every 429 restarts it), and every read suppressed during ONE
  /// window must collapse into a single Sentry event — reporting every
  /// suppressed read would spend the event budget as fast as the reads that
  /// got suppressed (a camera pan alone can hit this dozens of times), while
  /// reporting once per app session would go silent across a whole session of
  /// intermittent 429s (client#8507).
  DateTime? _lastReportedUntil;

  /// Reports this pause's OWN suppression to Sentry at `info` — visibility
  /// that a read was deliberately skipped, not an error, since the 429 that
  /// armed the pause was already captured once by [recordFailure]'s caller.
  /// No-ops when not currently paused, or when this activation ([_until]) was
  /// already reported. Returns whether this call actually reported — the seam
  /// tests assert on, same pattern as `reportCourseOutlineFailure`.
  ///
  /// Call from inside the repo method at the exact point it returns
  /// [RateLimitedException] instead of asking — that keeps this the repo's
  /// report, not a caller's (repos-and-error-handling.instructions.md § the
  /// repo reports, the caller does not). [data] is repo-specific context
  /// (quest id, viewport bounds, ...) attached to the one event the
  /// activation gets.
  bool reportSuppressionOnce(Map<String, dynamic> data) {
    final until = _until;
    if (until == null || _lastReportedUntil == until) return false;
    _lastReportedUntil = until;
    ErrorHandler.logError(
      e: RateLimitedException(),
      s: StackTrace.current,
      data: data,
      level: SentryLevel.info,
    );
    return true;
  }

  /// Drops the pause. For tests, and for an explicit user-initiated refresh,
  /// which must never be suppressed. Also clears the report gate so a fresh
  /// activation after this point gets its own event rather than being read as
  /// a repeat of whatever was last reported.
  void reset() {
    _until = null;
    _lastReportedUntil = null;
  }
}
