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
  /// memory once it has.
  final Set<String> _memberListsLoaded = {};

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
    final roomUpdates = _client.onSync.stream.where((s) => s.hasRoomUpdate);
    _changesSubscription = roomUpdates.listen(
      (update) => _roomIdsToRead?.addAll(update.rooms?.join?.keys ?? const []),
    );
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
      _memberListsLoaded.removeWhere((id) => !joinedIds.contains(id));

      // Pings first: a ping matters for minutes, and the lists below can
      // each wait on the server.
      for (final course in joined.where(needsRead)) {
        _unreadPings[course.id] = (await course.unreadCoursePingEvents).length;
      }
      _recount();

      await _readEach(
        _client.allMyAnalyticsRooms.where(needsRead),
        (analyticsRoom) => analyticsRoom.loadAnalyticsRequests(),
        retry,
      );
      await _readEach(
        joined.where(
          (course) =>
              course.isRoomAdmin &&
              (needsRead(course) || !_memberListsLoaded.contains(course.id)),
        ),
        (course) async {
          if (!_memberListsLoaded.contains(course.id)) {
            await course.requestParticipants(
              [Membership.join, Membership.invite, Membership.knock],
              false,
              true,
            );
            _memberListsLoaded.add(course.id);
          }
          _joinRequests[course.id] = course.knockingUsers.length;
        },
        retry,
      );
      _recount();
    } while (_refreshAgain && hasListeners);
  }

  /// Runs [read] on each of [rooms]. One room's failure leaves the others'
  /// reads alone, and puts that room in [retry] for the next refresh.
  Future<void> _readEach(
    Iterable<Room> rooms,
    Future<void> Function(Room room) read,
    Set<String> retry,
  ) async {
    for (final room in rooms.toList()) {
      try {
        await read(room);
      } catch (e, s) {
        // Its part of the number stays as it was until then.
        retry.add(room.id);
        ErrorHandler.logError(e: e, s: s, data: {'roomId': room.id});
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
              (_joinRequests[course.id] ?? 0) +
              course.analyticsRequestsAmong(analyticsRooms).length,
    };
  }
}
