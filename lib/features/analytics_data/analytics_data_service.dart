import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';

import 'package:matrix/matrix.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

import 'package:fluffychat/features/analytics/analytics_history_page.dart';
import 'package:fluffychat/features/analytics/client_analytics_extension.dart';
import 'package:fluffychat/features/analytics/construct_identifier.dart';
import 'package:fluffychat/features/analytics/construct_type_enum.dart';
import 'package:fluffychat/features/analytics/construct_use_model.dart';
import 'package:fluffychat/features/analytics/construct_use_type_enum.dart';
import 'package:fluffychat/features/analytics/constructs_event.dart';
import 'package:fluffychat/features/analytics/constructs_model.dart';
import 'package:fluffychat/features/analytics/goal_record.dart';
import 'package:fluffychat/features/analytics/xp_values.dart';
import 'package:fluffychat/features/analytics_data/analytics_database.dart';
import 'package:fluffychat/features/analytics_data/analytics_database_builder.dart';
import 'package:fluffychat/features/analytics_data/analytics_history_load.dart';
import 'package:fluffychat/features/analytics_data/analytics_sync_controller.dart';
import 'package:fluffychat/features/analytics_data/analytics_update_dispatcher.dart';
import 'package:fluffychat/features/analytics_data/analytics_update_events.dart';
import 'package:fluffychat/features/analytics_data/analytics_update_service.dart';
import 'package:fluffychat/features/analytics_data/blocked_constructs_cache.dart';
import 'package:fluffychat/features/analytics_data/construct_merge_table.dart';
import 'package:fluffychat/features/analytics_data/derived_analytics_data_model.dart';
import 'package:fluffychat/features/analytics_data/unfinished_upload.dart';
import 'package:fluffychat/features/languages/language_model.dart';
import 'package:fluffychat/features/user/analytics_profile_model.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/widgets/matrix.dart';

class _AnalyticsClient {
  final Client client;
  final AnalyticsDatabase database;

  _AnalyticsClient({required this.client, required this.database});
}

class AnalyticsStreamUpdate {
  final int points;

  /// Uncapped point value of the update's added uses — see
  /// [XPGainedEvent.totalPoints]. Read only by the XP gain/loss animation.
  final int totalPoints;

  /// Constructs just blocked, and constructs just restored. Kept apart
  /// because listeners react differently: the vocab list drops what was
  /// blocked, the blocked-vocab page drops what was restored.
  final Set<ConstructIdentifier>? blockedConstructs;
  final Set<ConstructIdentifier>? restoredConstructs;

  final String? targetID;

  AnalyticsStreamUpdate({
    this.points = 0,
    this.totalPoints = 0,
    this.blockedConstructs,
    this.restoredConstructs,
    this.targetID,
  });
}

/// A local analytics update that got nowhere.
///
/// Thrown when the work BEFORE the local write fails, so nothing was stored.
/// The distinction matters to anything that credits once and only once -- a
/// call's speech, most of all: a failure that stored nothing can be tried
/// again, and one that stored something cannot, because trying again would
/// count the same words twice.
class AnalyticsNotStoredException implements Exception {
  final Object cause;

  const AnalyticsNotStoredException(this.cause);

  @override
  String toString() => 'AnalyticsNotStoredException: $cause';
}

class AnalyticsDataService {
  _AnalyticsClient? _analyticsClient;

  /// The account's client, kept so [accountUserId] can be read from it: this
  /// service may be constructed BEFORE login (userID null then), and the dosage
  /// tracker must key on the SAME mxid the send path uses once logged in.
  final Client _accountClient;

  /// The account (mxid) as the client currently reports it. Read live for
  /// PRE-logout callers (e.g. the pre-logout telemetry flush). It goes null once
  /// the SDK's `logout()` runs `clear()`, which nulls userID BEFORE it emits
  /// `loggedOut` (client.dart) — so the POST-logout teardown must NOT rely on
  /// this: [AnalyticsUpdateService] pins the id at start() and disposes by that
  /// pinned value instead (otherwise disposeAccount would be handed '' and leak
  /// the account's open span + tracker).
  String? get accountUserId => _accountClient.userID;

  /// Whether this is the account the app shows.
  bool get isActiveAccount =>
      MatrixState.isPangeaControllerInitialized &&
      MatrixState.pangeaController.userController.client.userID ==
          accountUserId;

  /// The account's current bearer, for the best-effort dosage lane. Read live
  /// for the same reason as [accountUserId]: tokens refresh mid-session, and a
  /// snapshot taken at construction would post a heartbeat flush under a stale
  /// one. Null after logout invalidates it, which the buffer treats as "hold,
  /// do not attempt".
  String? get accountAccessToken => _accountClient.accessToken;

  late final AnalyticsUpdateDispatcher updateDispatcher;
  late final AnalyticsUpdateService updateService;
  AnalyticsSyncController? _syncController;
  final ConstructMergeTable _mergeTable = ConstructMergeTable();

  Completer<void> initCompleter = Completer<void>();
  Object? initError;

  /// The target language the store last finished initialising for, or null
  /// before that, while it re-initialises, and after an init that failed. A
  /// language switch reaches readers before [reinitialize] starts, while
  /// [initCompleter] is still the old language's completed one: a reader that
  /// gets a different language here is looking at a store that has not
  /// loaded its language yet (#9678).
  String? get initializedLanguage => _initializedLanguage;
  String? _initializedLanguage;

  /// Opens the analytics store. Injectable so a test can drive the real init
  /// path against an in-memory database.
  ///
  /// Nothing could reach that path before (#8611): every existing test either
  /// fakes this whole service or drives [AnalyticsDatabase] directly. That gap
  /// is how #8592 shipped a read on the init path which waited for init to
  /// finish — a hang that a green suite could not see.
  final Future<AnalyticsDatabase> Function(String name) _databaseBuilder;

  /// Completes once the store is open and the service can serve reads that do
  /// not gate on init — strictly BEFORE [initCompleter], which waits for the
  /// whole of [_initAnalytics]. A test uses it to reach the state the init path
  /// actually runs in: store ready, init still in flight.
  @visibleForTesting
  final Completer<void> databaseReady = Completer<void>();

  /// Counts init runs: one when the service starts and one per
  /// [reinitialize]. Only the newest run ends init.
  int _initRuns = 0;

  /// Completes when the init run under way ends, however it ends.
  Completer<void> _initRunEnded = Completer<void>()..complete();

