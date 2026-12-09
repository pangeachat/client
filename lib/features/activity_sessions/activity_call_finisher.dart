import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';

import 'package:async/async.dart' as async show Result;
import 'package:matrix/matrix.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

import 'package:fluffychat/features/activity_sessions/activity_call_copy.dart';
import 'package:fluffychat/features/activity_sessions/activity_call_records.dart';
import 'package:fluffychat/features/activity_sessions/activity_roles_room_extension.dart';
import 'package:fluffychat/features/analytics/construct_use_type_enum.dart';
import 'package:fluffychat/features/analytics/constructs_model.dart';
import 'package:fluffychat/features/analytics_data/analytics_data_service.dart';
import 'package:fluffychat/features/bot/utils/bot_name.dart';
import 'package:fluffychat/features/bot_call/bot_call_controller.dart';
import 'package:fluffychat/features/bot_call/bot_call_recording.dart';
import 'package:fluffychat/features/bot_call/bot_call_session.dart';
import 'package:fluffychat/features/dosage/dosage_audio_category.dart';
import 'package:fluffychat/features/dosage/dosage_audio_signals.dart';
import 'package:fluffychat/features/dosage/dosage_signal_identity.dart';
import 'package:fluffychat/features/languages/language_constants.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/routes/chat/calls/active_call.dart';
import 'package:fluffychat/routes/chat/calls/call_audio_event.dart';
import 'package:fluffychat/routes/chat/calls/call_audio_merge_coordinator.dart';
import 'package:fluffychat/routes/chat/calls/call_audio_opus.dart';
import 'package:fluffychat/routes/chat/calls/call_audio_pending_store.dart';
import 'package:fluffychat/routes/chat/calls/call_audio_repo.dart';
import 'package:fluffychat/routes/chat/calls/call_half_in_flight.dart';
import 'package:fluffychat/routes/chat/calls/call_record.dart';
import 'package:fluffychat/routes/chat/calls/call_session.dart' as call_ui;
import 'package:fluffychat/routes/chat/calls/call_transcript_event.dart';
import 'package:fluffychat/routes/chat/calls/transcript_repo.dart';
import 'package:fluffychat/routes/chat/events/constants/message_constants.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';
import 'package:fluffychat/routes/chat/events/models/representation_content_model.dart';
import 'package:fluffychat/routes/chat/events/models/tokens_event_content_model.dart';
import 'package:fluffychat/routes/chat/events/repo/token_api_models.dart';
import 'package:fluffychat/routes/chat/events/repo/tokens_repo.dart';
import 'package:fluffychat/routes/chat/events/speech_to_text/speech_to_text_response_model.dart';
import 'package:fluffychat/widgets/matrix.dart';

/// What the finisher needs to know about a live call, read from the call
/// session as it changes. A seam so the rules can run without a real call.
class ActivityCallState {
  final String? callKey;
  final bool answered;
  final bool over;

  /// Why the call's end finishes this learner's seat: `hangup` (either
  /// person pressed end) or `cap`; null for a drop, which finishes nobody.
  final String? finishReason;

  const ActivityCallState({
    required this.callKey,
    required this.answered,
    required this.over,
    required this.finishReason,
  });
}

/// Tokenises a bot-call learner turn; null when it could not be (the turn is
/// then sent without tokens).
typedef BotTurnTokenize = Future<PangeaMessageTokens?> Function(String text);

/// Credits a sent bot-call learner turn once, like a typed message.
typedef BotTurnCredit =
    Future<void> Function({
      required String roomId,
      required String eventId,
      required String text,
      required PangeaMessageTokens tokens,
    });

/// Uploads a bot call's recording and returns its content URI.
typedef BotRecordingUpload =
    Future<Uri> Function(Uint8List bytes, {required String mimetype});

/// Owns everything between a call played for a Hard activity session and this
/// learner's finished seat (activities-by-call plan, section 6, rules 1 to 3;
/// contract sections 3 and 4). One per signed-in account.
///
/// - A durable record is kept per call from its start; a call nobody answered
///   deletes it.
/// - The call copy is derived from this learner's own halves once they are in
///   the DM, for every record, whether or not finishing was asked for, so a
///   dropped call's speech still reaches the activity.
/// - Finishing is an intent. Once every record of the session has a confirmed
///   copy, the finish request is sent; it is sent again while the seat is
///   still unfinished a while later, since the bot can miss an event sent
///   while it was down. The app never writes the seat's finish itself.
/// - Records and the intent are kept until a server sync shows the seat
///   finished.
///
/// Runs after a call ends, on every server sync and on app resume, while it
/// holds anything.
class ActivityCallFinisher {
  final Client client;
  final ActivityCallStore store;
  final RelationsFetcher _fetch;
  final Future<String> Function(
    String roomId,
    String type,
    String txnId,
    Map<String, Object?> content,
  )
  _send;
  final bool Function(String sessionRoomId) _seatFinished;
  final bool Function(String sessionRoomId) _sessionGone;
  final DateTime Function() _now;
  final Future<bool> Function() _ready;
  final BotTurnTokenize _tokenize;
  final BotTurnCredit? _credit;
  final BotRecordingUpload _upload;

  /// Pangea Bot's user id, the speaker of a bot call's lines.
  final String Function() _botUserId;

  /// Makes sure the access token is not about to expire, refreshing it if so.
  final Future<void> Function() _freshToken;

  /// Uploads this account's analytics kept on the device; null uploads
  /// nothing (see [_uploadAnalyticsOnce]).
  final Future<void> Function()? _uploadAnalytics;

  ActivityCallFinisher({
    required this.client,
    this.store = const SharedPreferencesActivityCallStore(),
    @visibleForTesting RelationsFetcher? fetch,
    @visibleForTesting
    Future<String> Function(
      String roomId,
      String type,
      String txnId,
      Map<String, Object?> content,
    )?
    send,
    @visibleForTesting bool Function(String sessionRoomId)? seatFinished,
    @visibleForTesting bool Function(String sessionRoomId)? sessionGone,
    @visibleForTesting DateTime Function()? now,
    @visibleForTesting Future<bool> Function()? ready,
    BotTurnCredit? credit,
    @visibleForTesting BotTurnTokenize? tokenize,
    @visibleForTesting BotRecordingUpload? upload,
    @visibleForTesting String Function()? botUserId,
    @visibleForTesting Future<void> Function()? freshToken,
    Future<void> Function()? uploadAnalytics,
  }) : _freshToken = freshToken ?? client.ensureNotSoftLoggedOut,
       _credit = credit,
       _botUserId = botUserId ?? (() => BotName.byEnvironment),
       _tokenize = tokenize ?? _tokenizeWithRepo,
       _upload =
           upload ??
           ((bytes, {required mimetype}) => client.uploadContent(
             bytes,
             filename: mimetype == kCallAudioOggMimetype
                 ? 'call_audio.ogg'
                 : 'call_audio.wav',
             contentType: mimetype,
           )),
       _uploadAnalytics = uploadAnalytics,
       _fetch = fetch ?? relationsFetcherFor(client),
       _send = send ?? client.sendMessage,
       _seatFinished =
           seatFinished ??
           ((id) => client.getRoomById(id)?.hasCompletedRole ?? false),
       _sessionGone =
           sessionGone ??
           ((id) {
             final room = client.getRoomById(id);
             return room == null ||
                 room.membership == Membership.leave ||
                 room.membership == Membership.ban;
           }),
       _now = now ?? DateTime.now,
       _ready =
           ready ??
           (() async {
             // Before the stored rooms are loaded and one sync has come back,
             // a missing room means "not loaded yet", never "left".
             await client.roomsLoading;
             return client.isLogged() && client.prevBatch != null;
           });

  /// The finish request's event type (contract section 4).
  static const finishRequestType = 'pangea.activity_finish_request';

  /// How long after a finish request the seat may still read unfinished
  /// before the request is sent again.
  static const resendAfter = Duration(minutes: 2);

