import 'dart:async';

import 'package:flutter/foundation.dart';

import 'package:fluffychat/features/bot_call/bot_call_repo.dart';
import 'package:fluffychat/features/bot_call/live_voice_engine.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';

/// One thing a bot call leaves in the session room, in conversation order
/// (PHASE3-DESIGN section 3).
sealed class BotCallItem {
  const BotCallItem();
}

/// The learner's words for one turn: sent as an ordinary message.
class BotCallTurn extends BotCallItem {
  final int turn;
  final String body;

  /// When the learner began saying it, on [BotCallController.nowMs]'s clock
  /// (the recording's), or null when unknown.
  final int? atMs;
  const BotCallTurn(this.turn, this.body, {this.atMs});
}

/// One line the bot spoke: sent as a `pangea.bot_call_line` carrier.
class BotCallLine extends BotCallItem {
  /// 0 is the opener.
  final int line;
  final String text;

  /// The learner talked over it, or the call closed while it was spoken.
  final bool cut;

  /// When the bot began saying it, on [BotCallController.nowMs]'s clock, or
  /// null when unknown.
  final int? atMs;
  const BotCallLine(this.line, this.text, {required this.cut, this.atMs});
}

/// What the bot is saying, for captions: its latest line as far as it has
/// arrived, growing with each transcript delta. [line] changes when a new
/// reply starts.
@immutable
class BotCaption {
  final int line;
  final String text;
  const BotCaption(this.line, this.text);
}

/// How a bot call ended.
enum BotCallEnd {
  /// The learner hung up.
  hangUp,

  /// The learner tapped "I'm done".
  done,

  /// The call reached its length limit.
  cap,

  /// The connection was lost, or never made.
  drop,
}

/// The ledger row of a call that dropped, sent as a refund with the next
/// call request (design section 2, "Only real calls count"). In memory: a
/// refund not made before the app closes is simply lost, as the design
/// accepts.
class BotCallRefund {
  BotCallRefund._();
  static String? _pending;

  /// The refund to send now, taken so it is sent once.
  static String? take() {
    final pending = _pending;
    _pending = null;
    return pending;
  }

  /// A refund taken for a request that did not go through, held again.
  static void giveBack(String? ledgerId) => _pending ??= ledgerId;

  static void hold(String ledgerId) => _pending = ledgerId;

  @visibleForTesting
  static void reset() => _pending = null;
}

/// Trades the offer for choreo's grant; [refund] is a dropped call's ledger
/// row.
typedef RequestBotCall =
    Future<BotCallGrant> Function(String offerSdp, String? refund);

/// Runs one live voice call with the bot (design section 4): whose turn it
/// is, when a turn ends, which reply answers which turn, and the order in
/// which turns and bot lines leave for the session room.
///
/// - The model never replies on its own; exactly one `response.create` is
///   sent per committed item, plus one for the opener, one at a time.
/// - A turn ends when the model commits it (its own voice detection) or when
///   the microphone has been quiet for [silenceToCommit] after speech; a
///   commit stops the silence timer, and only the next speech re-arms it.
/// - Each reply is tagged at `response.created` with the turn it answers and
///   queued behind that turn; turns and replies leave in conversation order,
///   a turn when its transcript arrives or it is closed, a reply when it is
///   done.
/// - On close every committed item still without a transcript is closed
///   without a turn, and every open reply leaves with its text so far, cut.
class BotCallController extends ChangeNotifier {
  final LiveVoiceEngine engine;
  final RequestBotCall requestCall;
  final void Function(BotCallItem item) onItem;
  final void Function(BotCallEnd end) onEnded;

  final Duration silenceToCommit;
  final Duration pollEvery;
  final Duration maxLength;
  final Duration dropAfter;
  final Duration waitForTranscript;
  final Duration openerGrace;
  final double speechLevel;

