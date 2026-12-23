import 'dart:async';
import 'dart:developer';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'package:collection/collection.dart';
import 'package:matrix/matrix.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

import 'package:fluffychat/features/analytics/construct_identifier.dart';
import 'package:fluffychat/features/analytics/constructs_model.dart';
import 'package:fluffychat/features/analytics/constructs_upload_result.dart';
import 'package:fluffychat/features/analytics/goal_record.dart';
import 'package:fluffychat/features/analytics/listening_exposure_buffer.dart';
import 'package:fluffychat/features/analytics/saved_analytics_extension.dart';
import 'package:fluffychat/features/analytics_data/analytics_data_service.dart';
import 'package:fluffychat/features/analytics_data/analytics_database.dart';
import 'package:fluffychat/features/analytics_data/analytics_settings_extension.dart';
import 'package:fluffychat/features/analytics_data/analytics_update_dispatcher.dart';
import 'package:fluffychat/features/analytics_data/server_event_arrivals.dart';
import 'package:fluffychat/features/analytics_data/unfinished_upload.dart';
import 'package:fluffychat/features/connection_status/connection_status_controller.dart';
import 'package:fluffychat/features/dosage/dosage_audio_buffer.dart';
import 'package:fluffychat/features/dosage/dosage_engagement_tracker.dart';
import 'package:fluffychat/features/languages/language_model.dart';
import 'package:fluffychat/features/quests/course_progress_room_extension.dart';
import 'package:fluffychat/features/quests/course_progress_writer.dart';
import 'package:fluffychat/features/quests/mission_xp_cache.dart';
import 'package:fluffychat/features/quests/repo/can_do_merges_repo.dart';
import 'package:fluffychat/features/user/user_controller.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/pangea/common/utils/suspension_gate.dart';
import 'package:fluffychat/pangea/extensions/pangea_room_extension.dart';
import 'package:fluffychat/pangea/lemmas/user_lemma_info_extension.dart';
import 'package:fluffychat/widgets/matrix.dart';

class AnalyticsUpdateService with WidgetsBindingObserver {
  /// How many write batches may wait on the device before an upload to the
  /// analytics room. Adding analytics uploads once more than this many are
  /// waiting, or once more than ten minutes have passed since the last
  /// update, so the app does not write to the room on every message. The
  /// five-minute timer started in [start] requests an upload as well.
  static const int _maxMessagesCached = 10;

  /// How long a flush waits for the server's copy of what it sent before
  /// clearing the sent batches anyway. A sync that carries new events returns
  /// at once, so this only runs out on a stalled connection.
  /// Shortened by tests.
  @visibleForTesting
  static Duration serverCopyTimeout = const Duration(seconds: 30);

  /// How far the device's clock may run ahead of the server's before
  /// [_dropUsesOnServer] can miss an event.
  static const Duration _clockSkewAllowance = Duration(hours: 1);

  final AnalyticsDataService dataService;

  /// Test-only injected tracker; when set, [dispose] flushes it directly instead
  /// of the per-account registry.
  final DosageEngagementTracker? _injectedTracker;

  AnalyticsUpdateService(
    this.dataService, {
    DosageEngagementTracker? tracker,
    DosageAudioBuffer? audioBuffer,
    ValueListenable<ConnectionStatus>? connectionStatus,
  }) : _injectedTracker = tracker,
       _injectedAudioBuffer = audioBuffer,
       _connectionStatus =
           connectionStatus ?? ConnectionStatusController.instance.status {
    // Pin the account mxid AT CONSTRUCTION when the client is already logged in.
    // The authoritative pin is [pinAccountId] called from
    // [AnalyticsDataService._initDatabase] the moment `loggedIn` is observed
    // (before the fallible analytics init); this and [start] are backstops.
    pinAccountId();
  }

  /// The account mxid, PINNED the moment the client is logged in (from
  /// [AnalyticsDataService._initDatabase], before the fallible analytics init;
  /// with construction + [start] as backstops) and retained — so teardown
  /// resolves it even after the SDK nulls userID in `clear()` ahead of
  /// `loggedOut`, and even when the analytics init fails before `start`. Not a
  /// raw constructor snapshot (that can precede login on a fresh startup with an
  /// unlogged default client); falls back to a live read until pinned.
  String? _pinnedAccountId;
  String get _accountUserId =>
      _pinnedAccountId ?? dataService.accountUserId ?? '';

  /// Latches the account mxid from the live account id when one is available.
  /// Idempotent; a no-op before login. Called at the earliest logged-in point.
  void pinAccountId() {
    final live = dataService.accountUserId;
    if (live != null && live.isNotEmpty) _pinnedAccountId = live;
  }

  /// This account's engagement tracker (heartbeat/background flush target).
  DosageEngagementTracker? get _tracker =>
      _injectedTracker ?? DosageEngagementTracker.forAccount(_accountUserId);