  /// The least time before a call's copy is tried again after an attempt
  /// FAILED (the DM could not be read, or the send was refused). An attempt
  /// that only finds the halves not in the DM yet is not a failure and waits
  /// for nothing: the next sync, which brings those halves, tries again.
  static const copyRetryEvery = Duration(seconds: 15);

  /// How long a call's record is kept for its merged copy after the call: the
  /// merge coordinator's own limit on waiting for a call's merge. Past it no
  /// merged copy is posted.
  static const mergedCopyGivenUpAfter =
      CallAudioMergeCoordinator.defaultIndexTtl;

  /// The least time between two reads of the DM for a call's merge.
  static const mergedCheckEvery = Duration(minutes: 1);

  /// The longest a pass waits on one read of the DM for a call's merge; past
  /// it the read is tried again on a later pass.
  static const mergedLookupWait = Duration(seconds: 20);

  /// The longest a pass waits on the upload after a call; past it the upload
  /// goes on by itself and the pass moves on.
  static const analyticsUploadWait = Duration(seconds: 30);

  /// After this long without this device's transcript half in the DM, the
  /// copy is made without it rather than holding the seat open for ever. The
  /// half goes through a durable outbox, so this is only for one that was
  /// lost outright.
  static const transcriptGivenUpAfter = Duration(days: 30);

  /// How long a record never noted as answered is kept after its call, while
  /// the DM is checked for this device's transcript half, before it is
  /// deleted as a call nobody answered.
  static const unansweredKeptFor = PendingCallAudio.ttl;

  static final Map<Client, ActivityCallFinisher> _byClient = {};

  /// The finisher of [client]'s account, or null before it started.
  static ActivityCallFinisher? forClient(Client client) => _byClient[client];

  /// Bumped whenever what the session screen shows may have changed.
  final ValueNotifier<int> revision = ValueNotifier(0);

  final Map<String, ActivityCallRecord> _records = {};
  final Map<String, ActivityFinishIntent> _intents = {};

  /// The records whose call is still running in this process. A record not in
  /// here is a call that is over: after a restart nothing is running.
  final Map<String, VoidCallback> _live = {};
  final Map<String, DateTime> _lastCopyFailure = {};
  final Map<String, DateTime> _lastMergedCheck = {};

  /// Set when a call's copy has landed in this pass: the call is over and
  /// its words credited, so the pass ends with one upload.
  bool _uploadDue = false;

  /// Records and intents whose last write to the store failed, written again
  /// on the next pass so a restart does not lose them.
  final Set<String> _unsavedRecords = {};
  final Set<String> _unsavedIntents = {};

  /// Records and intents whose removal from the store failed, removed again
  /// on the next pass so they do not come back after a restart.
  final Set<String> _unremovedRecords = {};
  final Set<String> _unremovedIntents = {};

  StreamSubscription<SyncUpdate>? _syncSub;
  bool _loaded = false;
  Future<void>? _loading;
  bool _disposed = false;
  Future<void>? _running;
  bool _runAgain = false;

  String? get _owner => client.userID;

  void _bump() {
    if (!_disposed) revision.value++;
  }

  /// [_load] for an input that must not be lost to a failed read: the input
  /// is kept in memory regardless, and the read is retried by the next pass.
  Future<void> _loadForInput() async {
    try {
      await _load();
    } catch (e, s) {
      ErrorHandler.logError(e: e, s: s, data: {});
    }
  }

  void start() {
    _byClient[client] = this;
    _syncSub = client.onSync.stream.listen((update) {
      if (_loaded) {
        _hearPartners(update);
      } else {
        unawaited(_loadForInput().then((_) => _hearPartners(update)));
      }
      // A record waiting only for the partner's copy needs nothing from a
      // pass: [_hearPartners] above is all a sync can do for it, and marking
      // it heard there makes this false, so the pass that lets it go runs.
      if (_records.values.every(_awaitsOnlyPartner) &&
          _intents.isEmpty &&
          _unremovedRecords.isEmpty &&
          _unremovedIntents.isEmpty &&
          _loaded) {
        return;
      }
      unawaited(run());
    });
    unawaited(run());
  }

  void dispose() {
    _disposed = true;
    if (identical(_byClient[client], this)) _byClient.remove(client);
    _syncSub?.cancel();
    for (final detach in _live.values) {
      detach();
    }
    _live.clear();
    revision.dispose();
  }

  /// Reads the store once; every caller waits on the same read, so a slower
  /// read can never overwrite state written after the first one finished.
  Future<void> _load() => _loading ??= _readStore().catchError((Object e) {
    // A failed read is tried again by the next caller.
    _loading = null;
    throw e;
  });

  Future<void> _readStore() async {
    final owner = _owner;
    for (final record in await store.records()) {
      // Never over a record this run already holds: it is newer.
      if (record.owner != owner) continue;
      _records.putIfAbsent(record.id, () => record);
      // A call from an earlier run ended no later than now.
      _endedAt.putIfAbsent(record.id, _now);
    }
    for (final intent in await store.intents()) {
      if (intent.owner == owner) _intents.putIfAbsent(intent.id, () => intent);
    }
    _loaded = true;
    // Screens that rendered before the stored state was read learn of it now.
    _bump();
  }

  // ------------------------------------------------------------ for screens

  Iterable<ActivityCallRecord> _recordsOf(String sessionRoomId) =>
      _records.values.where((r) => r.sessionRoomId == sessionRoomId);

  ActivityFinishIntent? _intentOf(String sessionRoomId) =>
      _intents['${_owner ?? ''}|$sessionRoomId'];

  /// Whether this learner's call in [sessionRoomId] is being saved: they
  /// asked to finish and the seat is not finished yet, or a call they talked
  /// on has ended and its copy is not in the session yet.
  bool isSaving(String sessionRoomId) =>
      !_seatFinished(sessionRoomId) &&
      (_intentOf(sessionRoomId) != null || _copyPending(sessionRoomId));

  /// Whether a call of [sessionRoomId] that was talked on has ended and its
  /// copy is not in the session yet: this learner's call is being saved,
  /// whoever ended it.
  bool _copyPending(String sessionRoomId) => _recordsOf(
    sessionRoomId,
  ).any((r) => r.answered && !r.settled && !_live.containsKey(r.id));

  /// When the saving began: finishing asked for, or else when the earliest
  /// call still waiting for its copy ended (for a call restored after a
  /// restart, when this run loaded it). Null while not saving.
  DateTime? savingSince(String sessionRoomId) {
    if (!isSaving(sessionRoomId)) return null;
    final intent = _intentOf(sessionRoomId);
    if (intent != null) {
      return DateTime.fromMillisecondsSinceEpoch(intent.requestedAtMs);
    }
    DateTime? earliest;
    for (final r in _recordsOf(sessionRoomId)) {
      if (!r.answered || r.settled || _live.containsKey(r.id)) {
        continue;
      }
      final ended = _endedAt[r.id] ??= _now();
      if (earliest == null || ended.isBefore(earliest)) earliest = ended;
    }
    return earliest;
  }

  /// When each call this run followed ended, by record id.
  final Map<String, DateTime> _endedAt = {};

  /// Whether this device has placed or answered any call for [sessionRoomId],
  /// live or ended.
  bool hasCallFor(String sessionRoomId) => _recordsOf(sessionRoomId).isNotEmpty;

  /// Whether a call of [sessionRoomId] was talked on and then ended without
  /// finishing being asked for: the screen offers "Call again".
  bool hadDroppedCall(String sessionRoomId) =>
      // A finished seat keeps a call's record only for its merged copy.
      !_seatFinished(sessionRoomId) &&
      _intentOf(sessionRoomId) == null &&
      !_copyPending(sessionRoomId) &&
      _recordsOf(
        sessionRoomId,
      ).any((r) => r.answered && !_live.containsKey(r.id));

  // ------------------------------------------------------------ inputs