  /// Completes when [dispose] starts, on sign-out or when the app tears down.
  /// From then on an init run stops instead of opening the store or waiting
  /// for a login, because dispose deletes the store.
  final Completer<void> _disposing = Completer<void>();

  AnalyticsDataService(
    this._accountClient, {
    Future<AnalyticsDatabase> Function(String name)? databaseBuilder,
  }) : _databaseBuilder = databaseBuilder ?? analyticsDatabaseBuilder {
    updateDispatcher = AnalyticsUpdateDispatcher(this);
    updateService = AnalyticsUpdateService(this);
    // Sign-out can stop this run, which then ends init with the sign-out error
    // and throws it. Nothing awaits this run, so any other error it throws
    // reaches the uncaught-error handler and is reported.
    // silent-ok: the sign-out error is never reported, and init already has it.
    _runInit(_accountClient).onError<AnalyticsDatabaseClosedException>(
      (_, _) {},
      test: (e) => e.closedBySignOut,
    );
  }

  static const int _morphUnlockXP = kXpForGreens;

  int _cacheVersion = 0;
  int _derivedCacheVersion = -1;
  DerivedAnalyticsDataModel? _cachedDerivedStats;

  /// The language [_cachedDerivedStats] was read for. The cache is a single
  /// slot over a per-language store, so without this a read for one language
  /// is served another language's totals — and the level computed from it gets
  /// published as that language's (#8582).
  String? _cachedDerivedLanguage;

  /// Whether sign-out deleted the store, leaving [_analyticsClient] null for
  /// good.
  bool _storeDeleted = false;

  _AnalyticsClient get _analyticsClientGetter {
    if (_storeDeleted) throw _closedBySignOut;
    final analyticsClient = _analyticsClient;
    // Null until the store first opens, and still null if that open failed:
    // init then ends with the failure, which the builder reported, and a
    // reload opens the store again. A reload whose open fails leaves the
    // store before it in place.
    if (analyticsClient == null) {
      throw AnalyticsDatabaseClosedException(_storeName);
    }
    return analyticsClient;
  }

  String get _storeName => '${_accountClient.clientName}_analytics';

  /// What a read or a reload gets once sign-out has deleted the store.
  AnalyticsDatabaseClosedException get _closedBySignOut =>
      AnalyticsDatabaseClosedException(_storeName, closedBySignOut: true);

  bool get isInitializing => !initCompleter.isCompleted;
  bool get hasInitError => initError != null;

  /// Read from the account client rather than the analytics client: the
  /// latter is null before the store opens and again after [dispose], and a
  /// caller on either side of that window (a late init send, the update
  /// service's own teardown) needs an answer, not a null check.
  bool get isLogged => _accountClient.isLogged();

  /// Both read the ACCOUNT client, on the same terms as [isLogged]: the
  /// analytics client is null before the store opens and again after
  /// [dispose], and the room lookup never needed the store. The activity
  /// auto-save sweep keeps running on either side of that window (its own
  /// client is alive, with rooms), so reading through the analytics client
  /// threw on every plan hydration and blocked the archive (#9017).
  ///
  /// [getAnalyticsRoomLocal] never creates a room; [getAnalyticsRoom] creates
  /// one when the language has none.
  Room? getAnalyticsRoomLocal(LanguageModel lang) =>
      _accountClient.ownAnalyticsRoomLocal(lang: lang);

  Future<Room?> getAnalyticsRoom(LanguageModel lang) {
    final language = lang.langCodeShort;
    return _analyticsRoomLookups[language] ??= _accountClient
        .getMyAnalyticsRoom(lang)
        .whenComplete(() {
          _analyticsRoomLookups.remove(language);
        });
  }

  /// The [getAnalyticsRoom] lookups under way. Callers that ask for a language
  /// at once share one, or each would make the room it lacks.
  final Map<String, Future<Room?>> _analyticsRoomLookups = {};

  Future<void> dispose() async {
    if (!_disposing.isCompleted) _disposing.complete();
    _syncController?.dispose();
    updateDispatcher.dispose();
    // Await the final dosage engagement-span flush BEFORE releasing this
    // account's resources, so its last span actually POSTs (isolated to this
    // account) rather than being dropped on teardown.
    await updateService.dispose();
    // AWAIT the database close/delete so dispose() doesn't resolve — and the
    // matrix teardown doesn't drop the service from its map — until the DB is
    // actually closed. Otherwise a rebuild could recreate the service and reopen
    // the SAME database while deletion is still running. A close/delete FAILURE
    // must not abort the account teardown (the loggedOut listener awaits this
    // before removing the client/store), so it is swallowed here.
    try {
      await _closeDatabase();
    } catch (e, s) {
      ErrorHandler.logError(e: e, s: s, data: {});
    }
  }

  void _invalidateCaches() {
    _cacheVersion++;
    _cachedDerivedStats = null;
    _cachedDerivedLanguage = null;
  }

  /// Starts an init run once the run before it has ended. Two runs at once
  /// each reopened the store and rebuilt the same caches, and the first to
  /// end completed the second's [initCompleter]: readers were released onto a
  /// store still being rebuilt, the second run then threw "Future already
  /// completed", and a reader still waiting on the first completer was never
  /// released (#10008).
  Future<void> _runInit(Client client) async {
    final run = ++_initRuns;
    final previousRun = _initRunEnded;
    final thisRun = _initRunEnded = Completer<void>();
    try {
      if (!previousRun.isCompleted) await previousRun.future;
      // A reload asked for while this run waited replaces it, and loads what
      // this run would have. So a burst of reloads costs two runs at most: the
      // one under way and the newest.
      if (run != _initRuns) return;
      // Sign-out can start while this run waits. Opening the store then would
      // make it again, empty, for an account that has gone.
      if (_disposing.isCompleted) throw _closedBySignOut;
      await _initDatabase(client, run);
    } catch (e) {
      // This run failed before _initAnalytics, which ends init itself: the
      // store did not open, or sign-out started. Ending init with the error
      // releases the readers waiting on this run, and lets a screen that
      // reloads on an init error try again. If init has already ended, it was
      // this run that ended it, and only sending the updates after that threw.
      if (!initCompleter.isCompleted) _endInit(run, error: e);
      rethrow;
    } finally {
      thisRun.complete();
    }
  }

