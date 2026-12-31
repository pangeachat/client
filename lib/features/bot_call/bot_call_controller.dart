import 'dart:async';

import 'package:flutter/foundation.dart';

import 'package:matrix/matrix.dart' show Logs;

import 'package:fluffychat/features/bot_call/bot_call_prompts.dart';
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
/// - The model never replies on its own; one `response.create` is sent per
///   run of committed items, plus one for the opener, one at a time.
/// - A turn ends when the model commits it (its own voice detection) or when
///   the microphone has been quiet for [silenceToCommit] after speech; a
///   commit stops the silence timer, and only the next speech re-arms it.
/// - The reply to a turn is held until the learner has been quiet for
///   [replyAfterQuiet], since the model's detection can end a turn at a
///   thinking pause. Speech within the hold joins the same reply: the
///   learner's turns before it are answered together, once.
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

  /// The silence after the learner's speech before the bot replies (about
  /// two seconds, activities-by-call.instructions.md).
  final Duration replyAfterQuiet;

  BotCallController({
    required this.engine,
    required this.requestCall,
    required this.onItem,
    required this.onEnded,
    this.silenceToCommit = const Duration(seconds: 2),
    this.replyAfterQuiet = const Duration(seconds: 2),
    this.pollEvery = const Duration(milliseconds: 100),
    this.maxLength = const Duration(minutes: 5),
    this.dropAfter = const Duration(seconds: 5),
    this.waitForTranscript = const Duration(seconds: 3),
    this.openerGrace = const Duration(seconds: 3),
    this.speechLevel = 0.02,
    this.connectWithin = const Duration(seconds: 15),
    this.wrapUpWithin = const Duration(seconds: 30),
    this.hintWithin = const Duration(seconds: 20),
    this.hintLanguage = 'the language the learner is practising',
    this.learnerLevel,
    this.postUsage,
    int Function()? nowMs,
    DateTime Function()? now,
  }) : nowMs = nowMs ?? _wallMs,
       _now = now ?? DateTime.now;

  /// When less than this is left, the next reply asked for closes the scene.
  final Duration wrapUpWithin;

  /// The longest a hint is waited for once it has started.
  final Duration hintWithin;

  /// The longest a hint is waited on to start; replies wait meanwhile.
  static const hintStartWithin = Duration(seconds: 4);

  /// The language a hint is written in, by name.
  final String hintLanguage;

  /// The learner's CEFR level ("A1"), for a hint; null when unknown.
  final String? learnerLevel;

  /// Sends what the call used ([BotCallUsage.body]) once it ends; null sends
  /// nothing.
  final Future<void> Function(Map<String, Object?> body)? postUsage;

  /// What the call has used so far.
  final BotCallUsage _usage = BotCallUsage();

  /// The wall clock the time left is read on.
  final DateTime Function() _now;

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
    final left = _limit - _now().difference(at);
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

  /// Turns committed and not yet answered: their one reply waits for
  /// [replyAfterQuiet] of quiet.
  bool _replyHeld = false;
  Timer? _holdTimer;

  /// The learner's reply let go and not yet asked for (waiting behind a line
  /// or a hint): speech before it is asked for takes it back into the hold.
  _ReplySlot? _answerQueued;

  /// When the model last heard the learner's speech stop.
  DateTime? _stoppedAt;

  /// The silence timer asked for a commit not yet confirmed.
  bool _commitAsked = false;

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
        // What waited while the connection was down goes now, if due.
        _scheduleReply();
        _pumpCreates();
        if (!_connected) {
          _connected = true;
          _connectedAt = _now();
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
        final session = data['session'];
        final instructions = session is Map ? session['instructions'] : null;
        if (instructions is String && instructions.trim().isNotEmpty) {
          _sceneInstructions = instructions;
        }
        Logs().i(
          'Bot call: scene instructions in session.created: '
          '${_sceneInstructions == null ? 'no' : 'yes, ${_sceneInstructions!.length} chars'}',
        );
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
        final startedItem = data['item_id'];
        if (_playingId != null) {
          // Speech over the bot's line: an interruption only if it is still
          // going after [interruptAfter]; a short sound (a "mm", a cough)
          // is not, and leaves the bot talking.
          if (startedItem is String) _overLine.add(startedItem);
          _interruptTimer?.cancel();
          _interruptItem = startedItem is String ? startedItem : null;
          _interruptTimer = Timer(interruptAfter, () {
            _interruptTimer = null;
            _interruptItem = null;
            if (startedItem is String) _interrupt(startedItem);
          });
          return;
        }
        // The learner speaks: a hint shown is answered.
        _clearHint();
        // The model heard speech: from here, quiet for long enough ends the
        // turn.
        // The first speech of a new turn starts it; speech resuming within
        // the same turn does not move it.
        if (!_armed) _speechAt = nowMs();
        _armed = true;
        _heard = true;
        _quietSince = null;
        _holdForSpeech();
      case 'input_audio_buffer.speech_stopped':
        // Stopped before it counted as an interruption: a short sound over
        // the line, which goes on.
        final stoppedItem = data['item_id'];
        if (stoppedItem != null && stoppedItem == _interruptItem) {
          _interruptTimer?.cancel();
          _interruptTimer = null;
          _interruptItem = null;
        } else if (!_overLine.contains(stoppedItem)) {
          _stoppedAt = _now();
        }
      case 'input_audio_buffer.committed':
        final itemId = data['item_id'];
        if (itemId is String && _overLine.remove(itemId)) {
          // A short sound over the bot's line: no turn, no reply, and out
          // of what the bot remembers, so it never answers it later.
          engine.send({'type': 'conversation.item.delete', 'item_id': itemId});
          Logs().i('Bot call: dropped a short sound heard while the bot spoke');
          return;
        }
        // Speech that began after the silence timer asked for this commit
        // is a newer turn still being said: it stays open.
        final newerSpeech = _commitAsked && _armed && _stoppedAt == null;
        _commitAsked = false;
        final speechAt = newerSpeech ? null : _speechAt;
        if (!newerSpeech) {
          _armed = false;
          _speechAt = null;
        }
        if (itemId is String && !_turns.containsKey(itemId)) {
          final slot = _TurnSlot(itemId, _nextTurn++)
            ..atMs = speechAt ?? nowMs();
          _turns[itemId] = slot;
          _slots.add(slot);
          final stopped = _stoppedAt ?? _quietSince;
          Logs().i(
            'Bot call: turn committed '
            '${stopped == null ? 'with no stop heard' : '${_now().difference(stopped).inMilliseconds} ms after speech stopped'}',
          );
          // Its reply waits for the learner to have finished.
          _replyHeld = true;
          _scheduleReply();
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
        final metadata = response is Map ? response['metadata'] : null;
        final marked = _marksHint(response);
        // A hint is written beside the conversation, never as a reply. While
        // its response has not started, no reply is asked for, so the one
        // response to start is the hint's whatever it echoes.
        if (_hintPending && _hintResponseId == null) {
          _hintStartTimer?.cancel();
          _hintStartTimer = null;
          if (id is String) _hintResponseId = id;
          // Started: from here a hint that does not finish is given up on,
          // its later events matching nothing.
          _hintTimer = Timer(hintWithin, () => _hintDone(null));
          Logs().i(
            'Bot call hint matched by '
            '${metadata is Map && metadata['kind'] == _hintKind ? 'metadata' : 'fallback'}',
          );
          _pumpCreates();
          return;
        }
        // A hint given up on before it started, starting late: it says it
        // is a hint, so it takes no reply's place. One that starts late
        // without saying so is taken for the reply: that doubly rare case
        // (a late start and no echo) is accepted.
        if (marked) {
          Logs().i('Bot call: a hint given up on started late; ignored');
          return;
        }
        if (id is String && _awaitingCreated.isNotEmpty) {
          // The bot speaks: a hint shown is answered.
          _clearHint();
          _onResponseCreated(id, _awaitingCreated.removeAt(0));
          _startPlaying(id);
        }
      case 'response.output_text.delta':
        final delta = data['delta'];
        if (data['response_id'] == _hintResponseId && delta is String) {
          _hintText.add(data, delta);
        }
      case 'response.output_text.done':
        final text = data['text'];
        if (data['response_id'] == _hintResponseId && text is String) {
          _hintText.set(data, text);
        }
      case 'response.output_audio_transcript.delta':
        final reply = _replies[data['response_id']];
        final delta = data['delta'];
        if (reply != null && !reply.done && delta is String) {
          reply.parts.add(data, delta);
          _caption(reply);
        }
      case 'response.output_audio_transcript.done':
        // Comes once per output item, holding that item's words alone.
        final reply = _replies[data['response_id']];
        final transcript = data['transcript'];
        if (reply != null && !reply.done && transcript is String) {
          reply.parts.set(data, transcript);
          _caption(reply);
        }
      case 'output_audio_buffer.started':
        // The line's audio begins: what the learner hears is timed from here.
        _replies[data['response_id']]?.audioAtMs ??= nowMs();
      case 'output_audio_buffer.stopped':
        // The line has finished playing: the microphone reopens and the
        // next reply may be asked for.
        if (data['response_id'] == _playingId) _endPlaying();
      case 'output_audio_buffer.cleared':
        // Cut off ("Say that again"): the line leaves marked cut.
        if (data['response_id'] == _playingId) _endPlaying(cut: true);
      case 'response.done':
        final response = data['response'];
        // Every response is billed, a hint's included, so it is counted
        // before anything below returns.
        _usage.add(response is Map ? response['usage'] : null);
        final id = response is Map ? response['id'] : null;
        if (id is String && id == _playingId) {
          final completed =
              response is Map && response['status'] == 'completed';
          final reply = _replies[id];
          if (completed) {
            // Its audio is still playing; it ends with the server's signal,
            // or after a bound from the line's length if that never comes.
            _awaitPlayEnd(reply?.text ?? '');
          } else {
            // Failed or cancelled: nothing more will play.
            _endPlaying();
          }
        }
        if (id is String && id == _hintResponseId) {
          _hintDone(
            response is Map && response['status'] == 'completed'
                ? _hintText.text
                : null,
          );
          return;
        }
        final reply = _replies[id];
        if (reply != null && !reply.done) {
          reply.done = true;
          reply.cut = response is Map && response['status'] == 'cancelled';
          if (reply.repeat) {
            _repeating = false;
            _notify();
          } else if (!reply.cut &&
              response is Map &&
              response['status'] == 'completed' &&
              reply.text.trim().isNotEmpty) {
            _lastLine = reply.text.trim();
          }
          _notify();
        }
        // Only the reply being answered frees the line for the next one.
        if (id is String && id == _activeResponseId) {
          _responding = false;
          _activeResponseId = null;
        }
        _release();
        _pumpCreates();
        _notify();
      case 'error':
        final error = data['error'];
        final code = error is Map ? error['code'] : null;
        // A refused `response.create`: that reply will never come, so its
        // place closes empty and the next reply is asked for.
        final refused = error is Map ? error['event_id'] : null;
        if (refused != null && refused == _hintEventId) _hintDone(null);
        final asked = _awaitingCreated.firstOrNull;
        if (asked != null && refused == asked.createEventId) {
          _awaitingCreated.removeAt(0);
          asked.done = true;
          asked.played = true;
          if (asked.repeat) {
            _repeating = false;
            _notify();
          }
          _release();
          _pumpCreates();
          _notify();
        }
        // A commit that found nothing leaves no turn to wait for.
        if (code == 'input_audio_buffer_commit_empty') {
          _commitAsked = false;
          _scheduleReply();
        }
        // Committing an empty buffer is an error the model reports and
        // nothing more (the silence timer can race its own detection). So is
        // cancelling a reply that finished while the cancel was on its way:
        // the learner talked over or hung up on its last moment (CLIENT-F9J).
        if (code != 'input_audio_buffer_commit_empty' &&
            code != 'response_cancel_not_active') {
          ErrorHandler.logError(
            e: StateError('Voice model error'),
            data: {'code': code},
          );
        }
    }
  }

  String? _activeResponseId;
  _ReplySlot? _opener;

  /// How long the bot spoke on this call: each line from when its audio
  /// started to where it stopped (a cut line to its cut, a line playing at
  /// hang-up to the hang-up). A reply whose audio never started (a failed
  /// one) adds nothing. What the learner listened to, credited at the call's
  /// end.
  Duration get botSpokenTime {
    var ms = 0;
    for (final reply in _replies.values) {
      final start = reply.audioAtMs;
      final end = reply.endMs;
      if (start != null && end != null && end > start) ms += end - start;
    }
    return Duration(milliseconds: ms);
  }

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
    if (_ended || _stopping || _responding || _awaitingCreated.isNotEmpty) {
      return;
    }
    // The connection is down: a reply asked for now could be lost and hold
    // every later one. It goes when the connection is back.
    if (_down) return;
    // The bot's line plays to its end before the next reply is asked for.
    if (_playingId != null) return;
    // A hint asked for and not started yet: its start comes first, so the
    // two can never be mistaken for each other.
    if (_hintPending && _hintResponseId == null) return;
    if (_createQueue.isEmpty) return;
    final reply = _createQueue.removeAt(0);
    if (identical(reply, _answerQueued)) _answerQueued = null;
    _awaitingCreated.add(reply);
    var instructions = reply.instructions;
    // Nearly out of time: the next reply closes the scene, once.
    if (instructions == null &&
        !reply.repeat &&
        !_wrapUpAsked &&
        _connected &&
        remaining < wrapUpWithin) {
      _wrapUpAsked = true;
      final scene = _sceneInstructions;
      if (scene == null) {
        // A reply's instructions replace the scene's: without the scene to
        // keep, the reply goes as it is rather than lose its role.
        Logs().i('Bot call wrap-up skipped: no scene instructions');
      } else {
        instructions = BotCallPrompts.withScene(scene, BotCallPrompts.wrapUp);
      }
    }
    engine.send({
      'type': 'response.create',
      'event_id': reply.createEventId,
      if (instructions != null || reply.input != null)
        'response': {'instructions': ?instructions, 'input': ?reply.input},
    });
    // The help buttons' enablement turns with every reply asked, started
    // and finished.
    _notify();
  }

  /// The scene's instructions, as the model reported them at the start.
  String? _sceneInstructions;
  bool _wrapUpAsked = false;

  // ------------------------------------------------------------ repeat

  /// The bot's last line, for "Say that again"; null before its first.
  String? _lastLine;
  bool _repeating = false;
  int _repeats = 0;

  /// Whether "Say that again, slower" can be asked now: once the bot has
  /// finished a line, and not while a line is asked for, being said or
  /// playing, since the bot always finishes its line.
  bool get canRepeat =>
      !_ended &&
      _live &&
      !_repeating &&
      _lastLine != null &&
      !_responding &&
      _awaitingCreated.isEmpty &&
      _playingId == null;

  /// "Say that again, slower": the bot says its last finished line again,
  /// slowly, the same words. The repeat is never a new line: it leaves
  /// nothing in the session and answers no turn.
  void repeatLastLine() {
    if (!canRepeat) return;
    final line = _lastLine!;
    _repeating = true;
    // A reader, not the character: only the line to read, with no scene
    // and no conversation around it, so the model says the line and
    // nothing of its own. It stays in the conversation, where its audio is
    // certain to play on the call.
    final repeat = _ReplySlot(-1 - _repeats, eventId: 'repeat_${_repeats++}')
      ..repeat = true
      ..instructions = BotCallPrompts.reader
      ..input = BotCallPrompts.readerInput(line);
    // Next in line, ahead of any reply still to be asked for; never in the
    // conversation's order of what leaves for the session.
    _createQueue.insert(0, repeat);
    _notify();
    _pumpCreates();
  }

  // ------------------------------------------------------------ hint

  static const _hintKind = 'hint';

  /// A sentence the learner could say next, shown until either side speaks.
  final ValueNotifier<String?> hint = ValueNotifier(null);

  bool _hintPending = false;
  bool get hintPending => _hintPending;
  String? _hintEventId;
  String? _hintResponseId;
  final _hintText = _Parts();
  int _hints = 0;
  Timer? _hintTimer;

  /// Whether a hint can be asked for now: one at a time, and not while a
  /// reply asked for has yet to start (see [_pumpCreates]).
  bool get canHint =>
      !_ended && _live && !_hintPending && _awaitingCreated.isEmpty;

  /// Asks the model, beside the conversation, for one sentence the learner
  /// could say next. Written, never spoken, and never part of what the bot
  /// remembers of the call. A failure shows nothing.
  void requestHint() {
    if (!canHint) return;
    _hintPending = true;
    _hintStale = false;
    _hintResponseId = null;
    _hintText.clear();
    final eventId = _hintEventId = 'hint_${_hints++}';
    // Replies wait for its start (see [_pumpCreates]), so a start that never
    // comes must not hold them: past [hintStartWithin] it is given up on.
    _hintStartTimer = Timer(hintStartWithin, () {
      if (_hintPending && _hintResponseId == null) {
        Logs().w('Bot call hint did not start; given up on');
        _hintDone(null);
      }
    });
    if (_sceneInstructions == null) {
      Logs().i('Bot call hint: no scene instructions, self-contained prompt');
    }
    engine.send({
      'type': 'response.create',
      'event_id': eventId,
      'response': {
        'conversation': 'none',
        'output_modalities': ['text'],
        'metadata': {'kind': _hintKind},
        'instructions': BotCallPrompts.withScene(
          _sceneInstructions,
          BotCallPrompts.hint(language: hintLanguage, level: learnerLevel),
        ),
      },
    });
    _notify();
  }

  /// The learner puts the hint shown away.
  void hideHint() {
    if (!_disposed) hint.value = null;
  }

  void _hintDone(String? text) {
    if (!_hintPending) return;
    _hintPending = false;
    _hintTimer?.cancel();
    _hintTimer = null;
    _hintStartTimer?.cancel();
    _hintStartTimer = null;
    _hintResponseId = null;
    _hintEventId = null;
    // A reply held back while the hint started can go now.
    _pumpCreates();
    final shown = text?.trim();
    if (_hintStale) {
      Logs().i('Bot call hint dropped: the conversation moved on');
    } else if (shown == null || shown.isEmpty) {
      ErrorHandler.logError(
        e: StateError('A bot call hint did not come'),
        data: {},
      );
    } else if (!_disposed) {
      hint.value = shown;
    }
    _notify();
  }

  /// Either side spoke: a hint shown goes, and one still coming is no
  /// longer for this moment, so it is not shown when it lands.
  void _clearHint() {
    if (_hintPending) _hintStale = true;
    if (!_disposed && hint.value != null) hint.value = null;
  }

  bool _hintStale = false;
  Timer? _hintStartTimer;

  // ------------------------------------------------------------ talking over

  /// How long speech over the bot's line must go on to stop it.
  static const interruptAfter = Duration(milliseconds: 700);

  /// Items whose speech began over the bot's line and has not (yet) counted
  /// as an interruption: their commit is dropped.
  final Set<String> _overLine = {};
  Timer? _interruptTimer;

  /// The item whose speech [_interruptTimer] is timing.
  String? _interruptItem;

  /// The learner talks over the bot: its line stops now, and what they are
  /// saying is a turn like any other.
  void _interrupt(String itemId) {
    if (_ended || !_overLine.remove(itemId)) return;
    _speechIsTurn();
    final playing = _playingId;
    if (playing == null) return;
    Logs().i('Bot call: the learner talked over the bot; its line stops');
    // Its audio stops here, whichever answer to the stop arrives first.
    _replies[playing]?.endMs ??= nowMs();
    if (_activeResponseId == playing) {
      engine.send({'type': 'response.cancel', 'response_id': playing});
    }
    engine.send({'type': 'output_audio_buffer.clear'});
  }

  /// Speech now being said is the learner's turn: it is answered once it
  /// ends.
  void _speechIsTurn() {
    _clearHint();
    if (!_armed) _speechAt = nowMs();
    _armed = true;
    _heard = true;
    _quietSince = null;
    _holdForSpeech();
  }

  // ------------------------------------------------------------ holding

  /// The learner speaks again: a held reply waits for this speech too.
  void _holdForSpeech() {
    _holdTimer?.cancel();
    _holdTimer = null;
    _stoppedAt = null;
    final queued = _answerQueued;
    if (queued != null && _createQueue.remove(queued)) {
      // Let go but not yet asked for: it waits for this speech too, and
      // takes its place again behind the turns it will answer.
      _answerQueued = null;
      _slots.remove(queued);
      _replyHeld = true;
      _heldSlot = queued;
    }
  }

  /// Whether the connection dropped and has not come back: a reply asked
  /// for now could be lost, so it waits.
  bool get _down => _connected && !_live;

  /// The reply slot taken back into the hold, reused when it goes again.
  _ReplySlot? _heldSlot;

  /// Asks for the held reply once the learner has been quiet for
  /// [replyAfterQuiet], counted from when their speech stopped; not while
  /// they are still speaking.
  void _scheduleReply() {
    _holdTimer?.cancel();
    _holdTimer = null;
    if (!_replyHeld || _ended || _armed || _down) return;
    final quietFrom = _stoppedAt ?? _quietSince ?? _now();
    final wait = replyAfterQuiet - _now().difference(quietFrom);
    if (wait <= Duration.zero) {
      _askHeldReply();
    } else {
      _holdTimer = Timer(wait, _askHeldReply);
    }
  }

  void _askHeldReply() {
    _holdTimer = null;
    if (!_replyHeld || _ended || _armed || _down) return;
    _replyHeld = false;
    _stoppedAt = null;
    Logs().i('Bot call: the learner has finished; the reply is asked for');
    // Right behind the turns it answers, so nothing said later can go out
    // before it.
    final reply = _heldSlot ?? _ReplySlot(_nextLine++);
    _heldSlot = null;
    _answerQueued = reply;
    _slots.add(reply);
    _createQueue.add(reply);
    _pumpCreates();
  }

  /// Whether a started response says it is a hint: its metadata, or the
  /// marks of a written, out-of-conversation response.
  static bool _marksHint(Object? response) {
    if (response is! Map) return false;
    final metadata = response['metadata'];
    if (metadata is Map && metadata['kind'] == _hintKind) return true;
    final modalities = response['output_modalities'];
    if (modalities is List &&
        modalities.length == 1 &&
        modalities.first == 'text') {
      return true;
    }
    return response.containsKey('conversation_id') &&
        response['conversation_id'] == null;
  }

  // ------------------------------------------------------------ playing

  /// The reply whose line is playing; null when none is. While one plays, no
  /// reply is asked for, and only speech that goes on past
  /// [interruptAfter] stops it.
  String? _playingId;
  Timer? _playEndTimer;

  void _startPlaying(String responseId) {
    _playEndTimer?.cancel();
    _playEndTimer = null;
    _playingId = responseId;
    _notify();
  }

  /// The longest a finished reply's audio is waited on, from its text: about
  /// the time a slow reading takes, plus a margin.
  static Duration playBoundFor(String text) {
    final ms = 2000 + text.length * 90;
    return Duration(milliseconds: ms > 30000 ? 30000 : ms);
  }

  void _awaitPlayEnd(String text) {
    final playing = _playingId;
    _playEndTimer?.cancel();
    _playEndTimer = Timer(playBoundFor(text), () {
      if (_playingId != playing) return;
      Logs().w('Bot call: no end-of-audio signal; the line counts as played');
      _endPlaying();
    });
  }

  /// The playing line is over: it may leave for the session now (cut when
  /// it was stopped), and the next reply is asked for. Speech begun over it
  /// that is still going is now simply the learner's turn.
  void _endPlaying({bool cut = false}) {
    final playing = _playingId;
    if (playing == null) return;
    final reply = _replies[playing];
    if (reply != null) {
      reply.played = true;
      reply.endMs ??= nowMs();
      if (cut) reply.cut = true;
    }
    _playEndTimer?.cancel();
    _playEndTimer = null;
    _playingId = null;
    if (_interruptTimer != null) {
      // Speech begun over the line outlasted it: a turn, not an
      // interruption.
      _interruptTimer!.cancel();
      _interruptTimer = null;
      // Only that speech: short sounds before it are still dropped.
      final item = _interruptItem;
      _interruptItem = null;
      if (item != null) _overLine.remove(item);
      _speechIsTurn();
    }
    _release();
    _pumpCreates();
    _notify();
  }

  bool _polling = false;

  /// One level reading at a time, so an older reading can never land after a
  /// newer one.
  Future<void> _checkSilence() async {
    // Not while the connection is down: a commit then could be lost.
    if (!_armed || _ended || _polling || !_live || _playingId != null) {
      return;
    }
    _polling = true;
    final double? level;
    try {
      level = await engine.micLevel();
    } finally {
      _polling = false;
    }
    // A line that began playing while the level was read: nothing heard
    // now ends a turn.
    if (level == null || !_armed || _ended || !_live || _playingId != null) {
      return;
    }
    final now = _now();
    if (level >= speechLevel) {
      _heard = true;
      _quietSince = null;
      return;
    }
    if (!_heard) return;
    final since = _quietSince ??= now;
    if (now.difference(since) >= silenceToCommit) {
      _armed = false;
      _commitAsked = true;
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

  /// Set the moment the call starts closing.
  bool _stopping = false;

  /// Ends the call: waits up to [waitForTranscript] for a pending transcript
  /// on a hang-up, closes what is still open, sends what remains, and hangs
  /// up the engine. A dropped call's ledger row is held as a refund.
  Future<void> close(BotCallEnd end) => _closing ??= _close(end);

  Future<void> _close(BotCallEnd end) async {
    // From here no reply is asked for, even while the learner's last words
    // are awaited below.
    _stopping = true;
    // The bot stops at once, even while the learner's last words are still
    // being transcribed below.
    final playing = _playingId;
    if (playing != null) {
      // Its audio ends here, whatever arrives later.
      _replies[playing]?.endMs ??= nowMs();
      if (_activeResponseId == playing) {
        engine.send({'type': 'response.cancel', 'response_id': playing});
      }
      engine.send({'type': 'output_audio_buffer.clear'});
    }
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
      if (slot is! _ReplySlot) continue;
      if (!slot.done) {
        // A reply the model never started leaves nothing; one it was
        // speaking leaves what it said so far, cut.
        slot.done = true;
        slot.cut = slot.responseId != null;
      }
      if (!slot.played) {
        // Generated but still playing when the call closed: cut.
        slot.played = true;
        if (slot.responseId != null) {
          slot.cut = true;
          slot.endMs ??= nowMs();
        }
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
    _sendUsage();
    onEnded(reported);
    _notify();
  }

  /// Sends what a connected call used, once, without waiting: the end of the
  /// call never waits on it, and a failure is logged and dropped.
  void _sendUsage() {
    final post = postUsage;
    final callId = _grant?.callId;
    final connectedAt = _connectedAt;
    if (post == null ||
        callId == null ||
        connectedAt == null ||
        _usage.isEmpty) {
      return;
    }
    final body = _usage.body(
      callId: callId,
      seconds: _now().difference(connectedAt).inSeconds,
    );
    unawaited(
      Future<void>.sync(() => post(body)).catchError((Object e, StackTrace s) {
        // silent-ok: the cost table misses this call; logged, not retried.
        ErrorHandler.logError(e: e, s: s, data: {});
      }),
    );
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
      _hintTimer,
      _hintStartTimer,
      _playEndTimer,
      _interruptTimer,
      _holdTimer,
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
    hint.dispose();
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

/// The text of one response. A response can say several output items (and an
/// item several content parts), each with its own deltas and its own `done`
/// holding that part's text alone, so a `done` replaces only its own part:
/// the text is every part, in the order the parts began.
class _Parts {
  final Map<String, String> _byPart = {};

  static String _key(Map data) => '${data['item_id']}/${data['content_index']}';

  void add(Map data, String delta) {
    final key = _key(data);
    _byPart[key] = (_byPart[key] ?? '') + delta;
  }

  void set(Map data, String text) => _byPart[_key(data)] = text;

  void clear() => _byPart.clear();

  String get text => _byPart.values
      .map((part) => part.trim())
      .where((part) => part.isNotEmpty)
      .join(' ');
}

class _ReplySlot extends _Slot {
  /// Set when the model starts this reply (`response.created`).
  String? responseId;
  final int line;

  /// Everything this response has said, every part in the order spoken.
  final parts = _Parts();
  String get text => parts.text;
  bool done = false;
  bool cut = false;

  /// "Say that again": the last line again, never a line of its own.
  bool repeat = false;

  /// Its audio has finished playing (or it had none to play). Only then
  /// does it leave for the session, so a line stopped while playing leaves
  /// marked cut.
  bool played = false;

  /// This reply's own instructions, if any.
  String? instructions;

  /// This reply's own context, in place of the conversation, if any.
  List<Map<String, Object?>>? input;

  final String? _eventId;

  /// When the model started it (`response.created`), on the controller's clock.
  int? atMs;

  /// When its audio started (`output_audio_buffer.started`), and when it
  /// stopped: played to its end, stopped by the learner talking over it,
  /// cleared, or cut by the hang-up; on the same clock.
  int? audioAtMs;
  int? endMs;
  _ReplySlot(this.line, {String? eventId}) : _eventId = eventId;

  /// The id its `response.create` is sent with, so an error naming it can be
  /// matched to it.
  String get createEventId => _eventId ?? 'reply_$line';

  @override
  bool get ready => done && played;

  @override
  BotCallItem? get item {
    final spoken = text.trim();
    if (repeat || spoken.isEmpty) return null;
    return BotCallLine(
      line,
      BotCallController.capText(spoken),
      cut: cut,
      atMs: atMs,
    );
  }
}