  /// Starts tracking a call placed or answered for [sessionRoomId] in
  /// [dmRoomId]: saves its record now, then follows [state] until it is over.
  /// [listen] attaches a listener to the call and returns its detach.
  Future<void> watchCall({
    required String sessionRoomId,
    required String dmRoomId,
    required ActivityCallState Function() state,
    required VoidCallback Function(VoidCallback onChange) listen,
  }) async {
    final owner = _owner;
    if (owner == null || _disposed) return;
    // The call's start, taken before any await: segment times are measured
    // from it.
    final startedAtMs = _now().millisecondsSinceEpoch;
    await _loadForInput();
    if (_disposed) return;
    // Saved with what is already known (an answerer knows the call key from
    // the ring), so a restart right after this write can still find the call.
    final initial = state();
    final record = ActivityCallRecord(
      owner: owner,
      sessionRoomId: sessionRoomId,
      dmRoomId: dmRoomId,
      startedAtMs: startedAtMs,
      deviceId: client.deviceID,
      callKey: initial.callKey,
      answered: initial.answered,
    );
    final id = record.id;
    _records[id] = record;
    // Live from this moment, before any await: a pass running meanwhile must
    // not take a call that is still going for one that is over.
    _live[id] = () {};
    await _persist(record);
    var handled = false;
    void onChange() {
      if (handled || _disposed) return;
      final now = state();
      final current = _records[id];
      if (current == null) return;
      final updated = current.copyWith(
        callKey: now.callKey,
        answered: now.answered ? true : null,
      );
      if (updated.callKey != current.callKey ||
          updated.answered != current.answered) {
        _records[id] = updated;
        unawaited(_persist(updated));
      }
      if (!now.over) return;
      handled = true;
      _endedAt[id] = _now();
      _live.remove(id)?.call();
      unawaited(_callEnded(updated, finishReason: now.finishReason));
    }

    if (_disposed) {
      _live.remove(id);
      return;
    }
    _live[id] = listen(onChange);
    onChange();
  }

  Future<void> _callEnded(
    ActivityCallRecord record, {
    required String? finishReason,
  }) async {
    if (!record.answered) {
      // Nobody answered: nothing was said, so there is nothing to copy.
      _records.remove(record.id);
      await _removeRecord(record.id, record.sessionRoomId);
    } else if (finishReason != null) {
      // A hang-up by either person, or the cap, finishes the activity for
      // both: each app asks for its own seat after its own copy. A drop
      // leaves it open with "Call again" (plan D1).
      await requestFinish(record.sessionRoomId, reason: finishReason);
      return;
    }
    _bump();
    await run();
  }

  /// "I'm done" in a session played by call, from any of its entry points.
  ///
  /// [liveCall] is this device's current call, if any. While it is a live
  /// call for [session], asking to finish ends it exactly as Hang up does,
  /// so both learners finish through the hang-up path with its reason; a
  /// stored "done" intent would wait for a call copy that cannot exist until
  /// the call ends, with nothing on screen. A call still ringing has no
  /// partner yet: it is hung up and this learner finishes as before.
  ///
  /// The same holds for a live call with Pangea Bot ([BotCallSession.active])
  /// for [session]: it is hung up as its Hang up button does. One still
  /// connecting ends as a drop (owed back, finishing nothing), so this
  /// learner then finishes as before.
  static Future<void> requestDone(
    Room session, {
    call_ui.CallSession? liveCall,
  }) async {
    final finisher = forClient(session.client);
    if (finisher == null) {
      throw StateError('No activity call finisher for this account');
    }
    if (liveCall != null &&
        liveCall.activityRoomId == session.id &&
        liveCall.room.client == session.client &&
        !liveCall.isOver &&
        (liveCall.stage == CallStage.connecting ||
            liveCall.stage == CallStage.connected)) {
      final answered = liveCall.hadPeer;
      liveCall.endCall();
      if (answered) return;
    }
    final bot = BotCallSession.active.value;
    if (bot != null &&
        bot.sessionRoomId == session.id &&
        bot.room.client == session.client &&
        !bot.isOver) {
      final talked = bot.connectedAt != null;
      unawaited(bot.hangUp());
      if (talked) return;
    }
    await finisher.requestFinish(session.id, reason: 'done');
  }

  /// This learner asked to finish [sessionRoomId] ("I'm done", or a deliberate
  /// hang-up). Never writes the seat: the finish request does that, through
  /// the bot, once every call's copy is confirmed.
  Future<void> requestFinish(
    String sessionRoomId, {
    required String reason,
  }) async {
    final owner = _owner;
    if (owner == null || _disposed) return;
    await _loadForInput();
    if (_disposed) return;
    final intent = ActivityFinishIntent(
      owner: owner,
      sessionRoomId: sessionRoomId,
      reason: reason,
      requestedAtMs: _now().millisecondsSinceEpoch,
    );
    if (_intents[intent.id] == null) {
      _intents[intent.id] = intent;
      await _saveIntent(intent);
    }
    _bump();
    // Not awaited: the copies wait on the DM, which can take minutes, and the
    // screen shows the saving state meanwhile.
    unawaited(run());
  }

  // ------------------------------------------------------------ bot calls

  /// Recordings handed over in this process, by record id, until posted.
  final Map<String, BotCallRecordingResult> _botWav = {};

  /// Bot calls of this process whose recorder has not reported yet.
  final Set<String> _botRecordingExpected = {};

  /// Bot calls whose recorder failed for good in this process: the
  /// "unavailable" copy is posted.
  final Set<String> _botRecorderFailed = {};

  /// When posting the recording was first tried, by record id: past the
  /// upload budget the "unavailable" copy is posted instead.
  final Map<String, DateTime> _botRecordingSince = {};

  /// Transaction ids prepared for their first send in THIS process. Only
  /// these are ever credited: one prepared by an earlier run may have been
  /// sent, and a resend must not be credited again (design section 6, K3).
  final Set<String> _preparedHere = {};

  /// Transaction ids credited in this process.
  final Set<String> _credited = {};

  void _dropBotMemory(String id) {
    _botWav.remove(id);
    _botRecordingExpected.remove(id);
    _botRecorderFailed.remove(id);
    _botRecordingSince.remove(id);
    _saidAwaitingRecorder.remove(id);
  }

  /// Starts a bot call's record once choreo granted [callId]: saved now, live
  /// until [botCallEnded]. Returns the record id, or null when signed out.
  Future<String?> beginBotCall({
    required String sessionRoomId,
    required String callId,
  }) async {
    final owner = _owner;
    if (owner == null || _disposed) return null;
    final startedAtMs = _now().millisecondsSinceEpoch;
    await _loadForInput();
    if (_disposed) return null;
    final record = ActivityCallRecord(
      owner: owner,
      sessionRoomId: sessionRoomId,
      // No DM; the call id stands in its place so the record id names this
      // call alone.
      dmRoomId: 'bot:$callId',
      startedAtMs: startedAtMs,
      deviceId: client.deviceID,
      callKey: callId,
      // Talked on by definition: the bot always answers.
      answered: true,
      bot: BotCallRecordState(callId: callId),
    );
    final id = record.id;
    _records[id] = record;
    _live[id] = () {};
    _botRecordingExpected.add(id);
    await _persist(record);
    return id;
  }

  /// Queues one turn or bot line of the call [recordId], in the order the
  /// controller hands them over, and sends it.
  Future<void> botCallItem(String recordId, BotCallItem item) async {
    final record = _records[recordId];
    final bot = record?.bot;
    if (record == null || bot == null || _disposed) return;
    final queued = switch (item) {
      BotCallTurn(:final turn, :final body, :final atMs) => BotCallQueued(
        kind: BotCallQueued.turn,
        n: turn,
        text: _clamp(body),
        at: atMs,
      ),
      BotCallLine(:final line, :final text, :final cut, :final atMs) =>
        BotCallQueued(
          kind: BotCallQueued.line,
          n: line,
          text: _clamp(text),
          cut: cut,
          at: atMs,
        ),
    };
    if (bot.items.any((i) => i.kind == queued.kind && i.n == queued.n)) {
      return;
    }
    final updated = record.copyWith(
      bot: bot.copyWith(items: [...bot.items, queued]),
    );
    _records[recordId] = updated;
    await _persist(updated);
    unawaited(run());
  }

