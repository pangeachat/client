import 'dart:async';

import 'package:flutter/foundation.dart';

import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/activity_sessions/activity_summary_room_extension.dart';
import 'package:fluffychat/features/activity_sessions/session_xp_room_extension.dart';
import 'package:fluffychat/features/quests/mission_xp_cache.dart';
import 'package:fluffychat/features/quests/quests_client_extension.dart';
import 'package:fluffychat/routes/chat/activity_sessions/goal_header_session_xp.dart';
import 'package:fluffychat/routes/chat/activity_sessions/session_xp_entry.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';

/// The session board (#9930): each learner's XP in this session, highest
/// first, as their own goal header shows it. The bot holds no line.
///
/// The viewer's own figure is read on this device, so it moves the moment
/// their header's does; the others' are the newest each one's app sent
/// ([PangeaEventTypes.sessionXp]), read back once and then kept current
/// from sync. It also sends the viewer's own as it changes, so the other
/// learners' boards follow.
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

  /// Whether the others' figures could not be read back. The ones they send
  /// from now on still arrive.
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
          xp: userId == own ? ownXp : _sent[userId]?.xp,
        ),
    ];
    entries.sort((a, b) {
      final byXp = (b.xp ?? -1).compareTo(a.xp ?? -1);
      return byXp != 0 ? byXp : a.userId.compareTo(b.userId);
    });
    return entries;
  }

  /// Reads back what each learner last sent, then keeps the board current.
  Future<void> start() async {
    MissionXpCache.instance.addListener(_onChanged);
    _xpEvents = room.client.onTimelineEvent.stream
        .where(
          (event) =>
              event.roomId == room.id &&
              event.type == PangeaEventTypes.sessionXp,
        )
        .listen(_onXpEvent);
    // Seats change who is on the board; goals awarded change the viewer's XP.
    _roomState = room.client.onRoomState.stream
        .where(
          (update) =>
              update.roomId == room.id &&
              {
                PangeaEventTypes.activityRole,
                PangeaEventTypes.orchestratorAwardedGoals,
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
    _xpEvents?.cancel();
    _roomState?.cancel();
    MissionXpCache.instance.removeListener(_onChanged);
    super.dispose();
  }
}
