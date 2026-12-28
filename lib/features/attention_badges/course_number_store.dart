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

  /// Admin courses whose member list has been requested: a join request is
  /// only in memory once it has.
  final Set<String> _memberListsRequested = {};

  /// Rooms changed since the last refresh; null until the first one, which
  /// reads every course.
  Set<String>? _changedRoomIds;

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
    _changedRoomIds = null;
    final roomUpdates = _client.onSync.stream.where((s) => s.hasRoomUpdate);
    _changesSubscription = roomUpdates.listen(
      (update) => _changedRoomIds?.addAll(update.rooms?.join?.keys ?? const []),
    );
    _refreshSubscription = roomUpdates
        .rateLimit(const Duration(seconds: 1))
        .listen((_) => unawaited(refresh()));
    // What memory already holds, at once; the reads below fill in the rest.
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
      final changed = _changedRoomIds;
      _changedRoomIds = {};
      try {
        await _load(changed);
      } catch (e, s) {
        // The numbers stay as they were; the next update reads again.
        ErrorHandler.logError(e: e, s: s, data: {});
      }
      final numbers = _count();
      if (!mapEquals(numbers, _numbers)) {
        _numbers = numbers;
        notifyListeners();
      }
    } while (_refreshAgain && hasListeners);
  }

  /// Brings into memory what the count reads, for the rooms among
  /// [changedRoomIds], or for all of them when it is null.
  Future<void> _load(Set<String>? changedRoomIds) async {
    bool changed(Room room) =>
        changedRoomIds == null || changedRoomIds.contains(room.id);

    final analyticsRooms = _client.allMyAnalyticsRooms;
    final changedAnalyticsRooms = analyticsRooms.where(changed).toList();
    for (final analyticsRoom in changedAnalyticsRooms) {
      await analyticsRoom.loadAnalyticsRequests();
    }

    final joined = _courses
        .where((course) => course.membership == Membership.join)
        .toList();
    _unreadPings.removeWhere((id, _) => !joined.any((c) => c.id == id));
    for (final course in joined) {
      // Whoever asked is shown by name, from the course's member list. A new
      // admin of the course can make an old request count.
      for (final analyticsRoom
          in changed(course) ? analyticsRooms : changedAnalyticsRooms) {
        await Future.wait(
          analyticsRoom
              .askedOnRecordFor(course)
              .map((id) => course.requestUser(id, ignoreErrors: true)),
        );
      }
      if (course.isRoomAdmin && _memberListsRequested.add(course.id)) {
        await course.requestParticipants(
          [Membership.join, Membership.invite, Membership.knock],
          false,
          true,
        );
      }
      if (changed(course)) {
        _unreadPings[course.id] = (await course.unreadCoursePingEvents).length;
      }
    }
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
              course.knockingUsers.length +
              course.analyticsRequestsAmong(analyticsRooms).length,
    };
  }
}
