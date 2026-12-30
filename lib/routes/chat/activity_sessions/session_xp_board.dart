import 'dart:async';

import 'package:flutter/foundation.dart';

import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/activity_sessions/activity_summary_room_extension.dart';
import 'package:fluffychat/features/activity_sessions/session_xp_room_extension.dart';
import 'package:fluffychat/features/quests/mission_xp_cache.dart';
import 'package:fluffychat/features/quests/quests_client_extension.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/routes/chat/activity_sessions/goal_header_session_xp.dart';
import 'package:fluffychat/routes/chat/activity_sessions/session_xp_entry.dart';
import 'package:fluffychat/routes/chat/choreographer/activity_orchestrator/orchestrator_room_extension.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';

/// The session board (#9930): each learner's XP in this session, highest
/// first, as their own goal header shows it. The bot holds no line.
///
/// The viewer's own figure is read on this device, so it moves the moment
/// their header's does; the others' are the newest each one's app sent
/// ([PangeaEventTypes.sessionXp]), read back once and then kept current
/// from sync. It also sends the viewer's own as it changes, so the other
/// learners' boards follow.
///
/// A learner whose app has sent nothing (a session played before the board,
/// or an older app) is filled in from the room: the totals their app saved
/// when they finished, else their messages, plus their goals. That leaves out
/// XP they earned practising in the chat, which only their own record holds.
class SessionXpBoard extends ChangeNotifier {
  /// How long the viewer's XP holds still before it is sent in the app, so a
  /// burst (a message's XP and the goal it earned) goes as one event.
  static const Duration defaultSendDelay = Duration(seconds: 3);

  final Room room;

  /// [defaultSendDelay], except in tests that wait it out on the real clock.
  final Duration sendDelay;

  /// The longest a changed figure waits for the XP to hold still, so a
  /// learner earning steadily still reaches the others every few seconds.
  Duration get _maxHold => sendDelay * 4;

  /// The longest wait between tries after failed sends.
  static const Duration _maxRetryDelay = Duration(minutes: 1);

  SessionXpBoard(this.room, {this.sendDelay = defaultSendDelay});

  final Map<String, SentSessionXp> _sent = {};

  /// What this device last sent, or what the server held for the viewer
  /// when the board loaded; nothing is sent before then.
  int? _lastSent;
  bool _loaded = false;
  bool _sending = false;
  bool _disposed = false;
  bool _loadFailed = false;
  Timer? _sendTimer;

  /// When the figure not yet sent first changed; null when none waits.
  DateTime? _pendingSince;

  /// The wait before the next try after a failed send; null when the last
  /// send went out.
  Duration? _retryDelay;
  StreamSubscription? _xpEvents;
  StreamSubscription? _roomState;

  /// The messages of learners filled in from them, by event id: each one's
  /// read once from the server when they first need it, then kept current
  /// from sync.
  final Map<String, Event> _messages = {};

  /// Learners whose messages have been read; until then one filled in from
  /// them shows no figure rather than a partial one.
  final Set<String> _messagesRead = {};

  /// Learners whose messages wait for the next read.
  final Set<String> _messagesToRead = {};

  /// Learners whose messages the read now out is reading.
  final Set<String> _messagesReading = {};

  /// How long the board waits for its chat to open the timeline that message
  /// counting reads through, before reporting it missing.
  static const Duration _timelineWait = Duration(seconds: 30);
  DateTime? _timelineMissingSince;
  Timer? _timelineRetry;

  /// Whether the others' figures could not be read back, or their messages
  /// counted. What arrives from now on still counts.
  bool get loadFailed => _loadFailed;

  Set<String> get _players => {
    for (final role in room.learnerRoles) role.userId,
  };

  /// The viewer's own session XP, as their goal header shows it; null where
  /// the header shows none.
  int? get ownXp => GoalHeaderSessionXp.shows(room)
      ? room.client.sessionXp(room, MissionXpCache.instance.creditedXpByRoom)
      : null;