  /// This account's audio-signal buffer. It rides the SAME three hooks as the
  /// engagement tracker — the 5-minute heartbeat while [SuspensionGate] is
  /// open, the moves off `resumed`, and teardown — plus the return to the
  /// foreground, rather than owning a timer of its own. One lifecycle means the
  /// coverage period, which must be declared whether or not audio occurred, can
  /// never drift out of step with the events it covers.
  DosageAudioBuffer? get _audioBuffer =>
      _injectedAudioBuffer ?? DosageAudioBuffer.forAccount(_accountUserId);

  /// Test-only injected audio buffer; when set, teardown drains it directly
  /// instead of going through the per-account registry.
  final DosageAudioBuffer? _injectedAudioBuffer;

  /// Flushes the audio buffer against this account's live bearer. Fire-and-
  /// forget on the heartbeat and lifecycle paths; awaited only on teardown.
  Future<void> _flushAudio({bool drainAll = false}) =>
      _audioBuffer?.flush(
        drainAll: drainAll,
        accessToken: dataService.accountAccessToken,
      ) ??
      Future.value();

  Completer<void>? _updateCompleter;
  Timer? _periodicTimer;
  late final CourseProgressWriter _courseProgress = CourseProgressWriter(
    readUses: dataService.getUses,
    usesHeldOnce: (language) async {
      await _updateCompleter?.future;
      return await dataService.getUnfinishedUpload(language) == null;
    },
  );

  /// What the connection banner says. Uploads pause while it says the
  /// connection is lost, and run once when it returns.
  final ValueListenable<ConnectionStatus> _connectionStatus;
  late ConnectionStatus _lastConnectionStatus;

  void start() {
    // Backstop pin (the authoritative pin is at the loggedIn observation in
    // _initDatabase): covers any path where that didn't run before start.
    pinAccountId();
    // Piggyback app-lifecycle hooks for the dosage engagement tracker; the
    // 5-minute tick below is its heartbeat flush. Idempotent re-registration
    // so a restart can't stack observers.
    WidgetsBinding.instance
      ..removeObserver(this)
      ..addObserver(this);
    _lifecycleState = WidgetsBinding.instance.lifecycleState;
    _lastConnectionStatus = _connectionStatus.value;
    _connectionStatus
      ..removeListener(_onConnectionStatusChanged)
      ..addListener(_onConnectionStatusChanged);
    MissionXpCache.instance
      ..removeListener(_onMissionXpChanged)
      ..addListener(_onMissionXpChanged);
    _onMissionXpChanged();
    // Open the audio coverage period HERE, not at the first playback: a build
    // that instrumented listening and heard none has to say it was watching, or
    // its zero cannot be told apart from an unknown.
    _audioBuffer?.start();
    final exposure = ListeningExposureBuffer.forAccount(_accountUserId);
    exposure?.onAudioEntry = () {
      final lang = _l2OrNull;
      // Off the playback path. With no L2 yet the entry waits for a later drain.
      if (lang != null) unawaited(Future(() => _storeAudioEntries(lang)));
    };
    // Whatever was recorded before this service started.
    exposure?.onAudioEntry?.call();
    _periodicTimer?.cancel();
    _periodicTimer = Timer.periodic(const Duration(minutes: 5), (_) {
      // A wake in the background fires this tick overdue, and a POST sent
      // then freezes until the next wake (CLIENT-EE8, #9885). The batches
      // keep until the app is back.
      if (SuspensionGate.instance.open.value) {
        // Heartbeat flush of any open engagement span (no-op when none / dark).
        unawaited(_tracker?.flushOpenSpan() ?? Future.value());
        // Heartbeat flush of buffered audio signals + this period's coverage
        // declarations (no-op when dark). Fire-and-forget: nothing waits on it.
        unawaited(_flushAudio());
      }
      if (!dataService.isLogged) {
        ErrorHandler.logError(
          e: "User not logged in on periodic analytics update",
          data: {},
        );
        _periodicTimer?.cancel();
        return;
      }
      // Skip if user hasn't set their L2 yet (e.g., mid-onboarding)
      if (_l2 == null) return;
      // Same rule as the dosage flushes above: a send from an app the OS may
      // suspend fails or freezes (CLIENT-F2N, CLIENT-F4N). The uses stay on
      // the device, and the first tick after the app is back sends them.
      if (!SuspensionGate.instance.open.value) return;
      sendLocalAnalyticsToAnalyticsRoom();
    });
    unawaited(_finishInterruptedUpload());
  }

  /// Uploads at once when the app closed during an upload: until the next one,
  /// uses the server accepted count twice (#9964).
  Future<void> _finishInterruptedUpload() async {
    try {
      if (_l2OrNull == null || !await dataService.hasUnfinishedUpload()) return;
      await sendLocalAnalyticsToAnalyticsRoom();
    } catch (e, s) {
      ErrorHandler.logError(e: e, s: s, data: {});
    }
  }

