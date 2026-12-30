import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'package:fluffychat/pangea/common/utils/error_handler.dart';

/// One call played for an activity session, from the moment it was placed or
/// answered until this learner's seat in that session is finished.
///
/// Saved durably at call start (caller) and at answer (answerer), so a call
/// whose copy could not be made yet is retried after a kill or a restart
/// rather than lost (activities-by-call plan, section 6, "Activity call
/// record").
class ActivityCallRecord {
  /// The account this record belongs to.
  final String owner;
  final String sessionRoomId;
  final String dmRoomId;

  /// When the call was placed or answered, on this device's clock.
  final int startedAtMs;

  /// The device the call ran on, whose own halves the copy is made from.
  final String? deviceId;

  /// The call's shared key (the caller's membership event id), once known.
  final String? callKey;

  /// Whether the other person ever joined. A record that never got this is a
  /// call nobody answered, and is deleted when the call ends.
  final bool answered;

  /// The session room event id of this call's copy, once the server confirmed
  /// it (contract section 3).
  final String? copyEventId;

  /// Set for a call with the bot (Phase 3 design, section 4): no DM, so the
  /// copy step is sending its queue of turns and bot lines plus the recording.
  final BotCallRecordState? bot;

  /// The session room event id of the call's merged full-call copy, once
  /// posted; [mergedCopyNone] when this learner posts none (the other
  /// learner's device made the merge, or none came in time).
  final String? mergedCopy;

  static const mergedCopyNone = 'none';

  /// Whether the partner's own copy of this friend call has reached the
  /// session, crediting its listening. Absent on an older record: not heard.
  final bool partnerHeard;

  const ActivityCallRecord({
    required this.owner,
    required this.sessionRoomId,
    required this.dmRoomId,
    required this.startedAtMs,
    this.deviceId,
    this.callKey,
    this.answered = false,
    this.copyEventId,
    this.bot,
    this.mergedCopy,
    this.partnerHeard = false,
  });

  /// Whether everything this call owes the session room is confirmed there:
  /// the copy for a call in a DM; for a bot call every queued event and the
  /// recording field no longer `pending`.
  bool get settled => bot?.settled ?? copyEventId != null;

  /// One record per call: a learner is on one call at a time, so the DM and
  /// the moment it started name it.
  String get id => '$owner|$sessionRoomId|$dmRoomId|$startedAtMs';

  ActivityCallRecord copyWith({
    String? callKey,
    bool? answered,
    String? copyEventId,
    BotCallRecordState? bot,
    String? mergedCopy,
    bool? partnerHeard,
  }) => ActivityCallRecord(
    owner: owner,
    sessionRoomId: sessionRoomId,
    dmRoomId: dmRoomId,
    startedAtMs: startedAtMs,
    deviceId: deviceId,
    callKey: callKey ?? this.callKey,
    answered: answered ?? this.answered,
    copyEventId: copyEventId ?? this.copyEventId,
    bot: bot ?? this.bot,
    mergedCopy: mergedCopy ?? this.mergedCopy,
    partnerHeard: partnerHeard ?? this.partnerHeard,
  );

  Map<String, dynamic> toJson() => {
    'owner': owner,
    'session_room_id': sessionRoomId,
    'dm_room_id': dmRoomId,
    'started_at_ms': startedAtMs,
    'device_id': ?deviceId,
    'call_key': ?callKey,
    'answered': answered,
    'copy_event_id': ?copyEventId,
    'bot': ?bot?.toJson(),
    'merged_copy': ?mergedCopy,
    if (partnerHeard) 'partner_heard': true,
  };

  static ActivityCallRecord? fromJson(Object? json) {
    if (json is! Map) return null;
    final owner = json['owner'];
    final session = json['session_room_id'];
    final dm = json['dm_room_id'];
    final startedAt = json['started_at_ms'];
    if (owner is! String ||
        session is! String ||
        dm is! String ||
        startedAt is! int) {
      return null;
    }
    final callKey = json['call_key'];
    final copy = json['copy_event_id'];
    final device = json['device_id'];
    final merged = json['merged_copy'];
    final botJson = json['bot'];
    final bot = botJson == null ? null : BotCallRecordState.fromJson(botJson);
    // A bot record whose bot part cannot be read is unreadable as a whole:
    // read as a DM call it would wait for a copy that never comes.
    if (botJson != null && bot == null) return null;
    return ActivityCallRecord(
      owner: owner,
      sessionRoomId: session,
      dmRoomId: dm,
      startedAtMs: startedAt,
      deviceId: device is String && device.isNotEmpty ? device : null,
      callKey: callKey is String && callKey.isNotEmpty ? callKey : null,
      answered: json['answered'] == true,
      copyEventId: copy is String && copy.isNotEmpty ? copy : null,
      bot: bot,
      mergedCopy: merged is String && merged.isNotEmpty ? merged : null,
      partnerHeard: json['partner_heard'] == true,
    );
  }
}