  Future<void> _initDatabase(Client client, int run) async {
    _invalidateCaches();

    // #8525: pairs with the _closeDatabase crumb.
    Sentry.addBreadcrumb(
      Breadcrumb(
        message: 'AnalyticsDataService._initDatabase',
        data: {'replacedExisting': _analyticsClient != null},
      ),
    );

    final database = await _databaseBuilder("${client.clientName}_analytics");
    // Sign-out can start while this run opens the store, and an open that ends
    // after sign-out deleted the store makes it again: delete what was opened,
    // and stop.
    if (_disposing.isCompleted) {
      await database.delete();
      throw _closedBySignOut;
    }
    final replaced = _analyticsClient?.database;
    _analyticsClient = _AnalyticsClient(client: client, database: database);
    if (!databaseReady.isCompleted) databaseReady.complete();
    // The store this run replaces is closed: its connection, left open, would
    // block the store's deletion at sign-out on web forever (#10085).
    if (replaced != null && !identical(replaced, database)) {
      try {
        await replaced.close();
      } catch (e, s) {
        ErrorHandler.logError(e: e, s: s, data: {'database': replaced.name});
      }
    }

    if (client.isLogged()) {
      // Pin the dosage account mxid the moment we know we are logged in, BEFORE
      // the fallible analytics init below — otherwise an init failure would
      // leave the id unpinned and teardown would resolve '' and leak the tracker.
      updateService.pinAccountId();
      await _initAnalytics(run);
    } else {
      // Sign-out ends the wait. Sign-out logs the client out before it starts
      // to delete the store, so without this, this run, every run queued
      // behind it and their readers would wait for good.
      await Future.any<void>([
        client.onLoginStateChanged.stream.firstWhere(
          (state) => state == LoginState.loggedIn,
        ),
        _disposing.future,
      ]);
      if (_disposing.isCompleted) throw _closedBySignOut;
      updateService.pinAccountId();
      await _initAnalytics(run);
    }
  }

  Future<void> _initAnalytics(int run) async {
    String? loadedLanguage;
    Object? error;
    try {
      Logs().i("Initializing analytics database.");
      final client = _analyticsClientGetter.client;
      if (client.prevBatch == null) {
        await client.onSync.stream.first;
      }

      _invalidateCaches();
      final l2 = MatrixState.pangeaController.userController.userL2;
      final database = _analyticsClientGetter.database;
      final (analyticsUserId, storedLanguage, storedAnalyticsRoomId) = await (
        database.getUserID(),
        database.getCurrentLanguage(),
        l2 != null ? database.getAnalyticsRoomId() : Future<String?>.value(),
      ).wait;

      final analyticsRoomId = l2 != null ? getAnalyticsRoomLocal(l2)?.id : null;

      if (analyticsUserId != client.userID ||
          storedLanguage == null ||
          (storedAnalyticsRoomId == null && analyticsRoomId != null)) {
        // If current language not set, analytics database needs be updated to include language flag, so clear it.
        // If stored analytics roomID not set, analytics database needs to be updated to include analytics roomID flag, so clear it.
        // If user ID doesn't match, this means that a different user has logged in since the last time the database was initialized,
        // so clear it to avoid showing another user's analytics.
        _clearLocalCaches();
        await _hardRefreshDatabase(
          lang: l2,
          analyticsRoomId: analyticsRoomId,
          keepPendingUses:
              analyticsUserId == client.userID && storedLanguage != null,
        );
      } else if (l2 != null && storedLanguage != l2.langCodeShort) {
        // If the current language doesn't match the language in the database, this means that
        // the user has switched their L2 since the last time the database was initialized.
        // Clear local cache / merge table data.
        _clearLocalCaches();
        await _analyticsClientGetter.database.updateCurrentLanguage(
          l2.langCodeShort,
        );
        if (analyticsRoomId != null) {
          await _analyticsClientGetter.database.updateAnalyticsRoomId(
            analyticsRoomId,
          );
        }
      } else if (analyticsRoomId != null &&
          analyticsRoomId != storedAnalyticsRoomId) {
        // Stored language matches L2, but analytics roomIDs do not match.
        // The data in the database has diverged from the canonical analytics room, and must be fully refreshed.
        _clearLocalCaches();
        await _hardRefreshDatabase(
          lang: l2,
          analyticsRoomId: analyticsRoomId,
          keepPendingUses: true,
        );
      }

      _syncController?.dispose();
      _syncController = AnalyticsSyncController(
        client: client,
        dataService: this,
      );

      if (l2 != null) {
        // Held and seeded before the bulk sync: its updateServerAnalytics
        // recomputes the XP total through the table, which must already group
        // the stored spellings with the synced ones, or case variants would
        // each get their own cap.
        await _initMergeTable(l2.langCodeShort);
        await _syncController!.bulkUpdate(l2.langCodeShort);
      }

      final resp = await client.getUserProfile(client.userID!);
      final analyticsProfile = AnalyticsProfileModel.fromJson(
        resp.additionalProperties,
      );

      if (l2 != null) {
        int xpOffset =
            analyticsProfile.xpOffsetByLanguage(l2.langCodeShort) ?? 0;
        if (xpOffset < 0) {
          ErrorHandler.logError(
            e: "Negative XP offset calculated during analytics update",
            s: StackTrace.current,
            data: {"offset": xpOffset, "language": l2.langCodeShort},
          );
          await MatrixState.pangeaController.userController.addXPOffset(
            -xpOffset,
            l2.langCodeShort,
          );
          xpOffset = 0;
        }
        await updateXPOffset(xpOffset, l2.langCodeShort);
      }

      _syncController!.start();
      updateService.start();

      if (l2 != null) {
        await client.combineAnalyticsRooms(l2);
      }
      loadedLanguage = l2?.langCodeShort;
    } catch (e, s) {
      Logs().e("Error initializing analytics: $e, $s");
      error = e;
    } finally {
      _endInit(run, language: loadedLanguage, error: error);
    }
  }

  /// Ends init, unless [run] is no longer the newest. A reinitialize asked
  /// for during a run queues a run of its own, which ends init instead:
  /// readers are released once, by the last run, onto what it loaded.
  void _endInit(int run, {String? language, Object? error}) {
    if (run != _initRuns) return;
    _initializedLanguage = language;
    initError = error;
    Logs().i("Analytics database initialized.");
    initCompleter.complete();
    updateDispatcher.sendEmptyAnalyticsUpdate();
    updateDispatcher.sendActivityAnalyticsUpdate(null);
  }