  /// Every learner's line, highest first, those with no figure last.
  List<SessionXpEntry> get entries {
    final own = room.client.userID;
    final ownXp = this.ownXp;
    final entries = [
      for (final userId in _players)
        SessionXpEntry(
          userId: userId,
          xp:
              (userId == own ? ownXp : null) ??
              _sent[userId]?.xp ??
              _filledInXp(userId),
        ),
    ];
    entries.sort((a, b) {
      final byXp = (b.xp ?? -1).compareTo(a.xp ?? -1);
      return byXp != 0 ? byXp : a.userId.compareTo(b.userId);
    });
    return entries;
  }

  /// [userId]'s XP from the room, for a learner whose app sent none: their
  /// saved totals, else their messages, plus their goals. Null until their
  /// messages are read.
  int? _filledInXp(String userId) {
    final goalXp = room.goalXpOf(userId);
    final saved = room.savedLearnerXp(userId);
    if (saved != null) return saved + goalXp;
    if (!_messagesRead.contains(userId)) {
      _readMessagesOf(userId);
      return null;
    }
    final timeline = _timeline;
    if (timeline == null) return null;
    var xp = goalXp;
    for (final message in _messages.values) {
      if (message.senderId != userId) continue;
      xp += room.messageXp(message, timeline) ?? 0;
    }
    return xp;
  }

  /// The chat's open timeline, which message counting reads through. The
  /// board can start before the chat opens it, so it waits, and reports it
  /// missing only after [_timelineWait].
  Timeline? get _timeline {
    final timeline = room.timeline;
    if (timeline != null) {
      _timelineMissingSince = null;
      return timeline;
    }
    final since = _timelineMissingSince ??= DateTime.now();
    if (DateTime.now().difference(since) > _timelineWait) {
      ErrorHandler.logErrorOnce(
        key: 'session_xp_no_timeline:${room.id}',
        e: 'Session board has no timeline to count messages with',
        data: {'roomID': room.id},
      );
    } else if (!(_timelineRetry?.isActive ?? false)) {
      _timelineRetry = Timer(const Duration(seconds: 1), () {
        if (!_disposed) notifyListeners();
      });
    }
    return null;
  }

  /// Reads [userId]'s messages once, with any other learner who needs it in
  /// the same pass. Only a learner filled in from messages is read, so a
  /// board whose learners all have a sent or saved figure reads none.
  void _readMessagesOf(String userId) {
    if (_disposed ||
        _messagesRead.contains(userId) ||
        _messagesReading.contains(userId) ||
        !_messagesToRead.add(userId)) {
      return;
    }
    if (_messagesReading.isEmpty && _messagesToRead.length == 1) {
      // Out of the build that asked, and batched with the others it asks
      // for in the same frame.
      scheduleMicrotask(_readWaitingMessages);
    }
  }

  /// Reads every waiting learner's messages in one pass, then the learners
  /// who were asked for while it was out, in one more.
  Future<void> _readWaitingMessages() async {
    if (_disposed || _messagesToRead.isEmpty) return;
    _messagesReading.addAll(_messagesToRead);
    _messagesToRead.clear();
    final result = await room.sessionMessagesOf(_messagesReading);
    if (_disposed) return;
    final read = result.asValue?.value;
    if (read == null) _loadFailed = true;
    // Messages that arrived from sync while the read was out are kept.
    for (final message in read ?? const <Event>[]) {
      _messages.putIfAbsent(message.eventId, () => message);
    }
    _messagesRead.addAll(_messagesReading);
    _messagesReading.clear();
    notifyListeners();
    if (_messagesToRead.isNotEmpty) await _readWaitingMessages();
  }

  /// Reads back what each learner last sent, then keeps the board current.
  Future<void> start() async {
    MissionXpCache.instance.addListener(_onChanged);
    _xpEvents = room.client.onTimelineEvent.stream
        .where((event) => event.roomId == room.id)
        .listen(_onTimelineEvent);
    // Seats change who is on the board; goals awarded change the viewer's XP.
    _roomState = room.client.onRoomState.stream
        .where(
          (update) =>
              update.roomId == room.id &&
              {
                PangeaEventTypes.activityRole,
                PangeaEventTypes.orchestratorAwardedGoals,
                // A learner's saved totals fill them in.
                PangeaEventTypes.activitySummary,
              }.contains(update.state.type),
        )
        .listen((_) => _onChanged());

    final result = await room.newestSessionXp(_players);
    if (_disposed) return;
    final newest = result.asValue?.value;
    _loadFailed = newest == null;
    newest?.forEach(_keepIfNewer);
    _lastSent = _sent[room.client.userID]?.xp;
    _loaded = true;
    _onChanged();
  }

