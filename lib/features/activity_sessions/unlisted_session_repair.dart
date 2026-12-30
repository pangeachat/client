import 'dart:async';

import 'package:flutter/foundation.dart';

import 'package:matrix/matrix.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

import 'package:fluffychat/features/activity_sessions/activity_mode.dart';
import 'package:fluffychat/features/activity_sessions/activity_roles_room_extension.dart';
import 'package:fluffychat/features/activity_sessions/activity_room_extension.dart';
import 'package:fluffychat/features/protected_courses/protected_refusal.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/pangea/extensions/pangea_room_extension.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_room_types.dart';

/// Which session rooms this app is writing, or has written, into the course
/// they were started from, so a launch and [UnlistedSessionRepair] do not
/// both write the same listing.
///
/// A launch claims its new room when the server answers with the room's id,
/// and the repair skips a claimed room. The room can still reach a sync
/// before that answer does; then the repair holds the claim and the launch
/// leaves the listing to it. A launch that could not list its session hands
/// it back, and the repair takes it on the next server sync. A written
/// listing stays claimed: the write is on the server before the course's
/// child event is back from sync, and it must not be written again meanwhile.
///
/// Claims are this app's own. A second device signed in to the account can
/// write the same listing; the two writes are identical.
abstract final class SessionCourseListingClaims {
  static final Set<String> _claimed = {};
  static final Set<String> _handedBack = {};

  /// False when [sessionRoomId] is already claimed.
  static bool claim(String sessionRoomId) => _claimed.add(sessionRoomId);

  /// Gives up a claim after an attempt that will be made again.
  static void release(String sessionRoomId) => _claimed.remove(sessionRoomId);

  /// A launch gives up its claim on a session it did not list, for the
  /// repair to list.
  static void handBack(String sessionRoomId) {
    _claimed.remove(sessionRoomId);
    _handedBack.add(sessionRoomId);
  }

  static Set<String> _takeHandedBack() {
    final handedBack = _handedBack.toSet();
    _handedBack.clear();
    return handedBack;
  }

  @visibleForTesting
  static void resetForTest() {
    _claimed.clear();
    _handedBack.clear();
  }
}

/// Lists a learner's unfinished session in the course it was started from
/// when that course does not list it (#10321).
///
/// A launch creates the session room, then lists it in the course: the
/// course's `m.space.child`, then the session's `m.space.parent`. An app
/// closed, reloaded or offline before or between those writes leaves a
/// session that names its course (`source_course_id`) while the course page
/// shows the activity as not started and offers another session, or a course
/// that lists a session no course owns under a Protected course's controls.
///
/// Every joined room is checked once after the first server sync, and after
/// that each room a sync updates. Listings are written one at a time, and a
/// failed one is tried again on later server syncs, [maxAttempts] times in
/// all.
class UnlistedSessionRepair {
  final Client client;

  /// Attempts after which a session is given up on until the app restarts.
  final int maxAttempts;

  UnlistedSessionRepair({required this.client, this.maxAttempts = 5});

  StreamSubscription<SyncUpdate>? _syncSub;
  bool _disposed = false;
  bool _checkedEveryRoom = false;

  /// Session rooms owed a listing, or handed back by a launch and not checked
  /// yet. A room leaves when it is listed, given up on, or no longer owed.
  final Set<String> _owed = {};
  final Map<String, int> _failedAttempts = {};
  bool _listing = false;

  void start() {
    if (_disposed) return;
    _syncSub ??= client.onSync.stream.listen(_onSync);
  }

  void dispose() {
    _disposed = true;
    _syncSub?.cancel();
    _syncSub = null;
  }

  void _onSync(SyncUpdate sync) {
    // Server syncs always carry a next_batch; client-built updates (history
    // pages, local echoes) do not, and bring no new room.
    if (sync.nextBatch.isEmpty) return;
    final Iterable<Room> updated;
    if (_checkedEveryRoom) {
      updated = (sync.rooms?.join?.keys ?? const <String>[])
          .map(client.getRoomById)
          .nonNulls;
    } else {
      _checkedEveryRoom = true;
      updated = client.rooms;
    }
    _owed
      ..addAll(
        updated
            .where((room) => courseOwedListing(room) != null)
            .map((room) => room.id),
      )
      ..addAll(SessionCourseListingClaims._takeHandedBack());
    if (_owed.isNotEmpty && !_listing) unawaited(_listOwed());
  }