  /// Seed the merge table from the stored aggregates. Reads identifiers only
  /// ([AnalyticsDatabase.getAggregateIds]) — the table never needed the uses,
  /// and deserializing them was the last full-corpus parse on the init path.
  Future<void> _initMergeTable(String language) async {
    // Held before the reads, so a use of this language stored while they run
    // still reaches the table rather than being skipped as another language's.
    _mergeTable.holdLanguage(language);
    await _seedMergeTable(_mergeTable, language);
  }

  Future<void> _seedMergeTable(
    ConstructMergeTable table,
    String language,
  ) async {
    final database = _analyticsClientGetter.database;
    final (vocab, morph) = await (
      database.getAggregateIds(ConstructTypeEnum.vocab, language),
      database.getAggregateIds(ConstructTypeEnum.morph, language),
    ).wait;

    final blocked = blockedConstructs;
    table.addIdentifiers(vocab, blocked);
    table.addIdentifiers(morph, blocked);
  }

  /// The merge table that groups [language]'s case variants: the held table,
  /// or for any other language one built from that language's stored
  /// identifiers, so its words still share one XP cap per word (#10173).
  Future<ConstructMergeTable> _mergeTableFor(String language) async {
    if (_mergeTable.language == language) return _mergeTable;
    final table = ConstructMergeTable()..holdLanguage(language);
    await _seedMergeTable(table, language);
    return table;
  }

  Future<void> reinitialize() async {
    Logs().i("Reinitializing analytics database.");
    Sentry.addBreadcrumb(
      Breadcrumb(message: 'AnalyticsDataService.reinitialize'),
    );
    initError = null;
    _initializedLanguage = null;
    // A run still under way keeps its completer, so a reader already waiting
    // on it is released when the run this call queues ends.
    if (initCompleter.isCompleted) initCompleter = Completer<void>();
    _clearLocalCaches();
    // Notify listeners immediately so the UI transitions from error to loading.
    updateDispatcher.sendEmptyAnalyticsUpdate();
    updateDispatcher.sendActivityAnalyticsUpdate(null);
    // The account's own client, which every run opens the store with. Not the
    // open store's: there is none during the first open, or after a failed
    // one, and a reload is how init tries that open again.
    await _runInit(_accountClient);
  }

  void _clearLocalCaches() {
    _invalidateCaches();
    _blockedCache.clear();
    _mergeTable.clear();
  }

  /// Empties the store so that it fills again from the analytics room.
  /// [keepPendingUses] keeps the uses the server doesn't have yet. It must be
  /// false for a store that may hold another account's, or that dates from
  /// before uses were filed by language.
  Future<void> _hardRefreshDatabase({
    required LanguageModel? lang,
    required String? analyticsRoomId,
    required bool keepPendingUses,
  }) async {
    final database = _analyticsClientGetter.database;
    await (keepPendingUses ? database.clearServerData() : database.clear());

    await database.updateUserID(_analyticsClientGetter.client.userID!);

    if (lang == null) return;
    await database.updateCurrentLanguage(lang.langCodeShort);

    if (analyticsRoomId != null) {
      await database.updateAnalyticsRoomId(analyticsRoomId);
    }

    // The catch-up after this settles the total only if the room has new uses.
    if (keepPendingUses) await _storeTotalXP(lang.langCodeShort);
  }

  Future<void> _closeDatabase() async {
    // Breadcrumb the close itself. #8525: a closed store poisons every later
    // analytics write, and the only way to tell an orderly teardown from a
    // close we did not initiate is whether this crumb precedes the failure.
    Sentry.addBreadcrumb(
      Breadcrumb(
        message: 'AnalyticsDataService._closeDatabase',
        data: {'hadDatabase': _analyticsClient != null},
      ),
    );
    await _analyticsClient?.database.delete();
    _analyticsClient = null;
    _storeDeleted = true;
    _clearLocalCaches();
  }

  Future<void> _ensureInitialized() =>
      initCompleter.isCompleted ? Future.value() : initCompleter.future;

  int numConstructs(ConstructTypeEnum type) =>
      _mergeTable.uniqueConstructsByType(type);

  bool hasUsedConstruct(ConstructIdentifier id) =>
      _mergeTable.constructUsed(id);

  bool isConstructBlocked(ConstructIdentifier id) =>
      blockedConstructs.contains(id);

  int uniqueConstructsByType(ConstructTypeEnum type) =>
      _mergeTable.uniqueConstructsByType(type);

  /// See [BlockedConstructsCache] for what is memoized and why (#8433).
  final BlockedConstructsCache _blockedCache = BlockedConstructsCache();

  /// The user's blocked constructs for the current L2. Read-only: callers
  /// must not mutate the returned set (it is shared between reads).
  Set<ConstructIdentifier> get blockedConstructs {
    final client = _analyticsClientGetter.client;
    return _blockedCache.read(
      l2: MatrixState.pangeaController.userController.userL2?.langCodeShort,
      roomCount: client.rooms.length,
      roomById: client.getRoomById,
      resolveAnalyticsRoom: () => client.ownAnalyticsRoomLocalByL2,
    );
  }

  /// The cached stats, but only when they are [language]'s. This is the
  /// synchronous placeholder a UI surface paints before [derivedData] resolves,
  /// so handing back another language's totals shows the learner a level that
  /// is not theirs for this language. The cache is one slot over a per-language
  /// store and [_recomputeTotalXP] can populate it for a language that is not
  /// the current target, so the language has to be checked, not assumed.
  DerivedAnalyticsDataModel? cachedDerivedDataFor(String language) =>
      _cachedDerivedLanguage == language ? _cachedDerivedStats : null;

  Future<DerivedAnalyticsDataModel> derivedData(String language) async {
    await _ensureInitialized();

    if (_cachedDerivedStats == null ||
        _derivedCacheVersion != _cacheVersion ||
        _cachedDerivedLanguage != language) {
      _cachedDerivedStats = await _analyticsClientGetter.database
          .getDerivedStats(language);
      _derivedCacheVersion = _cacheVersion;
      _cachedDerivedLanguage = language;
    }

    return _cachedDerivedStats!;
  }

  Future<DateTime?> getLastUpdatedAnalytics(String language) async {
    return _analyticsClientGetter.database.getLastEventTimestamp(language);
  }

