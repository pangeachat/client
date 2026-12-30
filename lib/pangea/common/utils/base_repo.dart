import 'dart:async';
import 'dart:convert';

import 'package:flutter/widgets.dart';

import 'package:async/async.dart';
import 'package:http/http.dart' hide BaseRequest, BaseResponse;
import 'package:matrix/matrix_api_lite/utils/logs.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

import 'package:fluffychat/pangea/common/network/pangea_http_exception.dart';
import 'package:fluffychat/pangea/common/network/requests.dart';
import 'package:fluffychat/pangea/common/utils/base_request.dart';
import 'package:fluffychat/pangea/common/utils/base_response.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/pangea/common/utils/error_response_parser.dart';
import 'package:fluffychat/pangea/common/utils/repo_cache.dart';
import 'package:fluffychat/pangea/common/utils/repo_cache_item.dart';
import 'package:fluffychat/widgets/future_loading_dialog.dart';
import 'package:fluffychat/widgets/matrix.dart';

abstract class BaseRepo<
  TRequest extends BaseRequest,
  TResponse extends BaseResponse
> {
  final RepoCache<TResponse> cache;

  final Map<String, Future<Result<TResponse>>> _inflightCache = {};

  /// The read already running for [request], if one is. Lets a subclass that
  /// reads several keys in one call join a single read that started first,
  /// instead of issuing a second request for the same content — the same
  /// de-duplication [get] does for itself, made available to a path that does
  /// not go through it.
  @protected
  Future<Result<TResponse>>? inFlightFor(TRequest request) =>
      _inflightCache[request.storageKey];

  final Duration cacheDuration;
  final Duration timeout;
  final TResponse Function(Map<String, dynamic>) responseFromJson;
  final ErrorResponseParser? errorResponseParser;

  late final Future<void> _cacheInit = cache.init().then((_) {
    _cacheLoaded = true;
  });

  bool _cacheLoaded = false;

  /// Completes once [getCached] can see what is on disk. A persistent cache
  /// loads asynchronously, and a read before then misses.
  Future<void> get cacheReady => _cacheInit;

  /// Whether [cacheReady] has already completed, for a caller that must
  /// decide within one frame and cannot wait on it.
  bool get isCacheReady => _cacheLoaded;

  BaseRepo({
    required this.cache,
    required this.responseFromJson,
    required this.cacheDuration,
    this.timeout = const Duration(seconds: 60),
    this.errorResponseParser,
  });

  /// Fetch [request], cached: a fresh cached value when present, else fetches
  /// (deduplicating concurrent calls for the same key) and caches the result.
  /// The fetch deadline is the repo-level [timeout], so concurrent callers
  /// share one well-defined timeout.
  /// [forceRefresh] skips the cache READ and fetches fresh, then overwrites the
  /// cache. The existing cached value is left in place until the fresh response
  /// lands (via [setCached]), so a concurrent [getCached] keeps returning the
  /// stale value rather than null — stale-while-revalidate, no loading flicker.
  Future<Result<TResponse>> get(
    TRequest request, {
    bool forceRefresh = false,
  }) async {
    await _cacheInit;
    if (!forceRefresh) {
      final cached = getCached(request);
      if (cached != null) {
        return Result.value(cached);
      }
    }

    final key = request.storageKey;
    final inflight = _inflightCache[key];
    if (inflight != null) {
      return inflight;
    }

    // The RETRYING operation is what goes in the inflight cache, not the first
    // attempt — a concurrent caller must join the retry and see its result,
    // not be handed the 429 the attempt it joined already returned.
    final future = _fetchThroughRateLimit(request);
    _inflightCache[key] = future;
    final result = await future;

    final response = result.result;
    if (response != null && shouldCache(response)) {
      await setCached(request, response);
    }

    _inflightCache.remove(key);
    return result;
  }

  Future<Response> fetch(Requests req, TRequest request);

  /// Whether [response] should be written to the cache. Defaults to caching
  /// every successful response; subclasses override to refuse memoizing a
  /// success that must not be pinned for the whole [cacheDuration] — e.g. an
  /// exhausted-fallback STT response with empty results, which pre-R0-2 threw
  /// (and so was never cached) but now parses gracefully and would otherwise
  /// starve retries. Annotated [visibleForTesting] so the concrete policy can
  /// be asserted directly.
  @protected
  @visibleForTesting
  bool shouldCache(TResponse response) => true;

  /// Builds the [Requests] carrier for a fetch. Isolated so the Matrix
  /// god-object token read stays out of the hot path's signature and tests can
  /// drive [get] without booting [MatrixState].
  @protected
  @visibleForTesting
  Requests createRequests() => Requests(
    accessToken: MatrixState.pangeaController.userController.accessToken,
  );

  /// Sentry level for a fetch failure — the shared severity table
  /// ([PangeaHttpException.severityOf]): timeouts and gone/routine statuses
  /// (401, 404, 410, 429) are warnings; everything else is an error.
  @visibleForTesting
  static SentryLevel errorLevel(Object e) => PangeaHttpException.severityOf(e);

  /// Key for reporting this failure once per app session
  /// ([ErrorHandler.logErrorOnce]), or null — the default — to report every
  /// occurrence. Subclasses override for failures that recur identically with
  /// no new signal, e.g. a 404 on an activity id that every surface
  /// referencing it re-reads (CLIENT-EB0, same rationale as #8083's
  /// once-per-course reporting).
  @protected
  @visibleForTesting
  String? reportOnceKey(TRequest request, Object error) => null;

  /// Whether a 429 on this repo's reads is worth waiting out and retrying once
  /// before it is surfaced.
  ///
  /// Opt-in, and false by default, because waiting is only free where the
  /// caller renders a loading state for the whole await and holds no shared
  /// resource meanwhile. `ActivityPlanRepo` is the counter-example on both
  /// counts: it dispatches behind a 6-slot in-flight bound, so a waiting read
  /// would hold a slot the rest of the view needs, and it deliberately PARKS a
  /// rate-limited key rather than re-attempting it (#8160). The word card's
  /// two reads are the opposite — one await each, straight into a shimmer
  /// (#8794).
  @protected
  @visibleForTesting
  bool get retryOnRateLimit => false;

  /// The longest a [retryOnRateLimit] repo will wait out a throttle before
  /// surfacing it instead.
  ///
  /// The wait itself is always the server's. Choreo's `Retry-After` gives the
  /// earliest moment a retry can succeed, and its rate-limiting design requires
  /// clients to honour it rather than guess (2-step-choreographer
  /// authentication.instructions.md § Rate limiting), so retrying any sooner is
  /// never on the table. This bounds only whether we are willing to wait that
  /// long at all: the surface shimmers for the whole wait, and past this a card
  /// reads as hung, so the learner is better served by the error — #8794's
  /// "still error out if fetch time exceeds a reasonable limit".
  static const Duration maxRateLimitWait = Duration(seconds: 5);

  /// Test seam for the wait, which is otherwise wall-clock.
  @visibleForTesting
  static Future<void> Function(Duration) delay = Future.delayed;

  /// [_fetch], plus the one retry [retryOnRateLimit] asks for — when, and only
  /// when, the server says one can succeed within [maxRateLimitWait].
  Future<Result<TResponse>> _fetchThroughRateLimit(TRequest request) async {
    final result = await _fetch(request);
    final error = result.asError?.error;
    if (!retryOnRateLimit || PangeaHttpException.statusCodeOf(error) != 429) {
      return result;
    }

    // No header is no advice, and no advice is no retry. That is a choreo
    // predating 2-step-choreographer#3193 — production, until its next release
    // — which then behaves exactly as it did before this retry existed.
    final wait = PangeaHttpException.retryAfterOf(error);
    if (wait == null || wait > maxRateLimitWait) return result;

    await delay(wait);
    // Reported like any other attempt. A 429 that arrives AFTER honouring
    // `Retry-After` is new signal, not a repeat — choreo keeps a window per
    // worker process, so the header speaks only for the worker that answered —
    // and a retry that fails some other way is a failure in its own right.
    return _fetch(request);
  }

  Future<Result<TResponse>> _fetch(TRequest request) async {
    try {
      final Requests req = createRequests();

      // No ≥400 check here: [fetch] goes through [Requests], which already
      // threw a typed error for any failing status.
      final Response res = await fetch(req, request).timeout(
        timeout,
        // Named after the call [req] made (`GET /choreo/v2/activity/{id}`) so
        // an expired fetch groups per endpoint, not in the one frameless web
        // bucket (CLIENT-AXX). Read at expiry, because [fetch] has made the
        // call by then — which is why this is not `timeoutNamed`.
        onTimeout: () =>
            throw TimeoutException(req.inFlight ?? 'BaseRepo.fetch', timeout),
      );

      final Map<String, dynamic> json = jsonDecode(
        utf8.decode(res.bodyBytes).toString(),
      );

      return Result.value(responseFromJson(json));
    } catch (e, s) {
      Logs().w("Error: $e\n$s");
      if (e is! UnsubscribedException) {
        final onceKey = reportOnceKey(request, e);
        if (onceKey != null) {
          ErrorHandler.logErrorOnce(
            key: onceKey,
            e: e,
            s: s,
            data: request.toReportData(),
            level: errorLevel(e),
          );
        } else {
          ErrorHandler.logError(
            e: e,
            s: s,
            data: request.toReportData(),
            level: errorLevel(e),
          );
        }
      }
      return Result.error(e);
    }
  }

  Future<void> setCached(TRequest request, TResponse response) async {
    await _cacheInit;
    return cache.set(
      request.storageKey,
      RepoCacheItem(timestamp: DateTime.now(), response: response),
    );
  }

  TResponse? getCached(TRequest request) {
    return cache.get(request.storageKey, cacheDuration, responseFromJson);
  }

  Future<void> invalidate(TRequest request) async {
    await _cacheInit;
    _inflightCache.remove(request.storageKey);
    await cache.remove(request.storageKey);
  }

  Future<void> clearCache() async {
    await _cacheInit;
    _inflightCache.clear();
    await cache.clear();
  }
}