  Future<void> dispose() async {
    WidgetsBinding.instance.removeObserver(this);
    _connectionStatus.removeListener(_onConnectionStatusChanged);
    MissionXpCache.instance.removeListener(_onMissionXpChanged);
    _periodicTimer?.cancel();
    // Await the final flush so the last open engagement span is actually sent —
    // callers dispose BEFORE invalidating the bearer, so the POST uses a valid
    // token. Dispose the account's tracker via the registry (isolated to this
    // account); a test-injected tracker is flushed directly.
    final injected = _injectedTracker;
    if (injected != null) {
      await injected.flushOpenSpan();
    } else {
      await DosageEngagementTracker.disposeAccount(_accountUserId);
    }
    // Same rule for the audio lane: drain EVERYTHING under the still-valid
    // bearer. A listening observation has no Matrix artefact to re-derive it
    // from, so this is its last chance.
    final injectedBuffer = _injectedAudioBuffer;
    if (injectedBuffer != null) {
      await injectedBuffer.flush(
        drainAll: true,
        accessToken: dataService.accountAccessToken,
      );
    } else {
      await DosageAudioBuffer.disposeAccount(
        _accountUserId,
        accessToken: dataService.accountAccessToken,
      );
    }
    // Drop this account's exposure buffer. Anything still in it is discarded:
    // the store this would drain into is deleted moments from now, and the
    // pre-logout save has already had its chance at it.
    ListeningExposureBuffer.disposeAccount(_accountUserId);
  }

