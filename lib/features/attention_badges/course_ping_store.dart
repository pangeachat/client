import 'dart:async';

import 'package:flutter/foundation.dart';

import 'package:collection/collection.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/activity_sessions/activity_plan_repo.dart';
import 'package:fluffychat/features/activity_sessions/discovered_sessions_cache.dart';
import 'package:fluffychat/features/room_summaries/room_summary_extension.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/routes/chat/activity_sessions/course_ping_extension.dart';
import 'package:fluffychat/utils/stream_extension.dart';

/// A coursemate's ping: the activity and session it pointed at, and who sent
/// it. [senderId] names them rather than a display name: the ping event is
/// composed in the SENDER's locale with their localpart, so a surface that
/// shows who pinged resolves the name against the course's own member list
/// instead of reading it back out of the message body (#8944).
@immutable
class CoursePing {
  final String courseId;
  final String activityId;
  final String sessionRoomId;
  final String senderId;
  final String eventId;
  final DateTime sentAt;

  const CoursePing({
    required this.courseId,
    required this.activityId,
    required this.sessionRoomId,
    required this.senderId,
    required this.eventId,
    required this.sentAt,
  });

  /// Null for an event that is not a ping.
  static CoursePing? fromEvent(Event event) {
    final activityId = event.coursePingActivityId;
    final sessionRoomId = event.coursePingSessionRoomId;
    final courseId = event.roomId;
    if (activityId == null || sessionRoomId == null || courseId == null) {
      return null;
    }
    return CoursePing(
      courseId: courseId,
      activityId: activityId,
      sessionRoomId: sessionRoomId,
      senderId: event.senderId,
      eventId: event.eventId,
      sentAt: event.originServerTs,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is CoursePing && other.eventId == eventId;

  @override
  int get hashCode => eventId.hashCode;
}

/// The pings waiting for one account, per course: the one source the course's
/// number, the Catch up row, the activity's card and the map pin all read, so
/// a ping shows and clears in all of them together
/// (attention-badges.instructions.md, "When a badge clears").
///
/// A ping waits while it is unread and its session has a seat to take. The
/// course's read marker is what "read" means, so a cleared ping is cleared on
/// the learner's other devices too:
///
/// - [actOn] moves the marker to the ping the learner acted on, which clears
///   that ping and every older one in the course.
/// - A session with no seat left hides its ping here at once. The marker
///   moves past it only when no older ping still waits, since the marker
///   cannot skip one.
///
/// A session's seats are not in any sync the learner receives (they are not
/// in the room), so they are asked for: when a ping arrives, every
/// [seatCheckInterval] while one waits, and whenever the map's discovery pass
/// brings the session's preview anyway.
///
/// A failed read, seat request or marker move is tried again at the next
/// seat check and not at every sync, which would press a server that is
/// refusing.
///
/// Watches the client only while something listens.
class CoursePingStore extends ChangeNotifier {
  static final Expando<CoursePingStore> _stores = Expando();

  static CoursePingStore of(Client client) =>
      _stores[client] ??= CoursePingStore._(client);

  CoursePingStore._(this._client);

  final Client _client;

  /// How often the sessions of waiting pings are asked for their seats.
  @visibleForTesting
  static Duration seatCheckInterval = const Duration(minutes: 1);

  /// How long one course's read, or the seat request, may take: a request the
  /// server never answers must not hold the other courses' pings.
  @visibleForTesting
  static Duration readTimeout = const Duration(seconds: 30);

  /// The previews of the pinged sessions. Replaceable in tests.
  @visibleForTesting
  static Future<Map<String, RoomSummaryResponse>> Function(
    Client client,
    List<String> sessionRoomIds,
  )
  loadSessionSummaries = defaultLoadSessionSummaries;

  // Seats are the same in every language, so no summary language is asked for.
  static Future<Map<String, RoomSummaryResponse>> defaultLoadSessionSummaries(
    Client client,
    List<String> sessionRoomIds,
  ) => client.loadRoomSummaries(sessionRoomIds, l1Code: null);

  /// Per joined course, its unread pings, newest first, one per session.
  final Map<String, List<CoursePing>> _unread = {};

  /// Per pinged session, its latest preview; a null value is a session the
  /// server no longer has. No entry: not asked yet, so its ping stays hidden
  /// rather than drawing the learner to a session that may be full.
  final Map<String, RoomSummaryResponse?> _previews = {};

  /// Sessions seen with no seat to take. Kept: a ping that cleared stays
  /// cleared when a seat reopens.
  final Set<String> _noSeat = {};

  /// Per course, when the newest ping the learner acted on was sent. Clears
  /// it and the older ones here before the read marker's round trip, and
  /// when that request fails.
  final Map<String, DateTime> _actedUpTo = {};

  /// Pings the read marker was already moved to.
  final Set<String> _markedReadEventIds = {};

  /// Pings whose marker move failed, by event id.
  final Map<String, CoursePing> _markRetry = {};

  /// Courses whose last read failed.
  final Set<String> _readFailed = {};

  /// Sessions one seat answer left out. One more makes a session gone: a
  /// single answer can leave a room out when the server fails to read it, and
  /// a ping cleared for a gone session is cleared on every device.
  final Set<String> _missingOnce = {};

  /// Sessions whose page the learner opened, and when. A ping for one that
  /// was sent before then and is read within [openedSessionWindow] is acted
  /// on, once: a tapped push opens the session before the ping's own message
  /// has synced. A ping sent after the opening is a new one and waits.
  final Map<String, DateTime> _openedSessions = {};

  @visibleForTesting
  static Duration openedSessionWindow = const Duration(minutes: 2);

  /// Pings whose own push the learner tapped, by event id: acted on when
  /// read, whatever the device's clock says.
  final Set<String> _tappedPingEventIds = {};

  /// Per activity, the last ping acted on and when. A Catch up row or a
  /// tapped push acts before the page it opens does, and that page still
  /// needs the ping to point at its session.
  final Map<String, (CoursePing, DateTime)> _lastActed = {};

  /// Sessions whose last preview named no member. Asked again at the next
  /// seat check.
  final Set<String> _unreadablePreview = {};

  /// How far ahead of the device's clock the server's may be for a ping
  /// still to count as sent before its session was opened.
  static const Duration _clockAllowance = Duration(seconds: 30);

  Map<String, List<CoursePing>> _waiting = const {};

  /// Courses to read at the next refresh: those changed since the last one.
  /// Null until the first refresh, which reads every course.
  Set<String>? _courseIdsToRead;

  StreamSubscription? _changesSubscription;
  StreamSubscription? _refreshSubscription;
  Timer? _seatCheckTimer;
  Future<void>? _refreshing;
  bool _refreshAgain = false;
  bool _checkEverySeatNext = false;

  /// The last seat request failed.
  bool _seatCheckFailed = false;

  /// The newest ping waiting in [courseId], or null.
  CoursePing? pingOf(String courseId) => _waiting[courseId]?.firstOrNull;

  /// How many pings wait in [courseId], one per pinged session.
  int countOf(String courseId) => _waiting[courseId]?.length ?? 0;

  /// The activities a waiting ping points at, across every course.
  Set<String> get pingedActivityIds => {
    for (final pings in _waiting.values)
      for (final ping in pings) ping.activityId,
  };

  /// Puts [pings] in the store as waiting, for a widget test that draws
  /// them. The store reads nothing after it.
  @visibleForTesting
  void debugSetWaiting(List<CoursePing> pings) {
    _fixedForTest = true;
    _waiting = pings.groupListsBy((ping) => ping.courseId);
    notifyListeners();
  }

  bool _fixedForTest = false;

  @override
  void addListener(VoidCallback listener) {
    if (!hasListeners) _start();
    super.addListener(listener);
  }

  @override
  void removeListener(VoidCallback listener) {
    super.removeListener(listener);
    if (!hasListeners) _stop();
  }

  void _start() {
    if (_fixedForTest) return;
    _courseIdsToRead = null;
    final roomUpdates = _client.onSync.stream.where((s) => s.hasRoomUpdate);
    _changesSubscription = roomUpdates.listen((update) {
      _courseIdsToRead?.addAll(update.rooms?.join?.keys ?? const <String>[]);
    });
    _refreshSubscription = roomUpdates
        .rateLimit(const Duration(seconds: 1))
        .listen((_) => unawaited(refresh()));
    DiscoveredSessionsCache.instance.addListener(_onSessionsDiscovered);
    // A session whose plan had not loaded reads as open until it does.
    ActivityPlanRepo.instance.addListener(_publish);
    // A refresh from before the last stop ends without reading on; the new
    // one starts once it has.
    final ending = _refreshing;
    if (ending == null) {
      unawaited(refresh());
    } else {
      unawaited(
        ending.whenComplete(() {
          if (hasListeners) unawaited(refresh());
        }),
      );
    }
  }

  void _stop() {
    if (_fixedForTest) return;
    _changesSubscription?.cancel();
    _refreshSubscription?.cancel();
    _seatCheckTimer?.cancel();
    // A read still out is given up, and the refresh it was part of ends:
    // nothing is waiting for either.
    _stops++;
    for (final giveUp in _readsOut.toList()) {
      giveUp(const _StoppedWatching());
    }
    _changesSubscription = null;
    _refreshSubscription = null;
    _seatCheckTimer = null;
    DiscoveredSessionsCache.instance.removeListener(_onSessionsDiscovered);
    ActivityPlanRepo.instance.removeListener(_publish);
  }

  /// The learner opened [activityId]: its newest waiting ping, and every
  /// older ping in the same course, is cleared. [courseId] is the course it
  /// was opened in; without one (the world map) every course's ping for the
  /// activity is acted on. [sessionRoomId] is the session the page was opened
  /// on, if any: a ping for it that is read only later is acted on too.
  /// [pingEventId] is the ping whose own push was tapped.
  /// Returns the newest ping acted on, now or a moment ago by whatever led
  /// here, so the page the learner opened can still point at the session it
  /// named.
  ///
  /// A ping already hidden, its session full or gone, is not acted on: it
  /// would take a course's older, still waiting pings with it.
  Future<CoursePing?> actOn(
    String activityId, {
    String? courseId,
    String? sessionRoomId,
    String? pingEventId,
  }) async {
    if (sessionRoomId != null) _openedSessions[sessionRoomId] = DateTime.now();
    if (pingEventId != null) _tappedPingEventIds.add(pingEventId);
    // A turn later, since a page calls this as it is being built.
    await null;
    if (_fixedForTest) return _actOnFixed(activityId, courseId);
    // What is known is acted on at once: a read under way can wait on
    // another session's seats for as long as [readTimeout].
    var newest = _actOnKnown(activityId, courseId);
    // Then again after the first read, or one under way, so pings not yet
    // known are too. Twice: the first may be a read that a stop ended early.
    for (var i = 0; i < 2; i++) {
      if (_courseIdsToRead != null && _refreshing == null) break;
      await (_refreshing ?? refresh());
      final later = _actOnKnown(activityId, courseId);
      if (later != null &&
          (newest == null || later.sentAt.isAfter(newest.sentAt))) {
        newest = later;
      }
    }
    if (newest != null) return newest;
    final (last, actedAt) = _lastActed[activityId] ?? (null, null);
    if (last == null ||
        actedAt == null ||
        (courseId != null && last.courseId != courseId) ||
        DateTime.now().difference(actedAt) > openedSessionWindow) {
      return null;
    }
    return last;
  }

  /// In a widget test: [debugSetWaiting]'s pings clear when acted on.
  CoursePing? _actOnFixed(String activityId, String? courseId) {
    final acted = [
      for (final MapEntry(key: course, value: pings) in _waiting.entries)
        if (courseId == null || course == courseId)
          ...pings.where((ping) => ping.activityId == activityId),
    ];
    if (acted.isEmpty) return null;
    _waiting = {
      for (final MapEntry(key: course, value: pings) in _waiting.entries)
        if (pings.any((ping) => !acted.contains(ping)))
          course: [
            for (final ping in pings)
              if (!acted.contains(ping)) ping,
          ],
    };
    notifyListeners();
    return acted.first;
  }

  CoursePing? _actOnKnown(String activityId, String? courseId) {
    CoursePing? newest;
    for (final MapEntry(key: course, value: pings) in _unread.entries) {
      if (courseId != null && course != courseId) continue;
      final ping = pings.firstWhereOrNull(
        (p) => p.activityId == activityId && !_actedOn(p) && _hasSeat(p),
      );
      if (ping == null) continue;
      _act(ping);
      if (newest == null || ping.sentAt.isAfter(newest.sentAt)) newest = ping;
    }
    if (newest != null) _publish();
    return newest;
  }

  void _act(CoursePing ping) {
    _actedUpTo[ping.courseId] = ping.sentAt;
    _lastActed[ping.activityId] = (ping, DateTime.now());
    unawaited(_markRead(ping));
  }

  /// Reads what changed and republishes. One at a time: a call during a
  /// refresh runs once more after it.
  Future<void> refresh() {
    if (_fixedForTest) return Future.value();
    final running = _refreshing;
    if (running != null) {
      _refreshAgain = true;
      return running;
    }
    return _refreshing = _refreshUntilSettled().whenComplete(
      () => _refreshing = null,
    );
  }

  Future<void> _refreshUntilSettled() async {
    final stops = _stops;
    do {
      _refreshAgain = false;
      final toRead = _courseIdsToRead;
      _courseIdsToRead = {};
      final checkEverySeat = _checkEverySeatNext;
      _checkEverySeatNext = false;
      if (checkEverySeat) {
        _seatCheckFailed = false;
        for (final ping in _markRetry.values.toList()) {
          // Out of the list while its request is out, so that the next
          // check does not send a second one alongside it.
          _markRetry.remove(ping.eventId);
          _markedReadEventIds.remove(ping.eventId);
          unawaited(_markRead(ping));
        }
      }

      final joined = _client.rooms
          .where((room) => room.isSpace && room.membership == Membership.join)
          .toList();
      final joinedIds = {for (final course in joined) course.id};
      _unread.removeWhere((id, _) => !joinedIds.contains(id));
      _actedUpTo.removeWhere((id, _) => !joinedIds.contains(id));
      _readFailed.removeWhere((id) => !joinedIds.contains(id));
      _markRetry.removeWhere((_, ping) => !joinedIds.contains(ping.courseId));

      for (final course in joined) {
        // A course whose read failed is read again when it changes, and
        // otherwise at the next seat check.
        final read =
            toRead == null ||
            toRead.contains(course.id) ||
            (checkEverySeat && _readFailed.contains(course.id));
        if (!read) continue;
        // Signed out while reading: the rest would only fail.
        if (!_client.isLogged()) return;
        try {
          _unread[course.id] = await _withinReadTimeout(_readUnread(course));
          _readFailed.remove(course.id);
        } catch (e, s) {
          // silent-ok: sign-out landed while this course was being read.
          if (!_client.isLogged()) return;
          _readFailed.add(course.id);
          // silent-ok: the store stopped watching, which ends this refresh;
          // the course is read when something watches again.
          if (e is _StoppedWatching) return;
          // Its pings stay as they were, and it is read again at the next
          // seat check. A course that keeps failing is reported once.
          unawaited(
            ErrorHandler.logErrorOnce(
              key: 'course-ping-read-${course.id}',
              e: e,
              s: s,
              data: {'roomId': course.id},
            ),
          );
        }
      }

      final pinged = {
        for (final pings in _unread.values)
          for (final ping in pings) ping.sessionRoomId,
      };
      _previews.removeWhere((id, _) => !pinged.contains(id));
      _noSeat.removeWhere((id) => !pinged.contains(id));
      _missingOnce.removeWhere((id) => !pinged.contains(id));
      _unreadablePreview.removeWhere((id) => !pinged.contains(id));
      if (!_seatCheckFailed) {
        await _checkSeats(
          pinged.where(
            (id) =>
                !_noSeat.contains(id) &&
                (checkEverySeat ||
                    (!_previews.containsKey(id) &&
                        !_missingOnce.contains(id) &&
                        !_unreadablePreview.contains(id))),
          ),
        );
      }
      // Stopped while the seats were asked for: what is known is kept, and
      // nothing more is started.
      if (stops != _stops) return;
      _publish();
    } while (_refreshAgain);
    _scheduleSeatCheck();
  }

  /// The reads still out, each as the call that gives it up.
  final Set<void Function(Object reason)> _readsOut = {};

  /// How many times the store has stopped watching.
  int _stops = 0;

  /// [read], given up after [readTimeout] or when the store stops watching.
  /// `Future.timeout` would leave its timer running after the store stopped.
  Future<T> _withinReadTimeout<T>(Future<T> read) {
    final result = Completer<T>();
    void giveUp(Object reason) {
      if (!result.isCompleted) result.completeError(reason);
    }

    final timer = Timer(
      readTimeout,
      () => giveUp(TimeoutException('course ping read', readTimeout)),
    );
    _readsOut.add(giveUp);
    read
        .then(
          (value) {
            if (!result.isCompleted) result.complete(value);
          },
          onError: (Object e, StackTrace s) {
            if (!result.isCompleted) result.completeError(e, s);
          },
        )
        .whenComplete(() {
          timer.cancel();
          _readsOut.remove(giveUp);
        });
    return result.future.whenComplete(() {
      timer.cancel();
      _readsOut.remove(giveUp);
    });
  }

  Future<List<CoursePing>> _readUnread(Room course) async {
    // The read marker is only in memory once the room's stored state is.
    if (course.partial) await course.postLoad();
    return [
      for (final event in await course.loadUnreadCoursePingEvents())
        ?CoursePing.fromEvent(event),
    ];
  }

  Future<void> _checkSeats(Iterable<String> sessionRoomIds) async {
    final ids = sessionRoomIds.toList();
    if (ids.isEmpty || !_client.isLogged()) return;
    try {
      // A session closed to new members still has a seat for its invitee.
      final summaries = _client.openToInvitees(
        await _withinReadTimeout(loadSessionSummaries(_client, ids)),
      );
      for (final id in ids) {
        final summary = summaries[id];
        if (summary != null) {
          _missingOnce.remove(id);
          _keepPreview(id, summary);
        } else if (!_missingOnce.add(id)) {
          // Left out twice: the server no longer has it.
          _previews[id] = null;
        }
      }
    } catch (e, s) {
      // silent-ok: sign-out landed while the request was out, or the store
      // stopped watching.
      if (!_client.isLogged() || e is _StoppedWatching) return;
      // What was known stays, and the next seat check asks again.
      _seatCheckFailed = true;
      unawaited(
        ErrorHandler.logErrorOnce(
          key: 'course-ping-seats',
          e: e,
          s: s,
          data: {'sessionRoomIds': ids},
        ),
      );
    }
  }

  /// A preview that names no member at all is the server failing to read the
  /// room, not an empty session: an abandoned one still lists who left. What
  /// was known is kept, and the next seat check asks again.
  void _keepPreview(String sessionRoomId, RoomSummaryResponse preview) {
    if (preview.membershipSummary.isNotEmpty) {
      _unreadablePreview.remove(sessionRoomId);
      _previews[sessionRoomId] = preview;
      return;
    }
    _unreadablePreview.add(sessionRoomId);
    unawaited(
      ErrorHandler.logErrorOnce(
        key: 'course-ping-preview-no-members',
        e: StateError('A pinged session\'s preview names no member'),
        data: {'sessionRoomId': sessionRoomId},
      ),
    );
  }

  /// The map's discovery pass previews every open session it finds, which
  /// often includes a pinged one: its seats are then known without a request.
  void _onSessionsDiscovered() {
    final discovered = DiscoveredSessionsCache.instance.byActivityId;
    for (final pings in _unread.values) {
      for (final ping in pings) {
        final preview = discovered[ping.activityId]?[ping.sessionRoomId];
        if (preview != null) _keepPreview(ping.sessionRoomId, preview);
      }
    }
    _publish();
  }

  /// Keeps one seat check ahead while there is something to ask. A check
  /// already ahead is left alone: restarting it at each refresh would put it
  /// off for as long as the account keeps syncing.
  void _scheduleSeatCheck() {
    final somethingToAsk =
        _readFailed.isNotEmpty ||
        _markRetry.isNotEmpty ||
        _unread.values.any(
          (pings) => pings.any(
            (p) => !_actedOn(p) && !_noSeat.contains(p.sessionRoomId),
          ),
        );
    if (!somethingToAsk || !hasListeners) {
      _seatCheckTimer?.cancel();
      _seatCheckTimer = null;
      return;
    }
    _seatCheckTimer ??= Timer(seatCheckInterval, () {
      _seatCheckTimer = null;
      _checkEverySeatNext = true;
      unawaited(refresh());
    });
  }

  bool _actedOn(CoursePing ping) {
    final upTo = _actedUpTo[ping.courseId];
    return upTo != null && !ping.sentAt.isAfter(upTo);
  }

  /// Whether [ping]'s session has a seat the learner could take. Once it has
  /// none, it never has one again here.
  bool _hasSeat(CoursePing ping) {
    final id = ping.sessionRoomId;
    if (_noSeat.contains(id)) return false;
    if (!_previews.containsKey(id)) return false;
    final preview = _previews[id];
    final open =
        preview != null &&
        preview.isActivityOpenToJoin &&
        // The learner holding a seat there has nothing left to take.
        _client.getRoomById(id)?.membership != Membership.join;
    if (!open) _noSeat.add(id);
    return open;
  }

  void _publish() {
    if (_fixedForTest) return;
    final now = DateTime.now();
    _openedSessions.removeWhere(
      (_, openedAt) => now.difference(openedAt) > openedSessionWindow,
    );
    final waiting = <String, List<CoursePing>>{};
    for (final MapEntry(key: course, value: pings) in _unread.entries) {
      final opened = pings.firstWhereOrNull((ping) {
        final openedAt = _openedSessions[ping.sessionRoomId];
        final openedBeforeRead =
            _tappedPingEventIds.contains(ping.eventId) ||
            (openedAt != null &&
                !ping.sentAt.isAfter(openedAt.add(_clockAllowance)));
        return openedBeforeRead && !_actedOn(ping) && _hasSeat(ping);
      });
      if (opened != null) {
        _tappedPingEventIds.remove(opened.eventId);
        _openedSessions.remove(opened.sessionRoomId);
        _act(opened);
      }

      final stillWaiting = [
        for (final ping in pings)
          if (!_actedOn(ping) && _hasSeat(ping)) ping,
      ];
      if (stillWaiting.isNotEmpty) waiting[course] = stillWaiting;

      // The oldest pings, up to the first that still waits or is not yet
      // known: with no seat left they are over, on every device.
      final over = pings.reversed
          .takeWhile((ping) => _noSeat.contains(ping.sessionRoomId))
          .lastOrNull;
      if (over != null && !_actedOn(over)) unawaited(_markRead(over));
    }
    if (const DeepCollectionEquality().equals(waiting, _waiting)) return;
    _waiting = waiting;
    notifyListeners();
    _scheduleSeatCheck();
  }

  Future<void> _markRead(CoursePing ping) async {
    if (!_markedReadEventIds.add(ping.eventId)) return;
    final course = _client.getRoomById(ping.courseId);
    if (course == null) {
      _markRetry.remove(ping.eventId);
      return;
    }
    try {
      await course.setReadMarker(ping.eventId);
      _markRetry.remove(ping.eventId);
    } catch (e, s) {
      // silent-ok: sign-out landed while the request was out.
      if (!_client.isLogged()) return;
      // The ping stays cleared on this device, and the move is tried again
      // at the next seat check. One that keeps failing is reported once.
      _markRetry[ping.eventId] = ping;
      _scheduleSeatCheck();
      unawaited(
        ErrorHandler.logErrorOnce(
          key: 'course-ping-mark-read-${ping.eventId}',
          e: e,
          s: s,
          data: {'eventId': ping.eventId, 'roomId': ping.courseId},
        ),
      );
    }
  }
}

/// Why a read was given up when the store stopped watching.
class _StoppedWatching implements Exception {
  const _StoppedWatching();
}