  BotCallController({
    required this.engine,
    required this.requestCall,
    required this.onItem,
    required this.onEnded,
    this.silenceToCommit = const Duration(milliseconds: 1800),
    this.pollEvery = const Duration(milliseconds: 100),
    this.maxLength = const Duration(minutes: 5),
    this.dropAfter = const Duration(seconds: 5),
    this.waitForTranscript = const Duration(seconds: 3),
    this.openerGrace = const Duration(seconds: 3),
    this.speechLevel = 0.02,
    this.connectWithin = const Duration(seconds: 15),
    int Function()? nowMs,
  }) : nowMs = nowMs ?? _wallMs;

  /// The clock each turn and line is stamped with: the call's recording
  /// clock in production, so a stamp is a place in the recording.
  final int Function() nowMs;

  static int _wallMs() => DateTime.now().millisecondsSinceEpoch;

  /// When the model last heard speech start, for the turn it commits next.
  int? _speechAt;

  /// How long a granted call may take to connect before it counts as
  /// dropped.
  final Duration connectWithin;

  /// The longest text one turn or line carries.
  static const maxTextLength = 2000;

  /// The bot's line being spoken, or the last one spoken, for captions.
  final ValueNotifier<BotCaption?> caption = ValueNotifier(null);

  BotCallGrant? _grant;
  String? get callId => _grant?.callId;

  /// Whether the call ever connected (a call that never did is owed back).
  bool _connected = false;

  /// Whether audio flows right now.
  bool _live = false;
  bool get connected => _live && !_ended;

  bool _ended = false;
  bool get ended => _ended;

  /// Shown when the opener has not started within [openerGrace].
  bool _sayHello = false;
  bool get sayHello => _sayHello;

  DateTime? _connectedAt;
  Duration get remaining {
    final at = _connectedAt;
    if (at == null) return _limit;
    final left = _limit - DateTime.now().difference(at);
    return left.isNegative ? Duration.zero : left;
  }

  Duration get _limit {
    final granted = _grant?.maxSeconds;
    final cap = granted == null ? maxLength : Duration(seconds: granted);
    return cap < maxLength ? cap : maxLength;
  }

  StreamSubscription<VoiceEvent>? _eventsSub;
  StreamSubscription<VoiceConnection>? _connectionSub;
  Timer? _poll;
  Timer? _capTimer;
  Timer? _dropTimer;
  Timer? _openerTimer;
  Timer? _tick;
  Timer? _connectTimer;

  /// Turns and replies not yet sent, in conversation order.
  final List<_Slot> _slots = [];
  final Map<String, _TurnSlot> _turns = {};
  final Map<String, _ReplySlot> _replies = {};
  int _nextTurn = 0;
  int _nextLine = 0;

  /// The reply places each `response.create` fills, in the order they are
  /// asked for. One goes out at a time.
  final List<_ReplySlot> _createQueue = [];
  final List<_ReplySlot> _awaitingCreated = [];
  bool _responding = false;
  bool _openerAsked = false;

  bool _armed = false;
  bool _heard = false;
  DateTime? _quietSince;

  /// Connects: asks choreo through [requestCall] (with any refund owed) and
  /// starts the engine. Throws [BotCallRefused] on a refusal.
  Future<void> start() async {
    _eventsSub = engine.events.listen(_onEvent);
    _connectionSub = engine.connection.listen(_onConnection);
    try {
      await engine.start((offer) async {
        final refund = BotCallRefund.take();
        try {
          final grant = await requestCall(offer, refund);
          _grant = grant;
          if (_ended) {
            // Closed while the grant was on its way: the call never runs,
            // so it is owed back.
            BotCallRefund.hold(grant.ledgerId);
            throw StateError('The bot call closed while it was being granted');
          }
          // From the grant on, not connecting in time is a drop.
          _connectTimer = Timer(connectWithin, () {
            if (!_connected) unawaited(close(BotCallEnd.drop));
          });
          return grant.answerSdp;
        } catch (_) {
          BotCallRefund.giveBack(refund);
          rethrow;
        }
      });
      // Closed while the engine was still starting (the connect deadline, a
      // hang-up): the call is over, and the caller hears it as a failure.
      if (_ended) throw StateError('The bot call closed while connecting');
    } catch (e) {
      if (_grant != null) {
        // Granted but never connected: a drop like any other, through the
        // same close, so the call is owed back and [onEnded] hears of it.
        await close(BotCallEnd.drop);
      } else {
        await _closeQuietly();
      }
      rethrow;
    }
  }