  static String _clamp(String text) => BotCallController.capText(text);

  /// The call [recordId] is over. A hang-up, the cap or "I'm done" asks to
  /// finish (reasons `hangup`, `cap`, `done`); a drop does not.
  Future<void> botCallEnded(String recordId, BotCallEnd end) async {
    if (_disposed || !_records.containsKey(recordId)) return;
    _endedAt[recordId] = _now();
    _live.remove(recordId);
    final session = _records[recordId]!.sessionRoomId;
    final reason = switch (end) {
      BotCallEnd.hangUp => 'hangup',
      BotCallEnd.cap => 'cap',
      BotCallEnd.done => 'done',
      BotCallEnd.drop => null,
    };
    _bump();
    if (reason != null) {
      await requestFinish(session, reason: reason);
    } else {
      await run();
    }
  }

  /// The recorder of [recordId] stopped: [result] is the merged file, or null
  /// when the recorder failed for good (the "unavailable" copy is posted).
  /// [neverConnected]: the call never ran, so it has no recording (`none`).
  void botRecordingDone(
    String recordId,
    BotCallRecordingResult? result, {
    bool neverConnected = false,
  }) {
    if (_disposed || !_records.containsKey(recordId)) return;
    _botRecordingExpected.remove(recordId);
    if (neverConnected) {
      unawaited(_setRecording(recordId, BotCallRecordState.none));
    } else if (result == null) {
      _botRecorderFailed.add(recordId);
    } else {
      _botWav[recordId] = result;
    }
    unawaited(run());
  }

  /// Sends what the bot call [id] still owes the room, in order; stops at the
  /// first failure so nothing goes out ahead of an earlier turn.
  Future<void> _sendBot(String id) async {
    final failed = _lastCopyFailure[id];
    if (failed != null && _now().difference(failed) < copyRetryEvery) return;
    for (var i = 0; ; i++) {
      if (_disposed) return;
      final record = _records[id];
      final bot = record?.bot;
      if (record == null || bot == null) return;
      if (i >= bot.items.length) break;
      var item = bot.items[i];
      if (item.eventId != null) continue;
      final txn = bot.txnOf(item);
      if (!item.prepared) {
        var tokens = item.kind == BotCallQueued.turn
            ? await _tokensFor(item.text)
            : null;
        if (_disposed) return;
        if (tokens != null &&
            utf8.encode(jsonEncode(_turnContent(item.prepare(tokens)))).length >
                ActivityCallCopy.maxContentBytes) {
          // Too big for one event with its tokens: the words go without, and
          // with nothing sent there is nothing to credit.
          ErrorHandler.logError(
            e: StateError(
              'A bot call turn was sent without its tokens: too big',
            ),
            data: {},
            level: SentryLevel.warning,
          );
          tokens = null;
        }
        item = item.prepare(tokens);
        _preparedHere.add(txn);
        // Saved before the first send: a later run that finds it prepared
        // and unsent resends it without crediting.
        if (!await _putItem(id, i, item)) return;
      }
      final String eventId;
      try {
        eventId = await _send(
          record.sessionRoomId,
          item.kind == BotCallQueued.turn
              ? EventTypes.Message
              : botCallLineType,
          txn,
          item.kind == BotCallQueued.turn
              ? _turnContent(item)
              : _lineContent(bot.callId, item),
        );
      } catch (e, s) {
        _lastCopyFailure[id] = _now();
        ErrorHandler.logError(
          e: e,
          s: s,
          data: {'sessionRoomId': record.sessionRoomId},
          level: SentryLevel.warning,
        );
        return;
      }
      final durable = await _putItem(id, i, item.sent(eventId));
      // Credited once: only after the sent mark is on disk, only in the run
      // that prepared it, never twice in one run. A mark whose save failed is
      // credited once a later pass has saved it.
      final tokens = item.tokens;
      if (item.kind == BotCallQueued.turn &&
          tokens != null &&
          _preparedHere.contains(txn)) {
        final owed = (
          txn: txn,
          roomId: record.sessionRoomId,
          eventId: eventId,
          text: item.text,
          tokens: tokens,
        );
        if (durable) {
          await _payCredit(owed);
        } else {
          (_owedCredits[id] ??= []).add(owed);
        }
      }
      _bump();
    }
    _lastCopyFailure.remove(id);
    await _sendBotRecording(id);
  }

  /// Turns sent whose sent mark is not saved yet, by record id: credited once
  /// it is.
  final Map<String, List<_OwedCredit>> _owedCredits = {};

  Future<void> _payCredit(_OwedCredit owed) async {
    if (!_credited.add(owed.txn)) return;
    await _creditTurn(owed.roomId, owed.eventId, owed.text, owed.tokens);
  }

  /// Credits the turns whose sent mark has since been saved.
  Future<void> _payOwedCredits() async {
    for (final id in _owedCredits.keys.toList()) {
      if (_unsavedRecords.contains(id)) continue;
      for (final owed in _owedCredits.remove(id)!) {
        await _payCredit(owed);
      }
    }
  }

  /// Replaces item [index] of record [id] and saves it; false when the
  /// record is gone or the save failed.
  Future<bool> _putItem(String id, int index, BotCallQueued item) async {
    final record = _records[id];
    final bot = record?.bot;
    if (record == null || bot == null || index >= bot.items.length) {
      return false;
    }
    final items = [...bot.items]..[index] = item;
    final updated = record.copyWith(bot: bot.copyWith(items: items));
    _records[id] = updated;
    return _persist(updated);
  }

  /// The bot line carrier's event type (design section 3).
  static const botCallLineType = 'pangea.bot_call_line';

  Future<Map<String, dynamic>?> _tokensFor(String text) async {
    try {
      final tokens = await _tokenize(text);
      if (tokens == null) {
        Logs().w('A bot call turn could not be tokenised; sent without');
        return null;
      }
      return tokens.toJson();
    } catch (e, s) {
      // silent-ok: the turn is sent without tokens, as the design says.
      ErrorHandler.logError(e: e, s: s, data: {}, level: SentryLevel.warning);
      return null;
    }
  }

  static Map<String, Object?> _turnContent(BotCallQueued item) => {
    'msgtype': MessageTypes.Text,
    'body': item.text,
    MessageConstants.tokensSent: ?item.tokens,
  };

  static Map<String, Object?> _lineContent(String callId, BotCallQueued item) =>
      {
        'call_id': callId,
        'line': item.n,
        'text': item.text,
        if (item.cut) 'cut': true,
      };

  Future<void> _creditTurn(
    String roomId,
    String eventId,
    String text,
    Map<String, dynamic> tokensJson,
  ) async {
    final credit = _credit;
    if (credit == null) {
      ErrorHandler.logError(
        e: StateError('No analytics to credit a bot call turn to'),
        data: {},
        level: SentryLevel.warning,
      );
      return;
    }
    try {
      await credit(
        roomId: roomId,
        eventId: eventId,
        text: text,
        tokens: PangeaMessageTokens.fromJson(tokensJson),
      );
    } catch (e, s) {
      // Lost like a typed message's credit that fails; never retried, since
      // retrying is what could credit twice.
      ErrorHandler.logError(e: e, s: s, data: {'roomId': roomId});
    }
  }

