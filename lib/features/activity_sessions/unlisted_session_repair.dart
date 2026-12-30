import 'dart:async';

import 'package:flutter/foundation.dart';

import 'package:matrix/matrix.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

import 'package:fluffychat/features/activity_sessions/activity_mode.dart';
import 'package:fluffychat/features/activity_sessions/activity_roles_room_extension.dart';
import 'package:fluffychat/features/activity_sessions/activity_room_extension.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/pangea/extensions/pangea_room_extension.dart';

/// Which session rooms already have someone writing their listing in the
/// course they were started from, since the app started.
///
/// A launch claims its new room before the room can reach a sync, so the
/// repair never lists a session the launch is about to list, or about to
/// abandon on a Protected course's refusal. A launch whose listing failed
/// gives the claim back, and the repair then tries once.
///
/// The repair keeps its own claims: one attempt per session per app start. A
/// refusal is the same on every try, and a failing server must not be asked
/// again on every sync.
abstract final class SessionCourseListingClaims {
  static final Set<String> _claimed = {};

  /// False when [sessionRoomId] is already claimed.
  static bool claim(String sessionRoomId) => _claimed.add(sessionRoomId);

  static void release(String sessionRoomId) => _claimed.remove(sessionRoomId);

  @visibleForTesting
  static void resetForTest() => _claimed.clear();
}

/// Lists a learner's unfinished session in the course it was started from
/// when that course has never listed it (#10321).
///
/// A launch creates the session room, then lists it in the course in a second
/// request. An app closed, reloaded or offline between the two leaves a
/// session that names its course (`source_course_id`) while the course has no
/// `m.space.child` for it, so the course page shows the activity as not
/// started and offers another session. Every joined room is checked once
/// after the first server sync, and after that each room a sync updates.
class UnlistedSessionRepair {
  final Client client;

  UnlistedSessionRepair({required this.client});

  StreamSubscription<SyncUpdate>? _syncSub;
  bool _checkedEveryRoom = false;

  void start() {
    _syncSub ??= client.onSync.stream.listen(_onSync);
  }

  void dispose() {
    _syncSub?.cancel();
    _syncSub = null;
  }

  void _onSync(SyncUpdate sync) {
    // Server syncs always carry a next_batch; client-built updates (history
    // pages, local echoes) do not, and bring no new room.
    if (sync.nextBatch.isEmpty) return;
    final Iterable<Room> rooms;
    if (_checkedEveryRoom) {
      rooms = (sync.rooms?.join?.keys ?? const <String>[])
          .map(client.getRoomById)
          .nonNulls;
    } else {
      _checkedEveryRoom = true;
      rooms = client.rooms.toList();
    }
    for (final session in rooms) {
      final course = courseOwedListing(session);
      if (course != null) unawaited(_list(session, course));
    }
  }

  /// The course [session] was started from, when this account should list it
  /// there: the account is in the session, holds a seat it has not finished
  /// and may write the session's parent link, and it is in the course, which
  /// has no child event for the session at all. A child event emptied by
  /// someone removing the session is a decision and is left alone.
  ///
  /// A discussion room is made and listed by the server, never from here.
  @visibleForTesting
  static Room? courseOwedListing(Room session) {
    if (session.membership != Membership.join ||
        !session.isActivitySession ||
        session.isDiscussionRoom ||
        !session.isActiveInActivity ||
        !session.canChangeStateEvent(EventTypes.SpaceParent)) {
      return null;
    }
    final courseId = session.pinnedSourceCourseId;
    if (courseId == null) return null;
    final course = session.client.getRoomById(courseId);
    if (course == null ||
        course.membership != Membership.join ||
        !course.isSpace ||
        course.getState(EventTypes.SpaceChild, session.id) != null ||
        !course.canChangeStateEvent(EventTypes.SpaceChild)) {
      return null;
    }
    return course;
  }

  Future<void> _list(Room session, Room course) async {
    if (!SessionCourseListingClaims.claim(session.id)) return;
    try {
      await course.addSpaceChildKeepingParents(session.id);
    } catch (e, s) {
      // The session stays as it is, a Protected course's refusal included: a
      // launch abandons a refused session because it is new and empty, and
      // this one may hold a conversation. The handler drops a control's
      // decision and reports everything else.
      ErrorHandler.logError(
        e: e,
        s: s,
        data: {'roomId': session.id, 'spaceId': course.id},
        level: SentryLevel.warning,
      );
    }
  }
}