  Future<List<OneConstructUse>> getUses(
    String language, {
    int? count,
    String? roomId,
    DateTime? since,
    List<ConstructUseTypeEnum>? types,
    bool filterCapped = true,
  }) async {
    await _ensureInitialized();
    final uses = await _analyticsClientGetter.database.getUses(
      language,
      count: count,
      roomId: roomId,
      since: since,
      types: types,
    );

    final blocked = blockedConstructs;

    // Every distinct, visible identifier in one batched aggregate read, so the
    // per-use loop below never awaits (#8420).
    final visibleIds = <ConstructIdentifier>{
      for (final use in uses)
        if (!blocked.contains(use.identifier) && !use.identifier.isInvalid)
          use.identifier,
    };
    final Map<ConstructIdentifier, DateTime?> cappedLastUseById = {};
    if (filterCapped && visibleIds.isNotEmpty) {
      final constructs = await getConstructUses(visibleIds.toList(), language);
      for (final entry in constructs.entries) {
        cappedLastUseById[entry.key] = entry.value.cappedLastUse;
      }
    }

    final List<OneConstructUse> filtered = [];
    for (final use in uses) {
      if (!visibleIds.contains(use.identifier)) continue;
      final cappedLastUse = cappedLastUseById[use.identifier];
      if (filterCapped &&
          (cappedLastUse != null && use.timeStamp.isAfter(cappedLastUse))) {
        continue;
      }
      filtered.add(use);
    }

    return filtered;
  }

  /// See [AnalyticsDatabase.getGoalRecords].
  Future<List<GoalRecord>> getGoalRecords(String language) async {
    await _ensureInitialized();
    return _analyticsClientGetter.database.getGoalRecords(language);
  }

  Future<List<OneConstructUse>> getLocalUses(String language) async {
    await _ensureInitialized();
    return _analyticsClientGetter.database.getLocalUses(language);
  }

  /// See [AnalyticsDatabase.getLocalUseBatches].
  Future<Map<String, List<OneConstructUse>>> getLocalUseBatches(
    String language,
  ) async {
    await _ensureInitialized();
    return _analyticsClientGetter.database.getLocalUseBatches(language);
  }

  /// See [AnalyticsDatabase.getLocalUseLanguages].
  Future<Set<String>> getLocalUseLanguages() async {
    await _ensureInitialized();
    return _analyticsClientGetter.database.getLocalUseLanguages();
  }

  Future<UnfinishedUpload?> getUnfinishedUpload(String language) =>
      _analyticsClientGetter.database.getUnfinishedUpload(language);

  /// Whether any language has one. Does not wait for init: the update service
  /// asks while init is still running.
  Future<bool> hasUnfinishedUpload() =>
      _analyticsClientGetter.database.hasUnfinishedUpload();

  Future<void> saveUnfinishedUpload(String language, UnfinishedUpload upload) =>
      _analyticsClientGetter.database.saveUnfinishedUpload(language, upload);

  Future<int> getLocalConstructCount(String language) async {
    await _ensureInitialized();
    return _analyticsClientGetter.database.getLocalConstructCount(language);
  }

  Future<ConstructUses> getConstructUse(
    ConstructIdentifier id,
    String language,
  ) async {
    await _ensureInitialized();
    final table = await _mergeTableFor(language);
    final blocked = blockedConstructs;
    final ids = table.groupedIds(table.resolve(id), blocked);
    if (ids.isEmpty) {
      return ConstructUses(
        uses: [],
        constructType: id.type,
        lemma: id.lemma,
        category: id.category,
      );
    }

    return _analyticsClientGetter.database.getConstructUse(ids, language);
  }

  Future<Map<ConstructIdentifier, ConstructUses>> getConstructUses(
    List<ConstructIdentifier> ids,
    String language,
  ) async {
    await _ensureInitialized();
    return _constructUsesThrough(await _mergeTableFor(language), ids, language);
  }

  /// [getConstructUses], grouping case variants through [table].
  Future<Map<ConstructIdentifier, ConstructUses>> _constructUsesThrough(
    ConstructMergeTable table,
    List<ConstructIdentifier> ids,
    String language,
  ) {
    final Map<ConstructIdentifier, List<ConstructIdentifier>> request = {};
    final blocked = blockedConstructs;
    for (final id in ids) {
      if (blocked.contains(id)) continue;
      request[id] = table.groupedIds(table.resolve(id), blocked);
    }

    return _analyticsClientGetter.database.getConstructUses(request, language);
  }

  Future<Map<ConstructIdentifier, ConstructUses>> getAggregatedConstructs(
    ConstructTypeEnum type,
    String language,
  ) async {
    await _ensureInitialized();
    final table = await _mergeTableFor(language);
    final combined = await _analyticsClientGetter.database
        .getAggregatedConstructs(type, language);

    final stopwatch = Stopwatch()..start();

    final cleaned = <ConstructIdentifier, ConstructUses>{};
    final blocked = blockedConstructs;
    for (final entry in combined) {
      final canonical = table.resolve(entry.id);

      // Insert or merge
      final existing = cleaned[canonical];
      if (existing != null) {
        existing.merge(entry);
      } else if (!blocked.contains(canonical) && !canonical.isInvalid) {
        cleaned[canonical] = entry;
      }
    }

    stopwatch.stop();
    return cleaned;
  }

  /// The keys [getAggregatedConstructs] would return — every visible canonical
  /// construct of [type] — read from row identifiers alone
  /// ([AnalyticsDatabase.getAggregateIds]), so callers that only need the ids
  /// (practice distractors) skip deserializing every use.
  Future<Set<ConstructIdentifier>> getAggregatedConstructIds(
    ConstructTypeEnum type,
    String language,
  ) async {
    await _ensureInitialized();
    final table = await _mergeTableFor(language);
    final ids = await _analyticsClientGetter.database.getAggregateIds(
      type,
      language,
    );
    final blocked = blockedConstructs;
    final result = <ConstructIdentifier>{};
    for (final id in ids) {
      final canonical = table.resolve(id);
      if (blocked.contains(canonical) || canonical.isInvalid) continue;
      result.add(canonical);
    }
    return result;
  }