  void _onConnection(VoiceConnection state) {
    if (_ended) return;
    switch (state) {
      case VoiceConnection.connected:
        _dropTimer?.cancel();
        _dropTimer = null;
        _live = true;
        if (!_connected) {
          _connected = true;
          _connectedAt = DateTime.now();
          _capTimer = Timer(_limit, () => close(BotCallEnd.cap));
          _poll = Timer.periodic(pollEvery, (_) => _checkSilence());
          _tick = Timer.periodic(const Duration(seconds: 1), (_) {
            _notify();
          });
          _notify();
        }
      case VoiceConnection.interrupted:
        _live = false;
        _notify();
        _dropTimer ??= Timer(dropAfter, () => close(BotCallEnd.drop));
      case VoiceConnection.closed:
        // Closed without our asking: the connection is gone.
        unawaited(close(BotCallEnd.drop));
      case VoiceConnection.connecting:
        break;
    }
  }

  void _onEvent(VoiceEvent event) {
    if (_ended) return;
    final data = event.data;
    switch (event.type) {
      case 'session.created':
        if (!_openerAsked) {
          _openerAsked = true;
          // The opener's place is first, held from now on.
          final opener = _opener = _ReplySlot(_nextLine++);
          _slots.insert(0, opener);
          _createQueue.add(opener);
          _openerTimer = Timer(openerGrace, () {
            _sayHello = true;
            _notify();
          });
          _pumpCreates();
        }
      case 'input_audio_buffer.speech_started':
        // The model heard speech: from here, quiet for long enough ends the
        // turn.
        // The first speech of a new turn starts it; speech resuming within
        // the same turn does not move it.
        if (!_armed) _speechAt = nowMs();
        _armed = true;
        _heard = true;
        _quietSince = null;
      case 'input_audio_buffer.committed':
        _armed = false;
        final speechAt = _speechAt;
        _speechAt = null;
        final itemId = data['item_id'];
        if (itemId is String && !_turns.containsKey(itemId)) {
          final slot = _TurnSlot(itemId, _nextTurn++)
            ..atMs = speechAt ?? nowMs();
          _turns[itemId] = slot;
          // The turn, and right behind it the place of the reply to it, so
          // nothing said later can go out before that reply.
          final reply = _ReplySlot(_nextLine++);
          _slots
            ..add(slot)
            ..add(reply);
          _createQueue.add(reply);
          _pumpCreates();
        }
      case 'conversation.item.input_audio_transcription.completed':
        final slot = _turns[data['item_id']];
        final transcript = data['transcript'];
        if (slot != null && !slot.ready) {
          final text = transcript is String ? transcript.trim() : '';
          if (text.isEmpty) {
            slot.closed = true;
          } else {
            slot.text = _cap(text);
          }
          _release();
        }
      case 'conversation.item.input_audio_transcription.failed':
        final slot = _turns[data['item_id']];
        if (slot != null && !slot.ready) {
          slot.closed = true;
          _release();
        }
      case 'response.created':
        final response = data['response'];
        final id = response is Map ? response['id'] : null;
        if (id is String && _awaitingCreated.isNotEmpty) {
          _onResponseCreated(id, _awaitingCreated.removeAt(0));
        }
      case 'response.output_audio_transcript.delta':
        final reply = _replies[data['response_id']];
        final delta = data['delta'];
        if (reply != null && !reply.done && delta is String) {
          reply.text += delta;
          _caption(reply);
        }
      case 'response.output_audio_transcript.done':
        final reply = _replies[data['response_id']];
        final transcript = data['transcript'];
        if (reply != null && !reply.done && transcript is String) {
          reply.text = transcript;
          _caption(reply);
        }
      case 'response.done':
        final response = data['response'];
        final id = response is Map ? response['id'] : null;
        final reply = _replies[id];
        if (reply != null && !reply.done) {
          reply.done = true;
          reply.cut = response is Map && response['status'] == 'cancelled';
        }
        // Only the reply being answered frees the line for the next one.
        if (id is String && id == _activeResponseId) {
          _responding = false;
          _activeResponseId = null;
        }
        _release();
        _pumpCreates();
      case 'error':
        final error = data['error'];
        final code = error is Map ? error['code'] : null;
        // A refused `response.create`: that reply will never come, so its
        // place closes empty and the next reply is asked for.
        final refused = error is Map ? error['event_id'] : null;
        final asked = _awaitingCreated.firstOrNull;
        if (asked != null && refused == asked.createEventId) {
          _awaitingCreated.removeAt(0);
          asked.done = true;
          _release();
          _pumpCreates();
        }
        // Committing an empty buffer is an error the model reports and
        // nothing more (the silence timer can race its own detection).
        if (code != 'input_audio_buffer_commit_empty') {
          ErrorHandler.logError(
            e: StateError('Voice model error'),
            data: {'code': code},
          );
        }
    }
  }