  /// The lifecycle state last seen while this service was listening.
  AppLifecycleState? _lifecycleState;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // A phone woken in the background passes through more states, and a POST
    // sent from one the OS may suspend freezes until the next wake
    // (CLIENT-EE8, #9885). So leaving flushes only from a state where a flush
    // can finish, and coming back sends what was held.
    final gate = SuspensionGate.instance;
    final couldFinish = gate.opensIn(_lifecycleState);
    final canFinish = gate.opensIn(state);
    _lifecycleState = state;
    if (canFinish && !couldFinish) {
      // Also seals the time away on its own. Sealed together with the visit
      // starting now, a long absence would leave that visit with no coverage
      // ([DosageAudioBuffer.maxObservedGap]).
      unawaited(_flushAudio());
    }
    // A span represents FOREGROUND engagement, so any move off `resumed`
    // (inactive/paused/detached/hidden) closes and flushes it; it reopens on
    // the next learner activity.
    if (couldFinish && state != AppLifecycleState.resumed) {
      unawaited(_tracker?.flushOpenSpan() ?? Future.value());
      // Backgrounding is where a session most often ends without a teardown, so
      // it is the audio lane's best chance to land the period it just observed.
      unawaited(_flushAudio());
      // Same reasoning for exposure, one step short: draining moves the open
      // window into the DURABLE local store, which survives an app kill and
      // goes out on the next flush. Nothing is sent from here.
      final lang = _l2OrNull;
      if (lang != null) unawaited(_drainListeningExposure(lang));
    }
  }

  /// Sends what built up while the connection was lost, as soon as it returns.
  void _onConnectionStatusChanged() {
    final wasLost = _lastConnectionStatus.isLost;
    _lastConnectionStatus = _connectionStatus.value;
    if (!wasLost || _lastConnectionStatus.isLost) return;
    final lang = _l2OrNull;
    if (lang == null || !dataService.isLogged) return;
    unawaited(_flushAfterInFlightUpload(lang));
  }

  /// The language whose course progress was checked once its Mission XP was
  /// first read.
  String? _progressCheckedOnRead;

  /// Checks the course progress records once the app has opened and read the
  /// learner's Mission XP, and again after a language switch, so a threshold
  /// changed while the app was closed reaches the teacher dashboard without
  /// waiting for an upload (quests.instructions.md, "What fills a Can-Do").
  /// After that, each time the XP moves, a Mission it completes is recorded
  /// at once ([CourseProgressWriter.update]).
  void _onMissionXpChanged() {
    final lang = _l2OrNull?.langCodeShort;
    if (lang == null) return;
    if (!MissionXpCache.instance.hasReadFor(lang) || !_isActiveAccount) return;
    final readBefore = lang == _progressCheckedOnRead;
    _progressCheckedOnRead = lang;
    unawaited(updateCourseProgress(newCompletionsOnly: readBefore));
  }

  /// An upload already in flight may have started before the connection was
  /// lost and still fail, so the reconnect flush runs after it rather than
  /// joining it.
  Future<void> _flushAfterInFlightUpload(LanguageModel lang) async {
    await _updateCompleter?.future;
    await sendLocalAnalyticsToAnalyticsRoom(l2Override: lang);
  }

  LanguageModel? get _l2 => MatrixState.pangeaController.userController.userL2;

  /// The account's L2, or null when app state is not up yet.
  ///
  /// `MatrixState.pangeaController` is a `late static`, so reading it THROWS
  /// rather than returning null before the app has initialized it. Every other
  /// reader here runs behind the heartbeat, which only ticks once the app is
  /// up; [didChangeAppLifecycleState] does not — the framework calls it on the
  /// UI thread, and a throw there would stall backgrounding. So that one path
  /// asks for the language in a form that can answer "not yet".
  LanguageModel? get _l2OrNull {
    try {
      return _l2;
    } catch (_) {
      return null;
    }
  }

  /// Whether this service's account is the one the app shows. The Mission XP
  /// a course check reads is held once for the app, for that account only, so
  /// a background account checking would file another account's figures.
  bool get _isActiveAccount =>
      MatrixState.isPangeaControllerInitialized &&
      MatrixState.pangeaController.userController.client.userID ==
          dataService.accountUserId;

  Future<Room?> _getAnalyticsRoom({LanguageModel? l2Override}) async {
    final l2 = l2Override ?? _l2;
    if (l2 == null) return null;

    final analyticsRoom = await dataService.getAnalyticsRoom(l2);
    return analyticsRoom;
  }

  Future<void> onUpdateLanguages(LanguageUpdate update) async {
    await sendLocalAnalyticsToAnalyticsRoom(l2Override: update.prevTargetLang);
    await dataService.reinitialize();

    final data = await dataService.derivedData(update.targetLang.langCodeShort);
    MatrixState.pangeaController.userController.updateAnalyticsProfile(
      languageCode: update.targetLang.langCodeShort,
      level: data.level,
    );
  }

  Future<void> addAnalytics(
    String? targetID,
    List<OneConstructUse> newConstructs,
    String language, {
    bool forceUpdate = false,
  }) async {
    await dataService.updateDispatcher.sendLocalAnalyticsUpdate(
      AnalyticsUpdate(newConstructs, targetID: targetID),
      language,
    );

    final localConstructCount = await dataService.getLocalConstructCount(
      language,
    );
    final lastUpdated = await dataService.getLastUpdatedAnalytics(language);
    final difference = DateTime.now().difference(lastUpdated ?? DateTime.now());

    if (forceUpdate ||
        localConstructCount > _maxMessagesCached ||
        difference.inMinutes > 10) {
      sendLocalAnalyticsToAnalyticsRoom();
    }
  }

  /// Records the goals among [records] that the learner holds no record of yet,
  /// as a message's XP is recorded. False, with nothing recorded, unless this
  /// is the account the app shows and [language] is the one its store has
  /// loaded: in any other, what the learner already holds isn't known.
  Future<bool> addGoalRecords(List<GoalRecord> records, String language) async {
    // Waits for the store to load, with what the server holds.
    final held = {
      for (final record in await dataService.getGoalRecords(language))
        record.id,
    };
    if (!_isActiveAccount || dataService.initializedLanguage != language) {
      return false;
    }
    final missing = [
      for (final record in records)
        if (!held.contains(record.id)) record,
    ];
    if (missing.isNotEmpty) await addAnalytics(null, missing, language);
    return true;
  }

  /// The audio store in progress. Each store runs after the last, so a caller
  /// that awaits one has every earlier entry on disk: the pre-logout save would
  /// otherwise find the buffer empty mid-write and let the store be deleted.
  Future<void> _audioStore = Future.value();

  /// Moves held audio entries into the local store.
  Future<void> _storeAudioEntries(LanguageModel language) =>
      _audioStore = _audioStore.then((_) => _storeHeldAudioEntries(language));

  /// Never throws, or it would break the chain above: a failed write leaves the
  /// entries held for the next drain.
  Future<void> _storeHeldAudioEntries(LanguageModel language) async {
    final buffer = ListeningExposureBuffer.forAccount(_accountUserId);
    if (buffer == null) return;
    final entries = buffer.drainAudioEntries();
    if (entries.isEmpty) return;
    try {
      await dataService.storeAudioEntries(entries, language.langCodeShort);
    } catch (err, s) {
      buffer.restoreAudioEntries(entries);
      ErrorHandler.logErrorOnce(
        key: "audio-entries-store-failed",
        e: err,
        s: s,
        data: {"rows": entries.length},
        level: SentryLevel.warning,
      );
    }
  }

  /// Moves any buffered listening exposure into the local store.
  ///
  /// Deliberately called from [sendLocalAnalyticsToAnalyticsRoom] rather than
  /// wired separately: every path that flushes analytics already goes through
  /// there — the heartbeat, the [addAnalytics] triggers, a language switch and,
  /// the one that matters most, the pre-logout save in `p_logout`, which is the
  /// last moment a valid bearer exists before the store is deleted.
  Future<void> _drainListeningExposure(LanguageModel language) async {
    await _storeAudioEntries(language);
    final buffer = ListeningExposureBuffer.forAccount(_accountUserId);
    if (buffer == null || buffer.isEmpty) return;
    // Only this language's rows. The buffer may be holding exposure in others —
    // a voice message in a language that is not the L2, a word tapped in a
    // message somebody wrote in their own language — and filing those here is
    // exactly the mislabeling per-language isolation forbids. They stay held,
    // and are evicted by the buffer's own bound if no drain ever claims them.
    final uses = buffer.drain(language.langCodeShort);
    if (uses.isEmpty) return;
    try {
      // No targetID: a drain is not a message, and the local store keys on its
      // own stamp anyway. One drain is one write batch, which is what keeps
      // exposure from moving the `_maxMessagesCached` flush trigger.
      await addAnalytics(null, uses, language.langCodeShort);
    } catch (err, s) {
      // The drain already emptied the buffer, so a failed write would lose the
      // window outright. Put it back and let the next drain retry.
      //
      // Caught HERE rather than left to the caller: the lifecycle path calls
      // this through `unawaited`, where a throw is an unhandled async error,
      // and the send path calls it before its own try block. Neither would
      // have restored the rows.
      buffer.restore(language.langCodeShort, uses);
      ErrorHandler.logErrorOnce(
        key: "listening-exposure-drain-failed",
        e: err,
        s: s,
        data: {"rows": uses.length},
        level: SentryLevel.warning,
      );
    }
  }

  /// Uploads every language's pending uses, then checks the course progress
  /// records ([updateCourseProgress]) unless [checkCourseProgress] is false,
  /// as it is for the save before logout.
  Future<void> sendLocalAnalyticsToAnalyticsRoom({
    LanguageModel? l2Override,
    bool checkCourseProgress = true,
  }) async {
    final lang = l2Override ?? _l2;
    if (lang == null) {
      // A learner who has not chosen a language to learn yet, as in
      // onboarding or signing out before choosing one, has recorded nothing
      // to send (CLIENT-F6V). Uses left on the device with no language to
      // send them under would be lost, so those are still reported.
      final Set<String> pending;
      try {
        pending = await dataService.getLocalUseLanguages();
      } catch (e, s) {
        ErrorHandler.logError(e: e, s: s, data: {"l2Override": l2Override});
        return;
      }
      // silent-ok: no language and nothing recorded is an ordinary state.
      if (pending.isEmpty) return;
      ErrorHandler.logError(
        e: "No L2 language set for user",
        data: {"l2Override": l2Override, "pendingLanguages": pending.length},
        level: SentryLevel.warning,
      );
      return;
    }

    // Before the in-flight check, not after: a logout-time save that coincided
    // with a heartbeat would otherwise return early and leave the window's
    // exposure in a buffer that is about to be dropped.
    await _drainListeningExposure(lang);

    // A send now would fail after the SDK's full send timeout. The uses stay
    // on the device, and the reconnect flush sends them.
    if (_connectionStatus.value.isLost) return;

    final inProgress =
        _updateCompleter != null && !_updateCompleter!.isCompleted;

    if (inProgress) {
      await _updateCompleter!.future;
      return;
    }

    _updateCompleter = Completer<void>();
    var uploaded = false;
    try {
      // A language switch made while offline leaves the old language's
      // batches here, and nothing else sends them unless the learner switches
      // back. Only the current language may create a room: other languages
      // include uses filed under a language the learner never studied, such
      // as speech from a call held in their L1.
      final languages = [
        lang,
        for (final code in await dataService.getLocalUseLanguages())
          if (code != lang.langCodeShort)
            LanguageModel(langCode: code, displayName: code),
      ];
      for (final language in languages) {
        try {
          await _updateAnalytics(language, createRoom: language == lang);
        } on AnalyticsDatabaseClosedException {
          rethrow;
        } catch (err, s) {
          // One language's failure must not hold back the others; its batches
          // stay on the device for the next flush.
          ErrorHandler.logError(
            e: err,
            s: s,
            data: {
              "l2Override": l2Override,
              "language": language.langCodeShort,
            },
          );
        }
      }
      uploaded = true;
    } on AnalyticsDatabaseClosedException catch (err, s) {
      // The store is gone and this instance cannot revive it, so every later
      // tick would fail identically. Stop the timer rather than let a dead
      // database generate one Sentry event every 5 minutes for the life of
      // the session (#8525) — that loop is what made this look like hundreds
      // of incidents instead of one.
      _periodicTimer?.cancel();
      _periodicTimer = null;
      // Transient by nature: teardown racing an in-flight flush. Reported
      // once per session, at warning, per the severity policy in
      // repos-and-error-handling.instructions.md.
      ErrorHandler.logErrorOnce(
        key: "analytics-update-database-closed",
        e: err,
        s: s,
        data: {"l2Override": l2Override},
        level: SentryLevel.warning,
      );
    } catch (err, s) {
      ErrorHandler.logError(e: err, s: s, data: {"l2Override": l2Override});
    } finally {
      _updateCompleter?.complete();
      _updateCompleter = null;
    }
    // Whether or not there were uses to send, but only once the upload is
    // done: the check reads outlines over the network, and an upload that
    // waited on it would stall behind a slow server. Not for the language a
    // switch is leaving, since the Mission XP the check reads is the current
    // language's.
    if (checkCourseProgress &&
        uploaded &&
        lang.langCodeShort == _l2OrNull?.langCodeShort) {
      unawaited(updateCourseProgress());
    }
  }

  /// Checks the learner's stars and each joined course's Mission figures, and
  /// stores the ones that changed ([CourseProgressWriter]): after every upload,
  /// and when a session's goals are awarded or it is saved. With
  /// [newCompletionsOnly], as the Mission XP moves between uploads or the stored
  /// stars change, it stores only a new star or a Mission newly complete. The
  /// stored stars are then published on the learner's profile. Reports its own
  /// failures: every caller starts it without waiting for it.
  Future<void> updateCourseProgress({bool newCompletionsOnly = false}) async {
    try {
      final lang = _l2OrNull;
      if (lang == null || !dataService.isLogged || !_isActiveAccount) return;
      // The reconnect flush checks again.
      if (_connectionStatus.value.isLost) return;
      final analyticsRoom = dataService.getAnalyticsRoomLocal(lang);
      // Nothing has been uploaded in this language yet; the upload that
      // creates its room checks again.
      if (analyticsRoom == null) return;
      await _courseProgress.update(
        analyticsRoom,
        lang.langCodeShort,
        newCompletionsOnly: newCompletionsOnly,
      );
      // Until the merged Can-Dos are known, one and its new one would count
      // their stars twice, and the profile only goes up.
      if (!CanDoMergesRepo.isRead) return;
      // Another account may be active by now, and it is that one's profile.
      final stars = analyticsRoom.canDoStars;
      if (stars == null || !_isActiveAccount) return;
      await MatrixState.pangeaController.userController.updateCanDoStars(
        languageCode: lang.langCodeShort,
        canDoStars: stars.total,
      );
    } catch (e, s) {
      ErrorHandler.logError(e: e, s: s, data: {});
    }
  }

  /// Uploads the pending local batches and clears what the server accepted.
  /// Uses recorded while the upload was in flight land in new batches with new
  /// keys and stay pending for the next flush (#7720), and so does whatever
  /// the server did not accept (#9511). Without [createRoom], a language that
  /// has no analytics room keeps its batches.
  Future<void> _updateAnalytics(
    LanguageModel language, {
    required bool createRoom,
  }) async {
    final langCode = language.langCodeShort;
    var batches = (await dataService.getLocalUseBatches(
      langCode,
    )).entries.toList();
    if (batches.isEmpty) return;
    final analyticsRoom = createRoom
        ? await _getAnalyticsRoom(l2Override: language)
        : dataService.getAnalyticsRoomLocal(language);
    if (analyticsRoom == null) {
      debugPrint(
        "No analytics room found for L2 Override: ${language.langCodeShort}",
      );
      return;
    }

    var unfinished = await dataService.getUnfinishedUpload(langCode);
    if (unfinished != null) {
      unfinished = await _dropUsesOnServer(
        language,
        batches,
        analyticsRoom,
        unfinished,
      );
      batches = (await dataService.getLocalUseBatches(
        langCode,
      )).entries.toList();
      if (batches.isEmpty) return;
    }
    if (unfinished == null) {
      unfinished = UnfinishedUpload(DateTime.now());
      await dataService.saveUnfinishedUpload(langCode, unfinished);
    }

    final arrivals = ServerEventArrivals(analyticsRoom);
    final closings = SuspensionGate.instance.closings;
    // Whether the OS may have suspended the app during the upload. A send cut
    // off that way fails, and a sync paused that way brings no server copy;
    // neither says anything about the server (CLIENT-F2N, CLIENT-F4N).
    bool suspended() =>
        !SuspensionGate.instance.open.value ||
        SuspensionGate.instance.closings != closings;
    try {
      final upload = await analyticsRoom.sendConstructsEvent(
        batches.map((batch) => batch.value).toList(),
      );
      if (!upload.allAccepted && !suspended()) _reportRefusedUpload(upload);
      await _waitForServerCopy(arrivals, upload, suspended: suspended);
      await _clearAcceptedUses(language, batches, upload, unfinished);
    } finally {
      await arrivals.cancel();
    }
  }

  /// Clears the uses in [batches] that [analyticsRoom] already holds from
  /// [unfinished], and returns what is left of it: null once nothing is.
  ///
  /// A repeated transaction id would not do: the server forgets one after a
  /// day, and the learner may not be back by then.
  Future<UnfinishedUpload?> _dropUsesOnServer(
    LanguageModel language,
    List<MapEntry<String, List<OneConstructUse>>> batches,
    Room analyticsRoom,
    UnfinishedUpload unfinished,
  ) async {
    final events = await analyticsRoom.getServerConstructUses(
      since: unfinished.startedAt.subtract(_clockSkewAllowance),
    );
    events.removeWhere((id, _) => unfinished.settledEventIds.contains(id));
    // Counted, since a message can hold the same use twice.
    final onServer = EqualityMap<Object?, int>(const DeepCollectionEquality());
    for (final use in events.values.flattened) {
      onServer[use] = (onServer[use] ?? 0) + 1;
    }

    final acceptedKeys = <String>[];
    final trimmedBatches = <String, List<OneConstructUse>>{};
    for (final batch in batches) {
      final unsent = batch.value.where((use) {
        final json = use.toJson();
        final count = onServer[json] ?? 0;
        if (count > 0) onServer[json] = count - 1;
        return count == 0;
      }).toList();
      if (unsent.isEmpty) {
        acceptedKeys.add(batch.key);
      } else if (unsent.length < batch.value.length) {
        trimmedBatches[batch.key] = unsent;
      }
    }
    final remaining = acceptedKeys.length == batches.length
        ? null
        : unfinished.settling(events.keys);
    await _clearUses(language, acceptedKeys, trimmedBatches, remaining);
    return remaining;
  }

  /// Clears the batches the server accepted, and cuts a batch it accepted
  /// only the first part of down to the uses it did not, so that part is not
  /// sent twice.
  Future<void> _clearAcceptedUses(
    LanguageModel language,
    List<MapEntry<String, List<OneConstructUse>>> batches,
    ConstructsUploadResult upload,
    UnfinishedUpload unfinished,
  ) async {
    final acceptedKeys = batches
        .take(upload.acceptedBatchCount)
        .map((batch) => batch.key)
        .toList();
    final trimmedBatches = <String, List<OneConstructUse>>{};
    if (upload.partlyAcceptedUseCount > 0) {
      final splitBatch = batches[upload.acceptedBatchCount];
      trimmedBatches[splitBatch.key] = splitBatch.value.sublist(
        upload.partlyAcceptedUseCount,
      );
    }
    await _clearUses(
      language,
      acceptedKeys,
      trimmedBatches,
      // A send that reports failure may still have reached the server, so
      // after one the next upload checks.
      upload.allAccepted ? null : unfinished.settling(upload.acceptedEventIds),
    );
  }

  Future<void> _clearUses(
    LanguageModel language,
    List<String> acceptedKeys,
    Map<String, List<OneConstructUse>> trimmedBatches,
    UnfinishedUpload? unfinishedUpload,
  ) async {
    if (acceptedKeys.isEmpty && trimmedBatches.isEmpty) return;
    await dataService.clearLocalAnalytics(
      language.langCodeShort,
      acceptedKeys,
      trimmedBatches: trimmedBatches,
      unfinishedUpload: unfinishedUpload,
    );
    // From when the server's copy was stored until now, the store held the
    // accepted uses twice, and a Mission XP read in between counted them
    // twice. Read again before the upload ends, so neither the Can-Do meters
    // nor the course progress check after it keep that figure (#9932).
    final missionXp = MissionXpCache.instance;
    if (missionXp.isWiredTo(dataService)) await missionXp.refresh();
  }

  void _reportRefusedUpload(ConstructsUploadResult upload) {
    // Expected when the connection dropped during the upload; the banner has
    // usually caught up by the time the SDK gives up on the send.
    if (_connectionStatus.value.isLost) return;
    ErrorHandler.logErrorOnce(
      key: "analytics-upload-refused",
      e: "The server did not accept an analytics upload",
      data: {
        "batchCount": upload.batchCount,
        "acceptedBatchCount": upload.acceptedBatchCount,
      },
      level: SentryLevel.warning,
    );
  }

  /// Waits for the server's copy of the last accepted event to reach the
  /// device. Clearing the batches before it arrives leaves their uses out of
  /// the XP total until it does.
  Future<void> _waitForServerCopy(
    ServerEventArrivals arrivals,
    ConstructsUploadResult upload, {
    required bool Function() suspended,
  }) async {
    final lastEventId = upload.acceptedEventIds.lastOrNull;
    if (lastEventId == null) return;
    final arrived = await arrivals.waitFor(lastEventId, serverCopyTimeout);
    // silent-ok: the app may have been suspended while it waited, so the sync
    // that brings the copy was paused, not late.
    if (arrived || suspended()) return;
    // The server has the uses, so clearing is still right: holding the batches
    // would send them a second time.
    ErrorHandler.logErrorOnce(
      key: "analytics-upload-server-copy-late",
      e: "The server's copy of an analytics upload did not arrive in time",
      data: {"timeoutSeconds": serverCopyTimeout.inSeconds},
      level: SentryLevel.warning,
    );
  }

  /// Files session [roomId] in the learner's analytics room for [lang]: the
  /// saved list every activity XP figure reads. False when there is no
  /// analytics room for [lang] to file it in; a failed write throws.
  Future<bool> sendActivityAnalytics(String roomId, LanguageModel lang) async {
    final analyticsRoom = await _getAnalyticsRoom(l2Override: lang);
    if (analyticsRoom == null) return false;

    await analyticsRoom.addActivityRoomIds({roomId});
    return true;
  }

  /// Takes session [roomId] off the saved list for [lang], the reverse of
  /// [sendActivityAnalytics]. False when there is no analytics room for
  /// [lang]; a failed write throws.
  Future<bool> removeActivityAnalytics(
    String roomId,
    LanguageModel lang,
  ) async {
    final analyticsRoom = await _getAnalyticsRoom(l2Override: lang);
    if (analyticsRoom == null) return false;

    await analyticsRoom.removeActivityRoomId(roomId);
    return true;
  }

  /// Hides [constructIds] from the learner, which the UI calls deleting
  /// (analytics-system.instructions.md, "Blocking constructs"). The blocked
  /// list is one state event, `PangeaEventTypes.analyticsSettings`, in the
  /// current language's analytics room, so one word or many is a single write
  /// and the list follows the learner across devices. Only vocab constructs
  /// are offered for blocking. Uses of a blocked construct are still collected
  /// and stored; they are hidden, not dropped.
  Future<void> blockConstructs(List<ConstructIdentifier> constructIds) async {
    final analyticsRoom = await _getAnalyticsRoom();
    if (analyticsRoom == null) return;

    final current = analyticsRoom.analyticsSettings;
    final blockedConstructs = current.blockedConstructs;
    final updated = current.copyWith(
      blockedConstructs: {...blockedConstructs, ...constructIds},
    );

    await analyticsRoom.setAnalyticsSettings(updated);
  }

  /// Restores [constructIds], undoing [blockConstructs], in one write.
  Future<void> unblockConstructs(List<ConstructIdentifier> constructIds) async {
    final analyticsRoom = await _getAnalyticsRoom();
    if (analyticsRoom == null) return;

    final current = analyticsRoom.analyticsSettings;
    final remaining = current.blockedConstructs
        .where((c) => !constructIds.contains(c))
        .toSet();
    if (remaining.length == current.blockedConstructs.length) return;

    await analyticsRoom.setAnalyticsSettings(
      current.copyWith(blockedConstructs: remaining),
    );
  }

  /// Saves the learner's [emoji] or [meaning] for a word, and returns whether
  /// the room has it now. A save waits for the one before it for that word, so
  /// that the last choice is the one kept.
  Future<bool> setLemmaInfo(
    ConstructIdentifier constructId, {
    String? emoji,
    String? meaning,
  }) async {
    // The word is in the language being learned now, whatever it is by the time
    // its turn comes.
    final language = _l2;
    if (language == null) return false;

    final previous = _lemmaInfoSaves[constructId];
    final ended = Completer<void>();
    _lemmaInfoSaves[constructId] = ended.future;
    try {
      await previous;
      return await _setLemmaInfo(
        constructId,
        language,
        emoji: emoji,
        meaning: meaning,
      );
    } finally {
      ended.complete();
    }
  }

  /// When the latest save for each word ends, whether or not it failed.
  final Map<ConstructIdentifier, Future<void>> _lemmaInfoSaves = {};

  Future<bool> _setLemmaInfo(
    ConstructIdentifier constructId,
    LanguageModel language, {
    String? emoji,
    String? meaning,
  }) async {
    final analyticsRoom = await _getAnalyticsRoom(l2Override: language);
    if (analyticsRoom == null) return false;

    final userLemmaInfo = analyticsRoom.getUserSetLemmaInfo(constructId);
    final updated = userLemmaInfo.copyWith(
      emojis: emoji == null ? null : [emoji],
      meaning: meaning,
    );
    if (userLemmaInfo == updated) return true;

    try {
      await analyticsRoom.setUserSetLemmaInfo(constructId, updated);
      return true;
    } catch (err, s) {
      debugger(when: kDebugMode);
      ErrorHandler.logError(e: err, data: userLemmaInfo.toJson(), s: s);
      return false;
    }
  }
}