  /// Posts the bot call's recording copy once its queue is sent: the merged
  /// file, else the "unavailable" copy; `none` when the app was stopped
  /// before the file existed or the copy was refused for good.
  Future<void> _sendBotRecording(String id) async {
    final record = _records[id];
    final bot = record?.bot;
    if (record == null ||
        bot == null ||
        bot.recording != BotCallRecordState.pending) {
      return;
    }
    final wav = _botWav[id];
    var unavailable = _botRecorderFailed.contains(id);
    if (wav == null && !unavailable && bot.recordingUrl == null) {
      // Still coming in this process: the call is live, or it ended and its
      // recorder has not handed the file over yet. The second is said, as
      // the save waits on it.
      if (_live.containsKey(id)) return;
      if (_botRecordingExpected.contains(id)) {
        // Once per call.
        if (_saidAwaitingRecorder.add(id)) {
          Logs().w(
            'Bot call recording in ${record.sessionRoomId}: not posted yet, '
            'the recorder has not handed it over',
          );
        }
        return;
      }
      Logs().w('A bot call recording was lost with the app; none is posted');
      await _setRecording(id, BotCallRecordState.none);
      return;
    }
    final since = _botRecordingSince[id] ??= _now();
    final budgetLeft = kCallAudioUploadSessionBudget - _now().difference(since);
    if (!unavailable && budgetLeft <= Duration.zero) {
      ErrorHandler.logError(
        e: StateError('A bot call recording could not be posted in time'),
        data: {},
        level: SentryLevel.warning,
      );
      unavailable = true;
      _botRecorderFailed.add(id);
    }
    var url = bot.recordingUrl;
    var size = bot.recordingSize;
    var mimetype = bot.recordingMimetype ?? kCallAudioWavMimetype;
    var durationMs = bot.recordingDurationMs;
    var recordingStart = bot.recordingStartMs;
    try {
      if (!unavailable && url == null && wav != null) {
        final uploading = Stopwatch()..start();
        Logs().w(
          'Bot call recording in ${record.sessionRoomId}: upload of '
          '${wav.wav.length} bytes started',
        );
        final landed = await raceBounded<Uri>(
          _upload(wav.wav, mimetype: wav.mimetype),
          // Never past the upload budget.
          deadline: _shorter(
            callAudioUploadAttemptBound(wav.wav.length),
            budgetLeft,
          ),
          step: 'upload',
        );
        Logs().w(
          'Bot call recording in ${record.sessionRoomId}: uploaded '
          '${wav.wav.length} bytes in ${uploading.elapsedMilliseconds} ms',
        );
        url = landed.toString();
        size = wav.wav.length;
        mimetype = wav.mimetype;
        durationMs = wav.durationMs;
        recordingStart = wav.startMs;
        final current = _records[id];
        if (current?.bot == null) return;
        final updated = current!.copyWith(
          bot: current.bot!.copyWith(
            recordingUrl: url,
            recordingSize: size,
            recordingMimetype: mimetype,
            recordingDurationMs: durationMs,
            recordingStartMs: recordingStart,
          ),
        );
        _records[id] = updated;
        await _persist(updated);
      }
      final eventId = await _send(
        record.sessionRoomId,
        EventTypes.Message,
        bot.recordingTxn,
        _recordingContent(
          callId: bot.callId,
          startedAtMs: record.startedAtMs,
          url: unavailable ? null : url,
          size: size,
          mimetype: mimetype,
          durationMs: durationMs,
          segments: unavailable || url == null
              ? const []
              : _botSegments(
                  (_records[id]?.bot ?? bot).items,
                  recordingStart,
                  learner: record.owner,
                  bot: _botUserId(),
                ),
        ),
      );
      // The call's card in the session, as a friend call's, right after the
      // copy it stands for (so the card never opens before its copy is
      // there); its key is the call id. One fixed transaction id: a retry
      // after a refused card resends both, collapsed by the server.
      try {
        await _send(
          record.sessionRoomId,
          PangeaEventTypes.call,
          '${bot.recordingTxn}.card',
          _callCardContent(bot.callId, durationMs ?? 0),
        );
      } catch (e, s) {
        // The copy is in and stays visible without its card.
        ErrorHandler.logError(e: e, s: s, data: {}, level: SentryLevel.warning);
      }
      _botWav.remove(id);
      await _setRecording(id, eventId);
    } catch (e, s) {
      final refused = _refusedForGood(e);
      ErrorHandler.logError(
        e: e,
        s: s,
        data: {'sessionRoomId': record.sessionRoomId, 'refused': refused},
        level: SentryLevel.warning,
      );
      if (refused && unavailable) {
        // Even the "unavailable" copy is refused: nothing more to try.
        await _setRecording(id, BotCallRecordState.none);
      } else if (refused) {
        _botRecorderFailed.add(id);
        unawaited(run());
      } else {
        _lastCopyFailure[id] = _now();
      }
    }
  }

  static Duration _shorter(Duration a, Duration b) => a < b ? a : b;

  Future<void> _setRecording(String id, String value) async {
    final record = _records[id];
    final bot = record?.bot;
    if (record == null || bot == null) return;
    final updated = record.copyWith(bot: bot.copyWith(recording: value));
    _records[id] = updated;
    _botRecordingSince.remove(id);
    // The bot call's last send is settled, its turns credited as they went:
    // this pass ends with the upload, as a friend call's copy does. Settled
    // once, so once per call; a call with no turn has nothing to upload.
    if (bot.items.any((i) => i.kind == BotCallQueued.turn)) _uploadDue = true;
    await _persist(updated);
    _bump();
    unawaited(run());
  }

  /// A refusal the server will repeat: a 4xx other than rate limiting.
  static bool _refusedForGood(Object e) {
    if (e is! MatrixException) return false;
    final status = e.response?.statusCode;
    return status != null && status >= 400 && status < 500 && status != 429;
  }

  /// The call's turns and lines, in order, each at its place in the
  /// recording and named by its speaker, for the copy's playback view. Read
  /// by nothing that counts words: the outcome `spoken_in_turns` says the
  /// words were carried by their own messages. Lines with no time (or a
  /// recording with no start) are left out; trimmed from the end if the
  /// event would grow too big.
  static List<Map<String, Object?>> _botSegments(
    List<BotCallQueued> items,
    int? recordingStart, {
    required String learner,
    required String bot,
  }) {
    if (recordingStart == null) return const [];
    final segments = [
      for (final item in items)
        if (item.at != null && item.text.trim().isNotEmpty)
          {
            'text': item.text.trim(),
            'at_ms': max(0, item.at! - recordingStart),
            'speaker': item.kind == BotCallQueued.turn ? learner : bot,
          },
    ];
    while (segments.isNotEmpty &&
        utf8.encode(jsonEncode(segments)).length >
            ActivityCallCopy.maxContentBytes - 2000) {
      segments.removeLast();
    }
    return segments;
  }

  /// A bot call's copy (design section 3): both voices in one file, straight
  /// to the session room, no DM ids, outcome `spoken_in_turns`, no
  /// `user_stt`; [segments] for its playback view only.
  static Map<String, Object?> _recordingContent({
    required String callId,
    required int startedAtMs,
    required String? url,
    required int? size,
    required String mimetype,
    required int? durationMs,
    List<Map<String, Object?>> segments = const [],
  }) => {
    'msgtype': url != null ? MessageTypes.Audio : MessageTypes.Text,
    'body': url != null ? 'Call recording' : 'Call recording unavailable',
    if (url != null) ...{
      'url': url,
      'info': {'mimetype': mimetype, 'size': ?size, 'duration': ?durationMs},
      'org.matrix.msc1767.audio': {'duration': ?durationMs},
    },
    ActivityCallCopy.marker: {
      'call_key': callId,
      'started_at_ms': startedAtMs,
      'segments': segments,
      'outcome': ActivityCallCopy.spokenInTurns,
    },
  };