  /// The inverse of [getAggregatedConstructs]: only the constructs the user has
  /// blocked, for the deleted-vocab list. Every other fetcher on this service
  /// filters blocked ids OUT, so the undo surface needs its own read.
  ///
  /// Merge-table resolution is skipped on purpose — blocking removes an id from
  /// the table, so `resolve` would hand it straight back, and case-variants of a
  /// blocked lemma are separate entries in the blocked set too.
  ///
  /// Every blocked id of [type] gets a row even when the database has no uses
  /// for it (blocked on another device before this one ever saw the word), so a
  /// blocked construct can never become unrestorable.
  Future<Map<ConstructIdentifier, ConstructUses>> getBlockedConstructs(
    ConstructTypeEnum type,
    String language,
  ) async {
    await _ensureInitialized();
    final blocked = blockedConstructs;
    if (blocked.isEmpty) return {};

    final combined = await _analyticsClientGetter.database
        .getAggregatedConstructs(type, language);

    final result = <ConstructIdentifier, ConstructUses>{};
    for (final entry in combined) {
      if (!blocked.contains(entry.id) || entry.id.isInvalid) continue;
      final existing = result[entry.id];
      if (existing != null) {
        existing.merge(entry);
      } else {
        result[entry.id] = entry;
      }
    }

    for (final id in blocked) {
      if (id.type != type || id.isInvalid) continue;
      result.putIfAbsent(
        id,
        () => ConstructUses(
          uses: [],
          constructType: id.type,
          lemma: id.lemma,
          category: id.category,
        ),
      );
    }

    return result;
  }

  Future<int> getNewConstructCount(
    List<OneConstructUse> newConstructs,
    ConstructTypeEnum type,
    String language,
  ) async {
    await _ensureInitialized();
    final blocked = blockedConstructs;
    final uses = newConstructs
        .where(
          (c) =>
              c.constructType == type &&
              !blocked.contains(c.identifier) &&
              c.identifier.category != 'other',
        )
        .toList();

    // Per word, not per spelling: the stored XP read below covers every
    // spelling of the word, so the message's XP is totalled the same way.
    final Map<String, ConstructIdentifier> wordIds = {};
    final Map<String, int> wordPoints = {};
    for (final use in uses) {
      final word = use.identifier.string;
      wordIds[word] ??= use.identifier;
      wordPoints[word] = (wordPoints[word] ?? 0) + use.xp;
    }

    final constructs = await getConstructUses(
      wordIds.values.toList(),
      language,
    );

    int newConstructCount = 0;
    for (final entry in wordPoints.entries) {
      // A word that gained nothing, such as a flagged one left as written, is
      // not a word the learner just collected.
      if (entry.value == 0) continue;
      final construct = constructs[wordIds[entry.key]!]!;
      if (construct.points == entry.value) {
        newConstructCount++;
      }
    }

    return newConstructCount;
  }

  Future<void> updateXPOffset(int offset, String language) async {
    _invalidateCaches();
    await _analyticsClientGetter.database.updateXPOffset(offset, language);
  }

  Future<List<AnalyticsUpdateEvent>> updateLocalAnalytics(
    AnalyticsUpdate update,
    String language,
  ) async {
    final events = <AnalyticsUpdateEvent>[];
    // Of no word, so they skip every step below that is about words.
    final goalRecords = update.addedConstructs.whereType<GoalRecord>().toList();
    final addedConstructs = update.addedConstructs
        .where((c) => c is! GoalRecord && c.category != 'other')
        .toList();
    final updateIds = addedConstructs.map((c) => c.identifier).toSet();
    // Everything up to the local write can fail, and a caller that has
    // already marked the work done -- a call crediting a learner's speech
    // once and only once -- needs to tell "nothing landed" from "it landed
    // and something after it failed". Only the first is safe to try again.
    final DerivedAnalyticsDataModel prevData;
    final Map<ConstructIdentifier, ConstructUses> prevConstructs;
    // One table for the reads before and after the write, so both read the
    // same spellings of each word, and for the new-word check, which must
    // run before the new uses are added to it.
    final ConstructMergeTable table;
    // One unblocked identifier per word: spellings that differ only in
    // capitals are one word, read as a group, so its XP change is counted once
    // per update. A blocked spelling is never the one read, or the word's
    // other spellings would earn nothing.
    final List<ConstructIdentifier> wordIds;
    try {
      prevData = await derivedData(language);
      await _ensureInitialized();
      table = await _mergeTableFor(language);
      final blockedIds = blockedConstructs;
      wordIds = {
        for (final id in updateIds)
          if (!blockedIds.contains(id)) id.string: id,
      }.values.toList();
      prevConstructs = await _constructUsesThrough(table, wordIds, language);

      _invalidateCaches();
      await _ensureInitialized();
    } catch (e, s) {
      Error.throwWithStackTrace(AnalyticsNotStoredException(e), s);
    }

    final blocked = blockedConstructs;
    final newUnusedConstructs = updateIds
        .where((id) => !table.constructUsed(id))
        .toSet();

    table.addLanguageUses(addedConstructs, blocked, language: language);
    if (!identical(table, _mergeTable)) {
      // The held table may have become this language's during the awaits
      // above (a language switch), seeded before this write.
      _mergeTable.addLanguageUses(addedConstructs, blocked, language: language);
    }
    await _analyticsClientGetter.database.updateLocalAnalytics([
      ...addedConstructs,
      ...goalRecords,
    ], language);

    final newConstructs = await _constructUsesThrough(table, wordIds, language);

    int points = GoalRecord.xpOf(goalRecords);
    if (wordIds.isNotEmpty || goalRecords.isNotEmpty) {
      for (final id in wordIds) {
        final prevPoints = prevConstructs[id]?.points ?? 0;
        final newPoints = newConstructs[id]?.points ?? 0;
        points += (newPoints - prevPoints);
      }
      events.add(
        XPGainedEvent.fromUses(
          [...addedConstructs, ...goalRecords],
          points,
          update.targetID,
        ),
      );
    }

    final newData = prevData.addXP(points);
    await _analyticsClientGetter.database.updateDerivedStats(newData, language);

    // Update public profile each time that new analytics are added.
    // If the level hasn't changed, this will not send an update to the server.
    // Do this on all updates (not just on level updates) to account for cases
    // of target language updates being missed (https://github.com/pangeachat/client/issues/2006)
    MatrixState.pangeaController.userController.updateAnalyticsProfile(
      languageCode: language,
      level: newData.level,
    );

    if (newData.level > prevData.level) {
      events.add(LevelUpEvent(prevData.level, newData.level, language));
    } else if (newData.level < prevData.level || newData.totalXP < 0) {
      // Level protection (analytics-system.instructions.md, "Growth and
      // levels"): negative-XP uses are not meant to lower the level a learner
      // sees, so the shortfall to the previous level's floor is stored as an
      // XP offset and added to the total from here on. A total that has gone
      // below zero is only brought back to zero, which is level 1 whatever
      // the previous level was. Blocking constructs may lower a level, and it
      // does not come through here.
      final lowerLevelXP = newData.totalXP < 0
          ? 0
          : DerivedAnalyticsDataModel.calculateXpWithLevel(prevData.level);

      final offset = lowerLevelXP - newData.totalXP;
      if (offset < 0) {
        ErrorHandler.logError(
          e: "Negative XP offset calculated during analytics update",
          s: StackTrace.current,
          data: {
            "offset": offset,
            "prevLevel": prevData.level,
            "newLevel": newData.level,
            "prevXP": prevData.totalXP,
            "newXP": newData.totalXP,
          },
        );
      } else {
        await MatrixState.pangeaController.userController.addXPOffset(
          offset,
          language,
        );
        // Mirrors whatever the public profile ended up holding. Null when the
        // offset was not applied there — nothing loaded yet, or a profile
        // belonging to another account (#8531) — and the local copy must then
        // stay put too, rather than drifting away from the published one.
        final xpOffset = MatrixState
            .pangeaController
            .userController
            .publicProfile
            ?.analytics
            .xpOffsetByLanguage(language);
        if (xpOffset != null) {
          await updateXPOffset(xpOffset, language);
        }
      }
    }

    final newUnlockedMorphs = wordIds.where((id) {
      if (id.type != ConstructTypeEnum.morph) return false;
      final prevPoints = prevConstructs[id]?.points ?? 0;
      final newPoints = newConstructs[id]?.points ?? 0;
      return prevPoints < _morphUnlockXP && newPoints >= _morphUnlockXP;
    }).toSet();

    if (newUnlockedMorphs.isNotEmpty) {
      events.add(MorphUnlockedEvent(newUnlockedMorphs, update.targetID));
    }

    for (final entry in newConstructs.entries) {
      final prevConstruct = prevConstructs[entry.key];
      if (prevConstruct == null) continue;

      final prevLevel = prevConstruct.lemmaCategory;
      final newLevel = entry.value.lemmaCategory;
      if (newLevel.xpNeeded > prevLevel.xpNeeded) {
        events.add(ConstructLevelUpEvent(entry.key, newLevel, update.targetID));
      }
    }

    if (newUnusedConstructs.isNotEmpty) {
      events.add(NewConstructsEvent(newUnusedConstructs));
    }

    return events;
  }