  String? _activeResponseId;
  _ReplySlot? _opener;

  void _onResponseCreated(String responseId, _ReplySlot reply) {
    _responding = true;
    _activeResponseId = responseId;
    // Only the opener starting answers "Say hello to start".
    if (identical(reply, _opener)) {
      _openerTimer?.cancel();
      if (_sayHello) {
        _sayHello = false;
        _notify();
      }
    }
    reply.responseId = responseId;
    reply.atMs = nowMs();
    _replies[responseId] = reply;
  }

  /// Sends the next `response.create` when none is being answered.
  void _pumpCreates() {
    if (_ended || _responding || _awaitingCreated.isNotEmpty) return;
    if (_createQueue.isEmpty) return;
    final reply = _createQueue.removeAt(0);
    _awaitingCreated.add(reply);
    engine.send({'type': 'response.create', 'event_id': reply.createEventId});
  }

  bool _polling = false;

  /// One level reading at a time, so an older reading can never land after a
  /// newer one.
  Future<void> _checkSilence() async {
    // Not while the connection is down: a commit then could be lost.
    if (!_armed || _ended || _polling || !_live) return;
    _polling = true;
    final double? level;
    try {
      level = await engine.micLevel();
    } finally {
      _polling = false;
    }
    if (level == null || !_armed || _ended || !_live) return;
    final now = DateTime.now();
    if (level >= speechLevel) {
      _heard = true;
      _quietSince = null;
      return;
    }
    if (!_heard) return;
    final since = _quietSince ??= now;
    if (now.difference(since) >= silenceToCommit) {
      _armed = false;
      engine.commit();
    }
  }

  /// Sends every turn and reply at the head of the line that is ready.
  void _release() {
    while (_slots.isNotEmpty && _slots.first.ready) {
      final slot = _slots.removeAt(0);
      final item = slot.item;
      if (item != null) onItem(item);
    }
  }

  bool get _transcriptPending => _turns.values.any((t) => !t.ready);

  Future<void>? _closing;

  /// Ends the call: waits up to [waitForTranscript] for a pending transcript
  /// on a hang-up, closes what is still open, sends what remains, and hangs
  /// up the engine. A dropped call's ledger row is held as a refund.
  Future<void> close(BotCallEnd end) => _closing ??= _close(end);