  /// Tokenises through [TokensRepo] with this learner's languages, as a typed
  /// message is.
  static Future<PangeaMessageTokens?> _tokenizeWithRepo(String text) async {
    final user = MatrixState.pangeaController.userController;
    final l1 = user.userL1?.langCode;
    final l2 = user.userL2?.langCode;
    if (l1 == null || l2 == null) return null;
    final async.Result<TokensResponseModel> res = await TokensRepo.instance
        .get(TokensRequestModel(fullText: text, senderL1: l1, senderL2: l2))
        .timeout(
          const Duration(seconds: 10),
          onTimeout: () => async.Result.error('Token request timed out'),
        );
    if (res.isError || res.asValue == null) return null;
    final value = res.asValue!.value;
    return PangeaMessageTokens(
      tokens: value.tokens,
      detections: value.detections,
    );
  }

  /// The production credit for [service]: the words the learner spoke in
  /// their L2 on the call, credited as call speech (`pvc`) exactly as a
  /// friend call's transcript is (`call_transcript_sink.dart`), added once.
  static BotTurnCredit creditTo(AnalyticsDataService service) =>
      ({
        required String roomId,
        required String eventId,
        required String text,
        required PangeaMessageTokens tokens,
      }) async {
        final representation = PangeaRepresentation(
          langCode:
              tokens.detections?.firstOrNull?.langCode ??
              LanguageKeys.unknownLanguage,
          text: text,
          originalSent: true,
          originalWritten: false,
        );
        if (!representation.langCodeMatchesL2) return;
        final uses = SpeechToTextResponseModel.spokenUses(
          tokens.tokens,
          ConstructUseMetaData(
            roomId: roomId,
            timeStamp: DateTime.now(),
            eventId: eventId,
          ),
          ConstructUseTypeEnum.pvc,
        );
        await service.updateService.addAnalytics(
          eventId,
          uses,
          representation.langCode.split('-').first,
        );
      };

  // ------------------------------------------------------------ the work

  /// One pass over everything held. Serialised: a call while one is running
  /// asks for exactly one more pass afterwards.
  Future<void> run() {
    if (_disposed) return Future.value();
    if (_running != null) {
      _runAgain = true;
      return _running!;
    }
    return _running = () async {
      try {
        do {
          _runAgain = false;
          await _pass();
        } while (_runAgain && !_disposed);
      } finally {
        _running = null;
      }
    }();
  }

  bool _saidNotReady = false;

  /// Bot calls whose wait for their recorder was already logged.
  final Set<String> _saidAwaitingRecorder = {};

  Future<void> _pass() async {
    try {
      await _load();
    } catch (e, s) {
      // Tried again on the next pass.
      ErrorHandler.logError(e: e, s: s, data: {});
      return;
    }
    if (_disposed) return;
    if (!await _ready()) {
      // Not signed in or not synced yet: nothing can be sent, and a save
      // waiting on this pass would otherwise end with no trace. Said once
      // per stretch of not being ready.
      if (!_saidNotReady && (_records.isNotEmpty || _intents.isNotEmpty)) {
        _saidNotReady = true;
        Logs().w('Activity call pass skipped: the account is not ready');
      }
      return;
    }
    _saidNotReady = false;
    // Sync keeps the token fresh, and sync is paused in the background. A
    // call that ended there found the token expired, so every send below was
    // refused until the app was reopened.
    try {
      await _freshToken();
    } catch (e, s) {
      // The server refused the session: nothing below can be sent.
      ErrorHandler.logError(e: e, s: s, data: {});
      return;
    }
    await _retryUnsaved();
    await _payOwedCredits();
    // A call that ended without the other person ever joining, including one
    // whose app was stopped while it rang: nothing was said, nothing to copy.
    // A record the app was stopped on before it noted the answer is checked
    // against the DM first: an answered call leaves this device's transcript
    // half there, an unanswered one never does.
    for (final record in _records.values.toList()) {
      if (record.answered || _live.containsKey(record.id)) continue;
      final answered = await _answeredByDm(record);
      if (answered == true) {
        final updated = record.copyWith(answered: true);
        _records[record.id] = updated;
        await _persist(updated);
        _bump();
        continue;
      }
      // Not readable: kept, and asked about again on a later pass.
      if (answered == null) continue;
      // Absence of the half is weak evidence while its outbox may still
      // replay it, so the record is kept as long as a recording is; it does
      // not hold up finishing meanwhile (see [_maybeRequestFinish]).
      if (_now().millisecondsSinceEpoch - record.startedAtMs <
          unansweredKeptFor.inMilliseconds) {
        continue;
      }
      _records.remove(record.id);
      await _removeRecord(record.id, record.sessionRoomId);
      _bump();
    }
    final sessions = {
      for (final r in _records.values) r.sessionRoomId,
      for (final i in _intents.values) i.sessionRoomId,
    };
    for (final session in sessions) {
      if (_disposed) return;
      if (_sessionGone(session)) {
        Logs().i('Left an activity session; dropping its call records');
        await _forget(session);
        continue;
      }
      for (final record in _recordsOf(session).toList()) {
        if (record.settled) continue;
        // A bot call sends its turns and lines as they come, live or not.
        if (record.bot != null) {
          await _sendBot(record.id);
          continue;
        }
        // Only an answered call is copied; one still being checked against
        // the DM waits.
        if (!record.answered || _live.containsKey(record.id)) continue;
        await _copy(record);
      }
      if (_seatFinished(session)) {
        // Finished (here or on another device): what is copied is let go;
        // a call still waiting for its halves keeps its record until copied,
        // and one waiting for its merged copy until that is settled.
        await _forget(session, keepUncopied: true);
        continue;
      }
      await _maybeRequestFinish(session);
    }
    // Only after every session's finish: the merged copies wait on a DM read
    // for a merge that may not exist yet, so none of them may hold up a
    // finish, of this session or another.
    for (final record in _records.values.toList()) {
      if (_disposed) return;
      if (!_mergedPending(record)) continue;
      await _copyMerged(record);
      // Settled on a finished seat: nothing more is kept for it.
      final settled = _records[record.id];
      if (settled != null &&
          !_mergedPending(settled) &&
          _seatFinished(settled.sessionRoomId)) {
        await _forget(settled.sessionRoomId, keepUncopied: true);
      }
    }
    await _uploadAnalyticsOnce();
  }

  /// Uploads the learner's analytics once a call's copy has landed, so the
  /// teacher sees the call when it happens rather than after the learner next
  /// has the app open for the periodic upload. Once per copy: the copy is
  /// sent once. Never fails or holds up the ending: a failed upload is
  /// logged and left to the normal schedule, and a slow one is waited on for
  /// at most [analyticsUploadWait].
  Future<void> _uploadAnalyticsOnce() async {
    final upload = _uploadAnalytics;
    if (!_uploadDue || upload == null || _disposed) return;
    _uploadDue = false;
    try {
      await upload().timeout(analyticsUploadWait);
    } catch (e, s) {
      ErrorHandler.logError(e: e, s: s, data: {}, level: SentryLevel.warning);
    }
  }

  /// Whether this device's own transcript half for [record]'s call is in the
  /// DM: proof the call was answered. False when the DM was read without it
  /// (or the call never learned its key, so it posted nothing), null when the
  /// DM could not be read.
  Future<bool?> _answeredByDm(ActivityCallRecord record) async {
    final key = record.callKey;
    if (key == null) return false;
    if (record.owner != _owner) return null;
    try {
      return await findOwnCallHalf(
            fetch: _fetch,
            roomId: record.dmRoomId,
            callKey: key,
            relType: CallTranscriptContent.relType,
            senderId: record.owner,
            deviceId: record.deviceId,
          ) !=
          null;
    } catch (e, s) {
      // silent-ok: the DM could not be read; the record is kept for later.
      Logs().w('Could not read the DM for an unanswered call record', e, s);
      return null;
    }
  }

