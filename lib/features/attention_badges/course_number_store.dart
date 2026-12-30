import 'dart:async';

import 'package:flutter/foundation.dart';

import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/analytics/client_analytics_extension.dart';
import 'package:fluffychat/features/analytics_access/analytics_request_extension.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/pangea/extensions/pangea_room_extension.dart';
import 'package:fluffychat/routes/chat/activity_sessions/course_ping_extension.dart';
import 'package:fluffychat/utils/stream_extension.dart';

/// The course's number of every course of one account: how many things wait
/// in each (attention-badges.instructions.md). One per client, so the rail,
/// the phone bar and the Courses list read the same numbers from one load, and
/// a list that reorders moves no state with it.
///
/// A course's number counts its unread pings (one per pinged session), the
/// invitation to it, the admins asking for the learner's analytics and, for an
/// admin, the people asking to join. Requests are counted as the course page
/// lists them. Pings are counted until read: one whose session has since
/// filled still counts until the course is opened (#10326).
///
/// Watches the client only while something listens.
class CourseNumberStore extends ChangeNotifier {
  static final Expando<CourseNumberStore> _stores = Expando();

  static CourseNumberStore of(Client client) =>
      _stores[client] ??= CourseNumberStore._(client);

  CourseNumberStore._(this._client);

  final Client _client;

  Map<String, int> _numbers = const {};
  final Map<String, int> _unreadPings = {};

  /// Per admin course, the people asking to join, counted when the course
  /// changes: the count walks the whole member list.
  final Map<String, int> _joinRequests = {};

  /// Admin courses whose member list has loaded: a join request is only in
  /// memory once it has. The room objects themselves and not their ids: a
  /// cleared cache brings the same course back as a new object with nothing
  /// loaded.
  final Set<Room> _memberListsLoaded = Set.identity();

  /// The learner's analytics rooms whose requests have been loaded.
  final Set<Room> _analyticsRoomsLoaded = Set.identity();

  /// How long a room whose read failed waits before it is read again.
  @visibleForTesting
  static Duration retryDelay = const Duration(seconds: 30);

  /// How long one room's read may take. A request the server never answers
  /// would otherwise hold every other course's number: the reads run one
  /// after another, and the app's own request limit is half an hour.
  @visibleForTesting
  static Duration readTimeout = const Duration(seconds: 30);

  static Duration get _shortestRetryWait =>
      retryDelay < const Duration(seconds: 1)
      ? retryDelay
      : const Duration(seconds: 1);

  /// Per room whose read failed, when it may be read again.
  final Map<String, DateTime> _retryAt = {};
  Timer? _retryTimer;

  /// Rooms to read at the next refresh: those changed since the last one and
  /// those whose read failed in it. Null until the first refresh, which reads
  /// every room.
  Set<String>? _roomIdsToRead;

  StreamSubscription? _changesSubscription;
  StreamSubscription? _refreshSubscription;
  Future<void>? _refreshing;
  bool _refreshAgain = false;

  int numberOf(Room course) => _numbers[course.id] ?? 0;