/// One event a bot call owes the session room: a learner turn
/// (`m.room.message`) or a bot line carrier (`pangea.bot_call_line`), in
/// conversation order (Phase 3 design, section 3).
class BotCallQueued {
  static const turn = 'turn';
  static const line = 'line';

  /// [turn] or [line].
  final String kind;

  /// The turn or line number; line 0 is the opener.
  final int n;
  final String text;

  /// A bot line the learner talked over or that the close cut short.
  final bool cut;

  /// The turn's `tokens_sent`, once tokenised; null for a line, or a turn
  /// whose tokenising failed (sent without).
  final Map<String, dynamic>? tokens;

  /// Prepared (tokenised or given up on) and about to be sent for the first
  /// time. Saved before the first send, so a later run that finds it set and
  /// no [eventId] knows this is a resend and never credits it.
  final bool prepared;

  /// The session room event id, once the server confirmed the send.
  final String? eventId;

  /// When it began being said, on the call recording's clock, or null.
  final int? at;

  const BotCallQueued({
    required this.kind,
    required this.n,
    required this.text,
    this.cut = false,
    this.tokens,
    this.prepared = false,
    this.eventId,
    this.at,
  });

  BotCallQueued prepare(Map<String, dynamic>? tokens) => BotCallQueued(
    kind: kind,
    n: n,
    text: text,
    cut: cut,
    tokens: tokens,
    prepared: true,
    eventId: eventId,
    at: at,
  );

  BotCallQueued sent(String eventId) => BotCallQueued(
    kind: kind,
    n: n,
    text: text,
    cut: cut,
    tokens: tokens,
    prepared: true,
    eventId: eventId,
    at: at,
  );

  Map<String, dynamic> toJson() => {
    'kind': kind,
    'n': n,
    'text': text,
    if (cut) 'cut': true,
    'tokens': ?tokens,
    if (prepared) 'prepared': true,
    'event_id': ?eventId,
    'at': ?at,
  };

  static BotCallQueued? fromJson(Object? json) {
    if (json is! Map) return null;
    final kind = json['kind'];
    final n = json['n'];
    final text = json['text'];
    if ((kind != turn && kind != line) || n is! int || text is! String) {
      return null;
    }
    final tokens = json['tokens'];
    final eventId = json['event_id'];
    final at = json['at'];
    return BotCallQueued(
      kind: kind as String,
      n: n,
      text: text,
      cut: json['cut'] == true,
      tokens: tokens is Map ? Map<String, dynamic>.from(tokens) : null,
      prepared: json['prepared'] == true,
      eventId: eventId is String && eventId.isNotEmpty ? eventId : null,
      at: at is int ? at : null,
    );
  }
}

/// The bot part of a call record: the call id, the queue, and the recording
/// field (`pending`, the copy's event id, or `none`).
class BotCallRecordState {
  static const pending = 'pending';
  static const none = 'none';

  /// The call id choreo returned; the call copy's `call_key`.
  final String callId;
  final List<BotCallQueued> items;

  /// [pending], [none], or the recording copy's event id (event ids start
  /// with `$`, so they never read as either word).
  final String recording;

  /// The uploaded recording, once uploaded: kept so a restart can still post
  /// it without the bytes.
  final String? recordingUrl;
  final int? recordingSize;

  /// The uploaded file's media type: `audio/ogg`, or `audio/wav` (also for a
  /// record kept before recordings were Opus).
  final String? recordingMimetype;
  final int? recordingDurationMs;

  /// Where the recording starts on the clock [BotCallQueued.at] is read on.
  final int? recordingStartMs;