  Future<void> _copy(ActivityCallRecord record) async {
    final now = _now();
    final failed = _lastCopyFailure[record.id];
    if (failed != null && now.difference(failed) < copyRetryEvery) return;
    final owner = record.owner;
    final key = record.callKey;
    final age = now.millisecondsSinceEpoch - record.startedAtMs;
    final audioExpired = age > PendingCallAudio.ttl.inMilliseconds;
    final transcriptExpired = age > transcriptGivenUpAfter.inMilliseconds;
    // The device the call ran on, as recorded: absent stays absent, which the
    // own-half rule treats as its own identity.
    final deviceId = record.deviceId;
    MatrixEvent? transcript;
    MatrixEvent? audio;
    if (key != null) {
      try {
        transcript = await findOwnCallHalf(
          fetch: _fetch,
          roomId: record.dmRoomId,
          callKey: key,
          relType: CallTranscriptContent.relType,
          senderId: owner,
          deviceId: deviceId,
        );
        audio = await findOwnCallHalf(
          fetch: _fetch,
          roomId: record.dmRoomId,
          callKey: key,
          relType: CallAudioContent.relType,
          senderId: owner,
          deviceId: deviceId,
        );
      } catch (e, s) {
        // silent-ok: the DM could not be read; tried again after the back-off.
        Logs().w('Could not read the DM for an activity call copy', e, s);
        _lastCopyFailure[record.id] = _now();
        return;
      }
      if (!ActivityCallCopy.ready(
        transcript: transcript?.content,
        audio: audio?.content,
        audioExpired: audioExpired,
        transcriptExpired: transcriptExpired,
      )) {
        return;
      }
    } else {
      // A call that ended without ever learning its key posted nothing to the
      // DM, so there is nothing to wait for: the copy says so.
      ErrorHandler.logError(
        e: StateError('An activity call ended without a call key'),
        data: {},
        level: SentryLevel.warning,
      );
    }
    final content = ActivityCallCopy.build(
      callKey: key ?? '',
      startedAtMs: record.startedAtMs,
      transcript: transcript?.content,
      transcriptEventId: transcript?.eventId,
      audio: audio?.content,
      audioEventId: audio?.eventId,
      deviceId: deviceId,
    );
    if (transcript == null || (audio == null && audioExpired)) {
      ErrorHandler.logError(
        e: StateError('An activity call copy was made without all its halves'),
        data: {'transcript': transcript != null, 'audio': audio != null},
        level: SentryLevel.warning,
      );
    }
    if (_disposed) return;
    try {
      final eventId = await _send(
        record.sessionRoomId,
        EventTypes.Message,
        _txn('copy', record.id),
        content,
      );
      final card = _sessionCard(record, key, audio?.content);
      if (card != null) {
        await _send(
          record.sessionRoomId,
          PangeaEventTypes.call,
          _txn('card', record.id),
          card,
        );
      }
      _lastCopyFailure.remove(record.id);
      final updated = record.copyWith(copyEventId: eventId);
      _records[record.id] = updated;
      _uploadDue = true;
      await _persist(updated);
      _bump();
    } catch (e, s) {
      _lastCopyFailure[record.id] = _now();
      ErrorHandler.logError(
        e: e,
        s: s,
        data: {'sessionRoomId': record.sessionRoomId},
        level: SentryLevel.warning,
      );
    }
  }

  /// The card a friend call shows in its activity session: the DM card's own
  /// content (an answered voice call, its length, its key), without the
  /// activity tag, so the rule that hides an activity call's card in the DM
  /// does not hide it here, and answered, so it is never a missed call.
  ///
  /// Written by one of the two seated learners only, the first by user id,
  /// because the card's duplicate rule can only collapse two cards whose
  /// writers it can vouch for, which a session room (bot and teachers in it)
  /// does not allow. Null when this learner does not write it, or the call
  /// has no key (then the copies stay as they are).
  Map<String, Object?>? _sessionCard(
    ActivityCallRecord record,
    String? key,
    Map<String, dynamic>? audio,
  ) {
    if (key == null) return null;
    final learners =
        client
            .getRoomById(record.sessionRoomId)
            ?.assignedRoles
            ?.values
            .map((r) => r.userId)
            .where((id) => id != _botUserId())
            .toSet()
            .toList() ??
        [];
    learners.sort();
    // Left to the other learner only when both seats are known, this one
    // among them; any partial picture writes it (worst case, two cards).
    if (learners.length == 2 &&
        learners.contains(record.owner) &&
        learners.first != record.owner) {
      return null;
    }
    final recording = audio == null ? null : CallAudioContent.fromJson(audio);
    return _callCardContent(key, recording?.durationMs ?? 0);
  }

