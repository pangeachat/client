import 'package:collection/collection.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/course_access/course_access.dart';

extension CourseAccessRoomExtension on Room {
  /// The course's current setting; null when its pair matches none of the
  /// three. Both halves are read from the server, not the synced state: after
  /// a write that failed halfway, or another admin's change not yet synced,
  /// the cached join rule can be stale.
  Future<CourseAccess?> fetchCourseAccess() async {
    final visibilityRead = client.getRoomVisibilityOnDirectory(id);
    final joinRuleRead = client.getRoomStateWithKey(
      id,
      EventTypes.RoomJoinRules,
      '',
    );
    // Not a record's `.wait`: it wraps a failed read in a ParallelWaitError,
    // which callers don't recognize as a lost connection.
    await Future.wait([visibilityRead, joinRuleRead]);
    final visibility = await visibilityRead;
    final joinRule = await joinRuleRead;
    return CourseAccess.fromSettings(
      visibility,
      JoinRules.values.singleWhereOrNull(
        (rule) => rule.text == joinRule['join_rule'],
      ),
    );
  }

  /// Applies [access]. The join rule is read from the server and written
  /// only when it differs, keeping the rest of its content so the course keeps
  /// its join code; the synced join rule can be stale, and a write skipped on
  /// it could apply only the listing half of [access]. The join rule is
  /// written before the directory listing, so if the second write fails, a
  /// course going from Private to Public is not listed in search with a join
  /// rule the teacher did not choose.
  Future<void> setCourseAccess(CourseAccess access) async {
    final current = await client.getRoomStateWithKey(
      id,
      EventTypes.RoomJoinRules,
      '',
    );
    if (current['join_rule'] != access.joinRule.text) {
      await client.setRoomStateWithKey(id, EventTypes.RoomJoinRules, '', {
        ...current,
        'join_rule': access.joinRule.text,
      });
    }
    await client.setRoomVisibilityOnDirectory(
      id,
      visibility: access.visibility,
    );
  }
}