  const BotCallRecordState({
    required this.callId,
    this.items = const [],
    this.recording = pending,
    this.recordingUrl,
    this.recordingSize,
    this.recordingMimetype,
    this.recordingDurationMs,
    this.recordingStartMs,
  });

  bool get settled =>
      recording != pending && items.every((i) => i.eventId != null);

  /// The fixed transaction id of [item] (design section 3): `t` for a turn;
  /// `c` for a carrier, as the bot's own line takes `b`.
  String txnOf(BotCallQueued item) =>
      'botcall.$callId.${item.kind == BotCallQueued.turn ? 't' : 'c'}${item.n}';

  String get recordingTxn => 'botcall.$callId.rec';

  BotCallRecordState copyWith({
    List<BotCallQueued>? items,
    String? recording,
    String? recordingUrl,
    int? recordingSize,
    String? recordingMimetype,
    int? recordingDurationMs,
    int? recordingStartMs,
  }) => BotCallRecordState(
    callId: callId,
    items: items ?? this.items,
    recording: recording ?? this.recording,
    recordingUrl: recordingUrl ?? this.recordingUrl,
    recordingSize: recordingSize ?? this.recordingSize,
    recordingMimetype: recordingMimetype ?? this.recordingMimetype,
    recordingDurationMs: recordingDurationMs ?? this.recordingDurationMs,
    recordingStartMs: recordingStartMs ?? this.recordingStartMs,
  );

  Map<String, dynamic> toJson() => {
    'call_id': callId,
    'items': [for (final i in items) i.toJson()],
    'recording': recording,
    'recording_url': ?recordingUrl,
    'recording_size': ?recordingSize,
    'recording_mimetype': ?recordingMimetype,
    'recording_duration_ms': ?recordingDurationMs,
    'recording_start_ms': ?recordingStartMs,
  };

  static BotCallRecordState? fromJson(Object? json) {
    if (json is! Map) return null;
    final callId = json['call_id'];
    final rawItems = json['items'];
    final recording = json['recording'];
    if (callId is! String ||
        callId.isEmpty ||
        rawItems is! List ||
        recording is! String ||
        recording.isEmpty) {
      return null;
    }
    final items = <BotCallQueued>[];
    for (final raw in rawItems) {
      final item = BotCallQueued.fromJson(raw);
      // One unreadable item would silently drop a turn from the room.
      if (item == null) return null;
      items.add(item);
    }
    final url = json['recording_url'];
    final size = json['recording_size'];
    final mimetype = json['recording_mimetype'];
    final duration = json['recording_duration_ms'];
    final start = json['recording_start_ms'];
    return BotCallRecordState(
      callId: callId,
      items: items,
      recording: recording,
      recordingUrl: url is String && url.isNotEmpty ? url : null,
      recordingSize: size is int ? size : null,
      recordingMimetype: mimetype is String ? mimetype : null,
      recordingDurationMs: duration is int ? duration : null,
      recordingStartMs: start is int ? start : null,
    );
  }
}

/// That this learner asked to finish a Hard session: by a deliberate hang-up
/// or by "I'm done". Kept until a server sync shows their seat finished.
class ActivityFinishIntent {
  final String owner;
  final String sessionRoomId;

  /// `hangup` or `done` (contract section 4).
  final String reason;

  /// When finishing was asked for.
  final int requestedAtMs;

  /// When the finish request was last sent, or null before the first send.
  final int? sentAtMs;

  const ActivityFinishIntent({
    required this.owner,
    required this.sessionRoomId,
    required this.reason,
    required this.requestedAtMs,
    this.sentAtMs,
  });

  String get id => '$owner|$sessionRoomId';

  ActivityFinishIntent sentAt(int ms) => ActivityFinishIntent(
    owner: owner,
    sessionRoomId: sessionRoomId,
    reason: reason,
    requestedAtMs: requestedAtMs,
    sentAtMs: ms,
  );

  Map<String, dynamic> toJson() => {
    'owner': owner,
    'session_room_id': sessionRoomId,
    'reason': reason,
    'requested_at_ms': requestedAtMs,
    'sent_at_ms': ?sentAtMs,
  };