  /// A session call card's content: the DM card's own fields for an answered
  /// voice call of [ms] with [key], without the activity tag.
  static Map<String, Object?> _callCardContent(String key, int ms) {
    final seconds = ms ~/ 1000;
    return {
      'msgtype': PangeaEventTypes.call,
      'body':
          'Voice call (${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')})',
      'duration_ms': ms,
      'video': false,
      'answered': true,
      'declined': false,
      CallRecord.callKeyField: key,
    };
  }

  /// Credits the learner, once per call, with listening equal to the time
  /// their partner spoke on a friend call, read from the partner's own call
  /// copy arriving in the session room (its marker's `spoken_ms`), and marks
  /// the record heard, saved with it so a restart does not wait again.
  /// Speaking is not touched: it stays the call's connected time.
  void _hearPartners(SyncUpdate update) {
    final join = update.rooms?.join;
    if (_disposed || join == null || join.isEmpty) return;
    for (final record in _records.values.toList()) {
      final key = record.callKey;
      if (record.bot != null || key == null || record.partnerHeard) continue;
      final events = join[record.sessionRoomId]?.timeline?.events;
      if (events == null) continue;
      for (final event in events) {
        if (event.type != EventTypes.Message ||
            event.senderId == record.owner) {
          continue;
        }
        final marker = event.content[ActivityCallCopy.marker];
        if (marker is! Map ||
            marker['call_key'] != key ||
            ActivityCallCopy.isMergedCopy(event.content)) {
          continue;
        }
        // The partner's copy is in, said or not: nothing more to wait for.
        final heard = record.copyWith(partnerHeard: true);
        _records[record.id] = heard;
        unawaited(_persist(heard));
        final spokenMs = ActivityCallCopy.spokenMsOf(event.content);
        if (spokenMs != null && spokenMs > 0) {
          DosageAudioSignals.recordPlayback(
            category: DosageListeningCategory.callRecording,
            roomId: record.sessionRoomId,
            elapsed: Duration(milliseconds: spokenMs),
            userId: client.userID,
            accessToken: client.accessToken,
            playbackId: DosageSignalIdentity.uuidV4From(event.eventId),
          );
          // The teacher sees the listening when it happens, as the copy's
          // own figures: the pass this sync starts (the record is heard, so
          // it no longer waits only for the partner) ends with the upload.
          _uploadDue = true;
        }
        break;
      }
    }
  }

  /// Whether [record] is a friend call still waiting for the partner's copy,
  /// which credits its listening ([_hearPartners]): kept no longer than
  /// [mergedCopyGivenUpAfter] after the call, the most a call's record is kept
  /// for its merged copy.
  bool _partnerPending(ActivityCallRecord record) =>
      record.bot == null &&
      record.answered &&
      record.callKey != null &&
      !record.partnerHeard &&
      _now().millisecondsSinceEpoch - record.startedAtMs <
          mergedCopyGivenUpAfter.inMilliseconds;

  /// Whether [record] is held only for the partner's copy: everything it owes
  /// the session is confirmed, so no pass has anything to do for it.
  bool _awaitsOnlyPartner(ActivityCallRecord record) =>
      record.settled &&
      !_live.containsKey(record.id) &&
      !_mergedPending(record) &&
      _partnerPending(record);

  /// Whether [record]'s call is copied and its merged copy not yet settled.
  bool _mergedPending(ActivityCallRecord record) =>
      record.bot == null &&
      record.copyEventId != null &&
      record.callKey != null &&
      record.mergedCopy == null &&
      !_live.containsKey(record.id);

  /// Posts the call's merged full-call copy to the session once the DM holds
  /// its merge, if this learner's account made that merge: one copy per
  /// call, never held up by or holding up finishing. The merge shown is the
  /// complete one with the smallest event id, the readers' own tie rule. No
  /// merge within [mergedCopyGivenUpAfter] posts nothing.
  Future<void> _copyMerged(ActivityCallRecord record) async {
    final now = _now();
    final last = _lastMergedCheck[record.id];
    if (last != null && now.difference(last) < mergedCheckEvery) return;
    _lastMergedCheck[record.id] = now;
    if (now.millisecondsSinceEpoch - record.startedAtMs >
        mergedCopyGivenUpAfter.inMilliseconds) {
      await _settleMerged(record, ActivityCallRecord.mergedCopyNone);
      return;
    }
    final key = record.callKey!;
    CallAudioMergedRecording? merge;
    try {
      final found = await raceBounded(
        fetchCallAudioMerged(
          fetch: _fetch,
          roomId: record.dmRoomId,
          callKey: key,
        ),
        deadline: mergedLookupWait,
        step: 'merged lookup',
      );
      for (final m in found) {
        if (m.content.complete != true) continue;
        if (merge == null || m.eventId.compareTo(merge.eventId) < 0) {
          merge = m;
        }
      }
    } catch (e, s) {
      // silent-ok: the DM could not be read; read again on a later pass.
      Logs().w('Could not read the DM for a call\'s merged recording', e, s);
      return;
    }
    if (merge == null) return;
    if (merge.senderId != record.owner) {
      // The other learner's device made the merge; their app posts it.
      await _settleMerged(record, ActivityCallRecord.mergedCopyNone);
      return;
    }
    if (_disposed) return;
    try {
      final eventId = await _send(
        record.sessionRoomId,
        EventTypes.Message,
        _txn('merged', record.id),
        ActivityCallCopy.buildMerged(
          callKey: key,
          startedAtMs: record.startedAtMs,
          mergedEventId: merge.eventId,
          merged: merge.content,
        ),
      );
      await _settleMerged(record, eventId);
    } catch (e, s) {
      ErrorHandler.logError(
        e: e,
        s: s,
        data: {'sessionRoomId': record.sessionRoomId},
        level: SentryLevel.warning,
      );
    }
  }

  Future<void> _settleMerged(ActivityCallRecord record, String value) async {
    final updated = (_records[record.id] ?? record).copyWith(mergedCopy: value);
    _records[record.id] = updated;
    _lastMergedCheck.remove(record.id);
    await _persist(updated);
    _bump();
  }

  Future<void> _maybeRequestFinish(String session) async {
    final intent = _intentOf(session);
    if (intent == null) return;
    // Only once every call of the session has its copy in the room, so the bot
    // has this learner's speech before it finishes the seat.
    // A record never noted as answered is not waited on: it is most likely a
    // call nobody answered, and its copy still follows if the DM shows
    // otherwise.
    // A call still going is waited on too: it may yet be answered and talked
    // on, and its copy belongs before the finish.
    if (_recordsOf(
      session,
    ).any((r) => _live.containsKey(r.id) || (r.answered && !r.settled))) {
      return;
    }
    final now = _now().millisecondsSinceEpoch;
    final sent = intent.sentAtMs;
    if (sent != null && now - sent < resendAfter.inMilliseconds) return;
    try {
      await _send(session, finishRequestType, _txn('finish', '$session|$now'), {
        'reason': intent.reason,
      });
      final updated = intent.sentAt(now);
      _intents[intent.id] = updated;
      await _saveIntent(updated);
    } catch (e, s) {
      ErrorHandler.logError(
        e: e,
        s: s,
        data: {'sessionRoomId': session},
        level: SentryLevel.warning,
      );
    }
  }

  Future<void> _forget(String session, {bool keepUncopied = false}) async {
    for (final record in _recordsOf(session).toList()) {
      if (_live.containsKey(record.id)) continue;
      if (keepUncopied &&
          (!record.settled ||
              _mergedPending(record) ||
              _partnerPending(record))) {
        continue;
      }
      _records.remove(record.id);
      _lastCopyFailure.remove(record.id);
      _lastMergedCheck.remove(record.id);
      _dropBotMemory(record.id);
      _endedAt.remove(record.id);
      await _removeRecord(record.id, session);
    }
    final intent = _intentOf(session);
    if (intent != null) {
      _intents.remove(intent.id);
      await _removeIntent(intent.id, session);
    }
    _bump();
  }

  /// Saves [record]; false (logged, written again next pass) when the write
  /// failed.
  ///
  /// Writes of one record run one after another and each writes the record
  /// as it is in memory when its turn comes, so a slower earlier write can
  /// never land last with an older queue; a record let go meanwhile is not
  /// written back.
  Future<bool> _persist(ActivityCallRecord record) =>
      _serialised(record.id, () async {
        final latest = _records[record.id];
        if (latest == null) return true;
        if (await _guard(() => store.putRecord(latest), latest.sessionRoomId)) {
          _unsavedRecords.remove(record.id);
          return true;
        }
        _unsavedRecords.add(record.id);
        return false;
      });

  final Map<String, Future<void>> _recordWrites = {};

  Future<T> _serialised<T>(String id, Future<T> Function() write) {
    final result = (_recordWrites[id] ?? Future<void>.value()).then(
      (_) => write(),
    );
    final tail = _recordWrites[id] = result.then<void>((_) {}, onError: (_) {});
    unawaited(
      tail.then((_) {
        if (identical(_recordWrites[id], tail)) _recordWrites.remove(id);
      }),
    );
    return result;
  }

  Future<void> _saveIntent(ActivityFinishIntent intent) async {
    if (await _guard(() => store.putIntent(intent), intent.sessionRoomId)) {
      _unsavedIntents.remove(intent.id);
    } else {
      _unsavedIntents.add(intent.id);
    }
  }

  Future<void> _removeRecord(String id, String session) async {
    _endedAt.remove(id);
    // Behind any write of this record still running, so it cannot come back.
    await _serialised(id, () async {
      if (await _guard(() => store.removeRecord(id), session)) {
        _unremovedRecords.remove(id);
      } else {
        _unremovedRecords.add(id);
      }
    });
  }

  Future<void> _removeIntent(String id, String session) async {
    if (await _guard(() => store.removeIntent(id), session)) {
      _unremovedIntents.remove(id);
    } else {
      _unremovedIntents.add(id);
    }
  }

  Future<void> _retryUnsaved() async {
    for (final id in _unremovedRecords.toList()) {
      if (!_records.containsKey(id)) await _removeRecord(id, '');
    }
    for (final id in _unremovedIntents.toList()) {
      if (!_intents.containsKey(id)) await _removeIntent(id, '');
    }
    for (final id in _unsavedRecords.toList()) {
      final record = _records[id];
      if (record == null) {
        _unsavedRecords.remove(id);
      } else {
        await _persist(record);
      }
    }
    for (final id in _unsavedIntents.toList()) {
      final intent = _intents[id];
      if (intent == null) {
        _unsavedIntents.remove(id);
      } else {
        await _saveIntent(intent);
      }
    }
  }

  /// Runs a store write; false (logged) when it failed.
  Future<bool> _guard(Future<void> Function() write, String session) async {
    try {
      await write();
      return true;
    } catch (e, s) {
      // Kept in memory and written again on the next pass.
      ErrorHandler.logError(e: e, s: s, data: {'sessionRoomId': session});
      return false;
    }
  }

  /// A transaction id safe in a URL path, the same for every retry of one
  /// copy so the homeserver collapses a resend.
  static String _txn(String kind, String id) =>
      'pangea.activity_call.$kind.${base64Url.encode(utf8.encode(id)).replaceAll('=', '')}';
}

/// A sent bot-call turn not credited yet.
typedef _OwedCredit = ({
  String txn,
  String roomId,
  String eventId,
  String text,
  Map<String, dynamic> tokens,
});