  /// Saves audio entries ([DosageAudioEntry]) with the pending batches, for the
  /// next upload. Past [updateLocalAnalytics] on purpose: an entry is no use of
  /// a word, so it has no XP, level or new-word step to run.
  Future<void> storeAudioEntries(
    List<OneConstructUse> entries,
    String language,
  ) async {
    await _ensureInitialized();
    await _analyticsClientGetter.database.updateLocalAnalytics(
      entries,
      language,
    );
  }

  Future<void> updateServerAnalytics(
    List<ConstructAnalyticsEvent> events,
    String language,
  ) async {
    await _storeServerAnalytics(events, language);
    await _recomputeTotalXP(language);
  }

  Future<void> _storeServerAnalytics(
    List<ConstructAnalyticsEvent> events,
    String language, {
    AnalyticsHistoryLoad? historyLoad,
    bool buildTotals = true,
  }) async {
    _invalidateCaches();
    final blocked = blockedConstructs;
    for (final event in events) {
      _mergeTable.addLanguageUses(
        event.content.uses,
        blocked,
        language: language,
      );
    }
    await _analyticsClientGetter.database.updateServerAnalytics(
      events,
      language,
      historyLoad: historyLoad,
      buildTotals: buildTotals,
    );
  }

  /// The language's record of how far its history is read, made on first ask
  /// for a store that keeps none yet.
  Future<AnalyticsHistoryLoad> getHistoryLoad(String language) async {
    final database = _analyticsClientGetter.database;
    return await database.getHistoryLoad(language) ??
        AnalyticsHistoryLoad(
          complete: false,
          predatesRecord: await database.hasServerEvents(language),
        );
  }

  /// Records the time a failed read of newer events asked from
  /// ([AnalyticsHistoryLoad.newerOwedSince]). An earlier time already
  /// recorded stays: the read it stands for has not been made good either.
  Future<void> oweNewerEvents(String language, DateTime since) async {
    final database = _analyticsClientGetter.database;
    final stored = await database.getHistoryLoad(language);
    if (stored == null || stored.newerOwedSince != null) return;
    await database.saveHistoryLoad(language, stored.owingNewerSince(since));
  }

  /// Clears that time, after a read from it has been stored.
  Future<void> settleNewerEvents(String language) async {
    final database = _analyticsClientGetter.database;
    final stored = await database.getHistoryLoad(language);
    if (stored?.newerOwedSince == null) return;
    await database.saveHistoryLoad(language, stored!.owingNewerSince(null));
  }

  /// Whether the store holds the language's whole history. Until it does, a
  /// word's early uses may be missing and its XP limit counts from too late,
  /// so a figure that is kept for good must not be taken from it (#10367).
  Future<bool> isHistoryComplete(String language) async =>
      (await _analyticsClientGetter.database.getHistoryLoad(
        language,
      ))?.complete ??
      false;

  /// Stores one page of history with where the read goes on from. The XP
  /// total waits for [finishHistoryLoad]: the level a page gives is not the
  /// learner's, and is not published.
  Future<void> storeHistoryPage(
    AnalyticsHistoryPage page,
    String language,
    AnalyticsHistoryLoad load,
  ) => _storeServerAnalytics(
    page.events,
    language,
    historyLoad: load.continuingFrom(page.olderFrom),
    buildTotals: false,
  );

  /// For a language with no analytics room: there is no history to read.
  /// Pages a load stored before the room went away get their totals here.
  Future<void> markHistoryComplete(String language) async {
    final database = _analyticsClientGetter.database;
    final stored = await database.getHistoryLoad(language);
    if (stored == null) {
      await database.saveHistoryLoad(
        language,
        const AnalyticsHistoryLoad.finished(),
      );
    } else if (!stored.complete) {
      await finishHistoryLoad(language);
    }
  }

  /// Builds the per-word totals from the pages stored, marks the language's
  /// history complete and settles its XP total.
  Future<void> finishHistoryLoad(String language) =>
      _rebuildTotals(language, markComplete: true);

  /// For a store already in use whose load stopped partway: the pages stored
  /// so far have no per-word totals, and a word without them has no XP limit
  /// (#10364). Builds them, and leaves the history incomplete.
  Future<void> settlePartialHistory(String language) async {
    final stored = await _analyticsClientGetter.database.getHistoryLoad(
      language,
    );
    // No page was ever stored without its totals.
    if (stored == null) return;
    await _rebuildTotals(language, markComplete: false);
  }