  static ActivityFinishIntent? fromJson(Object? json) {
    if (json is! Map) return null;
    final owner = json['owner'];
    final session = json['session_room_id'];
    final reason = json['reason'];
    if (owner is! String || session is! String || reason is! String) {
      return null;
    }
    final sent = json['sent_at_ms'];
    final requested = json['requested_at_ms'];
    return ActivityFinishIntent(
      owner: owner,
      sessionRoomId: session,
      reason: reason,
      requestedAtMs: requested is int ? requested : 0,
      sentAtMs: sent is int ? sent : null,
    );
  }
}

/// Where call records and finish intents live between app runs.
abstract class ActivityCallStore {
  Future<List<ActivityCallRecord>> records();
  Future<void> putRecord(ActivityCallRecord record);
  Future<void> removeRecord(String id);
  Future<List<ActivityFinishIntent>> intents();
  Future<void> putIntent(ActivityFinishIntent intent);
  Future<void> removeIntent(String id);
}

/// For tests: the same contract, nothing on disk.
class InMemoryActivityCallStore implements ActivityCallStore {
  final Map<String, ActivityCallRecord> _records = {};
  final Map<String, ActivityFinishIntent> _intents = {};

  @override
  Future<List<ActivityCallRecord>> records() async => _records.values.toList();

  @override
  Future<void> putRecord(ActivityCallRecord record) async =>
      _records[record.id] = record;

  @override
  Future<void> removeRecord(String id) async => _records.remove(id);

  @override
  Future<List<ActivityFinishIntent>> intents() async =>
      _intents.values.toList();

  @override
  Future<void> putIntent(ActivityFinishIntent intent) async =>
      _intents[intent.id] = intent;

  @override
  Future<void> removeIntent(String id) async => _intents.remove(id);
}

/// The durable store: `SharedPreferences`, as the call transcript outbox uses,
/// one key per record so one unreadable record costs only itself.
class SharedPreferencesActivityCallStore implements ActivityCallStore {
  const SharedPreferencesActivityCallStore();

  static const _recordPrefix = 'pangea.activity_call.record.';
  static const _intentPrefix = 'pangea.activity_call.finish.';

  Future<List<Map<String, dynamic>>> _readAll(String prefix) async {
    final store = await SharedPreferences.getInstance();
    final out = <Map<String, dynamic>>[];
    for (final key in store.getKeys()) {
      if (!key.startsWith(prefix)) continue;
      try {
        final raw = store.getString(key);
        if (raw == null) continue;
        final json = jsonDecode(raw);
        if (json is Map<String, dynamic>) {
          out.add(json);
        } else {
          ErrorHandler.logError(
            e: StateError('An activity call record is not an object'),
            data: {},
          );
        }
      } catch (e, s) {
        // One corrupt record is skipped and reported; the rest still load.
        ErrorHandler.logError(e: e, s: s, data: {});
      }
    }
    return out;
  }

  @override
  Future<List<ActivityCallRecord>> records() async => [
    for (final json in await _readAll(_recordPrefix))
      ?_reported(ActivityCallRecord.fromJson(json)),
  ];

  /// [parsed], or null after reporting a stored entry this version cannot
  /// read, so a lost record is never silent.
  static T? _reported<T>(T? parsed) {
    if (parsed == null) {
      ErrorHandler.logError(
        e: StateError('An activity call record could not be read'),
        data: {},
      );
    }
    return parsed;
  }

  @override
  Future<void> putRecord(ActivityCallRecord record) async {
    final store = await SharedPreferences.getInstance();
    if (!await store.setString(
      '$_recordPrefix${record.id}',
      jsonEncode(record.toJson()),
    )) {
      throw StateError('Could not save an activity call record');
    }
  }

  @override
  Future<void> removeRecord(String id) async {
    final store = await SharedPreferences.getInstance();
    await store.remove('$_recordPrefix$id');
  }

  @override
  Future<List<ActivityFinishIntent>> intents() async => [
    for (final json in await _readAll(_intentPrefix))
      ?_reported(ActivityFinishIntent.fromJson(json)),
  ];

  @override
  Future<void> putIntent(ActivityFinishIntent intent) async {
    final store = await SharedPreferences.getInstance();
    if (!await store.setString(
      '$_intentPrefix${intent.id}',
      jsonEncode(intent.toJson()),
    )) {
      throw StateError('Could not save an activity finish intent');
    }
  }

  @override
  Future<void> removeIntent(String id) async {
    final store = await SharedPreferences.getInstance();
    await store.remove('$_intentPrefix$id');
  }
}