  /// The course [session] was started from, when this account should list it
  /// there: the account is in the session, holds a seat it has not finished
  /// and may write the session's parent link, and it is in the course and may
  /// write its child list. The course either has no child event for the
  /// session at all, or lists it while the session has no parent link back,
  /// the half a launch writes second.
  ///
  /// A child event emptied by someone removing the session is a decision and
  /// is left alone. A discussion room is made and listed by the server, never
  /// from here.
  @visibleForTesting
  static Room? courseOwedListing(Room session) {
    // The cheap reads first: this runs for every joined room, and the plan
    // getter behind `isActivitySession` can ask the CMS for the activity.
    final courseId = session.pinnedSourceCourseId;
    if (courseId == null ||
        session.membership != Membership.join ||
        !session.isActiveInActivity ||
        session.roomType?.startsWith(PangeaRoomTypes.activitySession) != true ||
        session.isDiscussionRoom ||
        !session.canChangeStateEvent(EventTypes.SpaceParent)) {
      return null;
    }
    final course = session.client.getRoomById(courseId);
    if (course == null ||
        course.membership != Membership.join ||
        !course.isSpace ||
        !course.canChangeStateEvent(EventTypes.SpaceChild)) {
      return null;
    }
    final child = course.getState(EventTypes.SpaceChild, session.id);
    if (child == null) return course;
    if (!_hasVia(child)) return null;
    final parent = session.getState(EventTypes.SpaceParent, course.id);
    return parent != null && _hasVia(parent) ? null : course;
  }

  /// Whether a space link event is in force: a removed link keeps its event
  /// with no `via`.
  static bool _hasVia(StrippedStateEvent link) {
    final via = link.content['via'];
    return via is List && via.isNotEmpty;
  }

  Future<void> _listOwed() async {
    _listing = true;
    try {
      for (final sessionId in _owed.toList()) {
        if (_disposed) return;
        final session = client.getRoomById(sessionId);
        final course = session == null ? null : courseOwedListing(session);
        if (course == null) {
          // Listed, removed or finished since it was queued, or a handed-back
          // room this device does not hold yet: the sync that brings it
          // queues it again.
          _owed.remove(sessionId);
          _failedAttempts.remove(sessionId);
          continue;
        }
        // Claimed: a launch is listing it and hands it back if it cannot, or
        // it was written here and its events are not back from sync yet.
        if (!SessionCourseListingClaims.claim(sessionId)) continue;
        await _list(sessionId, course);
      }
    } finally {
      _listing = false;
    }
  }

  Future<void> _list(String sessionId, Room course) async {
    try {
      await course.addSpaceChildKeepingParents(sessionId);
      _owed.remove(sessionId);
      _failedAttempts.remove(sessionId);
    } catch (e, s) {
      if (_disposed) return; // silent-ok: signed out mid-write.
      // A Protected course's control deciding against the listing is the
      // same on every try. The session stays as it is: a launch abandons a
      // refused session because it is new and empty, and this one may hold a
      // conversation.
      final refused = ProtectedRefusal.fromError(e)?.isDecision == true;
      final attempts = (_failedAttempts[sessionId] ?? 0) + 1;
      final givingUp = refused || attempts >= maxAttempts;
      if (givingUp) {
        // Still claimed, so it is not tried again until the app restarts.
        _owed.remove(sessionId);
        _failedAttempts.remove(sessionId);
      } else {
        _failedAttempts[sessionId] = attempts;
        SessionCourseListingClaims.release(sessionId);
      }
      // The handler drops a control's decision and reports everything else.
      ErrorHandler.logError(
        e: e,
        s: s,
        data: {
          'roomId': sessionId,
          'spaceId': course.id,
          'attempts': attempts,
          'givingUp': givingUp,
        },
        level: givingUp ? SentryLevel.error : SentryLevel.warning,
      );
    }
  }
}