  void _onTimelineEvent(Event event) {
    switch (event.type) {
      case PangeaEventTypes.sessionXp:
        _onXpEvent(event);
      case EventTypes.Message:
        // A message counts once the server has it: before that it is a local
        // echo under a temporary id, or a send that failed.
        if (!_players.contains(event.senderId) ||
            !event.status.isSent ||
            event.relationshipType == RelationshipTypes.edit) {
          return;
        }
        _messages[event.eventId] = event;
        notifyListeners();
      case EventTypes.Redaction:
        if (_messages.remove(event.redacts) != null) notifyListeners();
      // A message's words can arrive after it.
      case PangeaEventTypes.representation:
        notifyListeners();
    }
  }

  void _onXpEvent(Event event) {
    if (!_players.contains(event.senderId)) return;
    final sent = SentSessionXp.fromEvent(event);
    if (sent == null) {
      room.reportMalformedSessionXp(event);
      return;
    }
    if (_keepIfNewer(event.senderId, sent)) notifyListeners();
  }

  bool _keepIfNewer(String userId, SentSessionXp sent) {
    final held = _sent[userId];
    if (held != null && !sent.sentAt.isAfter(held.sentAt)) return false;
    _sent[userId] = sent;
    return true;
  }

  void _onChanged() {
    if (_disposed) return;
    notifyListeners();
    _scheduleSend();
  }

  /// Sends the viewer's XP once it has held still for [sendDelay], or has
  /// waited [_maxHold], when it differs from what the others last got. After
  /// a failed send the retry keeps its own wait, which a change does not cut.
  void _scheduleSend() {
    if (!_loaded || _sending) return;
    final xp = ownXp;
    if (xp == null || xp == _lastSent) {
      _sendTimer?.cancel();
      _pendingSince = null;
      return;
    }
    if (_retryDelay != null && (_sendTimer?.isActive ?? false)) return;
    _sendTimer?.cancel();
    final now = DateTime.now();
    final untilMaxHold = _maxHold - now.difference(_pendingSince ??= now);
    var delay = untilMaxHold < sendDelay ? untilMaxHold : sendDelay;
    if (delay.isNegative) delay = Duration.zero;
    _sendTimer = Timer(delay, _send);
  }

  Future<void> _send() async {
    final xp = ownXp;
    if (_disposed || xp == null || xp == _lastSent) return;
    _sending = true;
    final result = await room.sendSessionXp(xp);
    _sending = false;
    if (_disposed) return;
    final error = result.asError?.error;
    if (error != null) {
      _retryAfter(error);
      return;
    }
    _lastSent = xp;
    _retryDelay = null;
    _pendingSince = null;
    // XP that moved while the send was out goes next.
    _scheduleSend();
  }

  /// Tries again after a failed send, waiting longer after each failure, and
  /// at least as long as a rate-limited server asks.
  void _retryAfter(Object error) {
    final previous = _retryDelay;
    var delay = previous == null ? sendDelay : previous * 2;
    if (delay > _maxRetryDelay) delay = _maxRetryDelay;
    final asked = error is MatrixException ? error.retryAfterMs : null;
    if (asked != null && Duration(milliseconds: asked) > delay) {
      delay = Duration(milliseconds: asked);
    }
    _retryDelay = delay;
    _sendTimer?.cancel();
    _sendTimer = Timer(delay, _send);
  }

  @override
  void dispose() {
    _disposed = true;
    _sendTimer?.cancel();
    _timelineRetry?.cancel();
    _xpEvents?.cancel();
    _roomState?.cancel();
    MissionXpCache.instance.removeListener(_onChanged);
    super.dispose();
  }
}