  Future<void> _rebuildTotals(
    String language, {
    required bool markComplete,
  }) async {
    await _analyticsClientGetter.database.rebuildServerAggregates(
      language,
      markComplete: markComplete,
    );
    // The table was seeded from the totals as they were before the rebuild,
    // which lacked the words of any page stored without them.
    await _initMergeTable(language);
    _invalidateCaches();
    await _recomputeTotalXP(language);
  }

  /// Recomputes the language's XP total from the current aggregate, and
  /// publishes the level it gives.
  Future<void> _recomputeTotalXP(String language) async {
    // Store first, then publish the level the STORE now reports. The mirror
    // has to agree with the analytics bar, and the bar renders
    // DerivedAnalyticsDataModel.level — which is computed over totalXP PLUS the
    // language's XP offset. Publishing calculateLevelWithXp(totalXP) here
    // dropped that offset, so every learner carrying one (any learner whose
    // level protection has ever engaged) had a mirror sitting below their own
    // bar, re-published on every sync round-trip (#8582).
    await _storeTotalXP(language);

    // Read the stored stats STRAIGHT from the database rather than through
    // derivedData(). This runs inside analytics init — _initDatabase awaits
    // bulkUpdate, which lands here whenever the analytics room has events since
    // the last local sync — and derivedData() waits on the very init completer
    // that only completes after that call returns. Routing through it hangs
    // analytics initialization, and with it every read that awaits the same
    // completer. Nothing else on this path is init-gated, which is why it was
    // safe before.
    final stats = await _analyticsClientGetter.database.getDerivedStats(
      language,
    );

    await MatrixState.pangeaController.userController.updateAnalyticsProfile(
      languageCode: language,
      // Includes the language's XP offset, exactly as the analytics bar's
      // DerivedAnalyticsDataModel.level does.
      level: stats.level,
    );
  }

  /// Recomputes the language's XP total from the current aggregate, without
  /// publishing a level: while the store refills, it lacks the server's uses.
  ///
  /// Reads per-row uncapped xp sums straight from the aggregate JSON
  /// ([AnalyticsDatabase.getAggregateXPSums]) and folds them with
  /// [foldTotalXP] — the same grouping, blocked/invalid filter and per-construct
  /// cap that [getAggregatedConstructs] applies, without deserializing every
  /// stored use (#8418) — then adds what the learner's goals paid, uncapped.
  Future<void> _storeTotalXP(String language) async {
    final db = _analyticsClientGetter.database;
    final table = await _mergeTableFor(language);
    final sums = await Future.wait([
      db.getAggregateXPSums(ConstructTypeEnum.vocab, language),
      db.getAggregateXPSums(ConstructTypeEnum.morph, language),
    ]);
    final wordXP = foldTotalXP(
      sums.expand((s) => s),
      resolve: table.resolve,
      blocked: blockedConstructs,
    );
    final goalXP = GoalRecord.xpOf(await db.getGoalRecords(language));
    await db.updateTotalXP(wordXP + goalXP, language);
    _invalidateCaches();
  }

  /// The words' part of the XP total, over per-row uncapped xp [sums]: rows
  /// are grouped by their merge-table canonical id ([resolve]), groups whose
  /// canonical is blocked or invalid are dropped, and each remaining group
  /// contributes
  /// `min(sum, kXpForFlower)` — exactly what summing [ConstructUses.points]
  /// over [getAggregatedConstructs] yields.
  @visibleForTesting
  static int foldTotalXP(
    Iterable<({ConstructIdentifier id, int xp})> sums, {
    required ConstructIdentifier Function(ConstructIdentifier) resolve,
    required Set<ConstructIdentifier> blocked,
  }) {
    final byCanonical = <ConstructIdentifier, int>{};
    for (final row in sums) {
      final canonical = resolve(row.id);
      if (blocked.contains(canonical) || canonical.isInvalid) continue;
      byCanonical[canonical] = (byCanonical[canonical] ?? 0) + row.xp;
    }
    var total = 0;
    for (final xp in byCanonical.values) {
      total += min(xp, kXpForFlower);
    }
    return total;
  }

  Future<void> updateBlockedConstructs(
    Set<ConstructIdentifier> constructIds,
    String language,
  ) async {
    await _ensureInitialized();
    for (final constructId in constructIds) {
      _mergeTable.removeConstruct(constructId);
    }
    _invalidateCaches();
    await _recomputeTotalXP(language);
    _invalidateCaches();
  }

  /// Puts restored constructs' XP back into the total. Like
  /// [updateBlockedConstructs] it only recomputes: no XP-gained or level-up
  /// event is added, so a restore shows no animation.
  Future<void> updateRestoredConstructs(
    Set<ConstructIdentifier> constructIds,
    String language,
  ) async {
    await _ensureInitialized();
    await _initMergeTable(language);
    _invalidateCaches();
    await _recomputeTotalXP(language);
    _invalidateCaches();
  }

  /// Drop the uploaded local batches ([batchKeys]) and rebuild the local
  /// aggregates from whatever is still pending, then re-derive the XP total.
  /// This runs right after the uploaded copy has echoed back from the
  /// analytics room; the recompute that echo triggered saw the uses on both
  /// sides, so the total is settled here rather than on the next unrelated
  /// sync. Only the uploaded batches may be dropped — uses recorded while the
  /// upload was in flight were not in it, and clearing the whole language
  /// destroyed them before they were ever sent (#7720). [trimmedBatches] keeps
  /// only the unsent part of a batch the server accepted part of (#9511).
  Future<void> clearLocalAnalytics(
    String language,
    Iterable<String> batchKeys, {
    Map<String, List<OneConstructUse>> trimmedBatches = const {},
    UnfinishedUpload? unfinishedUpload,
  }) async {
    _invalidateCaches();
    await _ensureInitialized();
    await _analyticsClientGetter.database.clearLocalConstructData(
      language,
      batchKeys: batchKeys,
      trimmedBatches: trimmedBatches,
      unfinishedUpload: unfinishedUpload,
    );
    _invalidateCaches();
    // The merge table and blocked constructs the total is folded over are the
    // L2's, so another language's total is left as it is: recomputing it here
    // would store and publish a level built from the wrong language's state.
    // It is recomputed when the learner returns to that language and the sync
    // controller catches up on its analytics room.
    if (language ==
        MatrixState.pangeaController.userController.userL2?.langCodeShort) {
      await _recomputeTotalXP(language);
    }
  }
}