  int sumOf(Iterable<Room> courses) =>
      courses.fold(0, (sum, course) => sum + numberOf(course));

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
    _roomIdsToRead = null;
    _joinRequests.clear();
    _retryAt.clear();
    _analyticsRoomsLoaded.clear();
    final roomUpdates = _client.onSync.stream.where((s) => s.hasRoomUpdate);
    _changesSubscription = roomUpdates.listen((update) {
      final changed = update.rooms?.join?.keys ?? const <String>[];
      _roomIdsToRead?.addAll(changed);
      // Something new in a room is worth asking for at once.
      changed.forEach(_retryAt.remove);
    });
    _refreshSubscription = roomUpdates
        .rateLimit(const Duration(seconds: 1))
        .listen((_) => unawaited(refresh()));
    // What memory already holds, at once; the reads below fill in the rest.
    for (final course in _courses.where((course) => course.isRoomAdmin)) {
      _joinRequests[course.id] = course.knockingUsers.length;
    }
    _numbers = _count();
    unawaited(refresh());
  }

  void _stop() {
    _changesSubscription?.cancel();
    _refreshSubscription?.cancel();
    _retryTimer?.cancel();
    _retryTimer = null;
    _changesSubscription = null;
    _refreshSubscription = null;
  }

  Iterable<Room> get _courses => _client.rooms.where((room) => room.isSpace);

  /// Reads what changed and recounts. One at a time: a call during a refresh
  /// runs once more after it.
  Future<void> refresh() {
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
    do {
      _refreshAgain = false;
      final toRead = _roomIdsToRead;
      final retry = _roomIdsToRead = {};
      bool needsRead(Room room) => toRead?.contains(room.id) ?? true;

      final joined = _courses
          .where((course) => course.membership == Membership.join)
          .toList();
      final joinedIds = {for (final course in joined) course.id};
      for (final kept in [_unreadPings, _joinRequests]) {
        kept.removeWhere((id, _) => !joinedIds.contains(id));
      }
      _memberListsLoaded.removeWhere(
        (room) => !joined.any((current) => identical(current, room)),
      );
      final analyticsRooms = _client.allMyAnalyticsRooms;
      final analyticsRoomIds = {for (final room in analyticsRooms) room.id};
      _analyticsRoomsLoaded.removeWhere(
        (room) => !analyticsRooms.any((current) => identical(current, room)),
      );
      // A room the learner has left is not read again.
      _retryAt.removeWhere(
        (id, _) => !joinedIds.contains(id) && !analyticsRoomIds.contains(id),
      );

      // Whether the learner runs a course is only known once its stored
      // state is in memory.
      await _readEach(
        joined.where((c) => c.partial),
        (course) => course.postLoad(),
        retry,
      );

      // A learner's courses before the ones they run: a ping matters for
      // minutes, and an admin course's member list can wait on the server.
      await _readEach(
        joined.where((c) => !c.isRoomAdmin && needsRead(c)),
        _readPings,
        retry,
      );
      _recount();

      await _readEach(
        joined.where(
          (c) =>
              c.isRoomAdmin &&
              (needsRead(c) || !_memberListsLoaded.contains(c)),
        ),
        (course) async {
          // Pings first, and counted course by course: they are on the
          // device, and must not wait on a member list the server is slow
          // to send or fails to send.
          // Neither waits on the other's failure: the requests are counted
          // when the pings cannot be read.
          try {
            if (needsRead(course)) {
              await _readPings(course);
              _recount();
            }
          } finally {
            if (!_memberListsLoaded.contains(course)) {
              await course.loadMemberList();
              _memberListsLoaded.add(course);
            }
            _joinRequests[course.id] = course.knockingUsers.length;
            _recount();
          }
        },
        retry,
      );

      // Once per room: after it, a new request reaches memory with the
      // update that brings it.
      await _readEach(
        analyticsRooms.where((r) => !_analyticsRoomsLoaded.contains(r)),
        (analyticsRoom) async {
          await analyticsRoom.loadAnalyticsRequests();
          _analyticsRoomsLoaded.add(analyticsRoom);
        },
        retry,
      );
      _recount();
    } while (_refreshAgain && hasListeners);
    _scheduleRetry();
  }

  /// Reads the rooms whose read failed once the first of them may be read
  /// again: nothing else would, in an account where no room changes.
  void _scheduleRetry() {
    _retryTimer?.cancel();
    _retryTimer = null;
    if (_retryAt.isEmpty || !hasListeners) return;
    final first = _retryAt.values.reduce((a, b) => a.isBefore(b) ? a : b);
    // Never at once: an entry that a refresh cannot clear must not make a
    // loop of refreshes.
    final wait = first.difference(DateTime.now());
    _retryTimer = Timer(
      wait > _shortestRetryWait ? wait : _shortestRetryWait,
      () => unawaited(refresh()),
    );
  }

  Future<void> _readPings(Room course) async {
    _unreadPings[course.id] =
        (await course.loadUnreadCoursePingEvents()).length;
  }

  /// Runs [read] on each of [rooms]. One room's failure leaves the others'
  /// reads alone, and puts that room in [retry] for a later refresh.
  Future<void> _readEach(
    Iterable<Room> rooms,
    Future<void> Function(Room room) read,
    Set<String> retry,
  ) async {
    final now = DateTime.now();
    for (final room in rooms.toList()) {
      // Signed out while reading: the rest would only fail.
      if (!_client.isLogged()) return;
      final retryAt = _retryAt[room.id];
      if (retryAt != null && now.isBefore(retryAt)) {
        retry.add(room.id);
        continue;
      }
      try {
        await read(room).timeout(readTimeout);
        _retryAt.remove(room.id);
      } catch (e, s) {
        // silent-ok: sign-out landed while this room was being read, so the
        // request went out with no token (CLIENT-F0R); nothing in code can
        // fix it.
        if (!_client.isLogged()) return;
        // Its part of the number stays as it was until then. A server that
        // is refusing requests is not asked again at once, and a room that
        // keeps failing is reported once.
        retry.add(room.id);
        _retryAt[room.id] = DateTime.now().add(retryDelay);
        unawaited(
          ErrorHandler.logErrorOnce(
            key: 'course-number-read-${room.id}',
            e: e,
            s: s,
            data: {'roomId': room.id},
          ),
        );
      }
    }
  }

  void _recount() {
    final numbers = _count();
    if (mapEquals(numbers, _numbers)) return;
    _numbers = numbers;
    notifyListeners();
  }

  Map<String, int> _count() {
    final analyticsRooms = _client.allMyAnalyticsRooms;
    return {
      for (final course in _courses)
        if (course.membership == Membership.invite)
          // Nothing else can wait in a course the learner is not in yet.
          course.id: 1
        else if (course.membership == Membership.join)
          course.id:
              (_unreadPings[course.id] ?? 0) +
              // Only an admin can answer a request to join.
              (course.isRoomAdmin ? _joinRequests[course.id] ?? 0 : 0) +
              course.analyticsRequestsAmong(analyticsRooms).length,
    };
  }
}