  Future<void> _close(BotCallEnd end) async {
    if (end == BotCallEnd.hangUp && _transcriptPending) {
      final deadline = DateTime.now().add(waitForTranscript);
      while (_transcriptPending &&
          !_ended &&
          DateTime.now().isBefore(deadline)) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
    }
    _ended = true;
    for (final turn in _turns.values) {
      if (!turn.ready) turn.closed = true;
    }
    for (final slot in _slots) {
      if (slot is _ReplySlot && !slot.done) {
        // A reply the model never started leaves nothing; one it was
        // speaking leaves what it said so far, cut.
        slot.done = true;
        slot.cut = slot.responseId != null;
      }
    }
    _release();
    // A call that never connected is a drop whatever closed it (a hang-up
    // while connecting cancels; it finishes nothing), except "I'm done".
    final reported = !_connected && end != BotCallEnd.done
        ? BotCallEnd.drop
        : end;
    final ledgerId = _grant?.ledgerId;
    if ((reported == BotCallEnd.drop || !_connected) && ledgerId != null) {
      BotCallRefund.hold(ledgerId);
    }
    try {
      await _closeQuietly();
    } catch (e, s) {
      // The end is still reported: the call is over either way.
      ErrorHandler.logError(e: e, s: s, data: {});
    }
    onEnded(reported);
    _notify();
  }

  Future<void> _closeQuietly() async {
    _ended = true;
    for (final timer in [
      _poll,
      _capTimer,
      _dropTimer,
      _openerTimer,
      _tick,
      _connectTimer,
    ]) {
      timer?.cancel();
    }
    await _eventsSub?.cancel();
    await _connectionSub?.cancel();
    await engine.hangUp();
  }

  static String _cap(String text) => capText(text);

  /// [text] cut to [maxTextLength] UTF-16 units, never through a surrogate
  /// pair (a split pair is malformed text the send could refuse).
  static String capText(String text) {
    if (text.length <= maxTextLength) return text;
    var end = maxTextLength;
    final last = text.codeUnitAt(end - 1);
    if (last >= 0xD800 && last <= 0xDBFF) end--;
    return text.substring(0, end);
  }

  /// Shows [reply] as far as it has arrived. A reply with no words yet leaves
  /// the previous line up.
  void _caption(_ReplySlot reply) {
    final text = reply.text.trim();
    if (_disposed || text.isEmpty) return;
    caption.value = BotCaption(reply.line, text);
  }

  bool _disposed = false;

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  /// A controller let go mid-call ends the call as a drop, through the same
  /// close, so what was said still leaves and the call is owed back.
  @override
  void dispose() {
    _disposed = true;
    unawaited(close(BotCallEnd.drop));
    caption.dispose();
    super.dispose();
  }
}

sealed class _Slot {
  bool get ready;
  BotCallItem? get item;
}

class _TurnSlot extends _Slot {
  final String itemId;
  final int turn;
  String? text;
  bool closed = false;
  int? atMs;
  _TurnSlot(this.itemId, this.turn);

  @override
  bool get ready => text != null || closed;

  @override
  BotCallItem? get item {
    final body = text;
    return body == null ? null : BotCallTurn(turn, body, atMs: atMs);
  }
}

class _ReplySlot extends _Slot {
  /// Set when the model starts this reply (`response.created`).
  String? responseId;
  final int line;
  String text = '';
  bool done = false;
  bool cut = false;

  /// When the model started it (`response.created`), on the controller's clock.
  int? atMs;
  _ReplySlot(this.line);

  /// The id its `response.create` is sent with, so an error naming it can be
  /// matched to it.
  String get createEventId => 'reply_$line';

  @override
  bool get ready => done;

  @override
  BotCallItem? get item {
    final spoken = text.trim();
    if (spoken.isEmpty) return null;
    return BotCallLine(
      line,
      BotCallController.capText(spoken),
      cut: cut,
      atMs: atMs,
    );
  }
}
