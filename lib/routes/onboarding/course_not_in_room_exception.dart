import 'package:matrix/matrix.dart';
import 'package:sentry_flutter/sentry_flutter.dart' show SentryLevel;

import 'package:fluffychat/features/course_plans/courses/course_plan_room_extension.dart';
import 'package:fluffychat/pangea/common/utils/self_describing_error.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';

/// What this device held for the room when the course lookup gave up.
enum CourseNotInRoomReason {
  /// The room is not on this device at all: the join never reached sync.
  roomNotSynced,

  /// The room is here, but this account's membership in it is not join.
  notJoined,

  /// Joined, but the room has no course plan state.
  noCoursePlan,

  /// Joined, and the course plan state is here, but it does not parse.
  coursePlanUnreadable;

  static CourseNotInRoomReason of(Room? room) {
    if (room == null) return roomNotSynced;
    if (room.membership != Membership.join) return notJoined;
    if (room.getState(PangeaEventTypes.coursePlan) == null) {
      return noCoursePlan;
    }
    return coursePlanUnreadable;
  }
}

/// A joined room's course could not be read within the lookup's wait
/// (CLIENT-F9K). The reason in the title tells a join that never synced from a
/// room that synced without its course plan, so each cause is its own issue.
class CourseNotInRoomException implements SelfDescribingError {
  CourseNotInRoomException({
    required this.roomId,
    required Room? room,
    required this.waited,
  }) : reason = CourseNotInRoomReason.of(room),
       membership = room?.membership.name,
       isSpace = room?.isSpace,
       hasCoursePlanState = room?.getState(PangeaEventTypes.coursePlan) != null,
       coursePlanParses = room?.coursePlan != null;

  final String roomId;
  final CourseNotInRoomReason reason;
  final String? membership;
  final bool? isSpace;
  final bool hasCoursePlanState;
  final bool coursePlanParses;

  /// Whether the lookup waited for sync, or found the room already settled.
  final bool waited;

  @override
  SentryLevel? get reportLevel => SentryLevel.error;

  @override
  Map<String, dynamic> get reportData => {
    'roomId': roomId,
    'reason': reason.name,
    'membership': membership,
    'isSpace': isSpace,
    'hasCoursePlanState': hasCoursePlanState,
    'coursePlanParses': coursePlanParses,
    'waited': waited,
  };

  @override
  String toString() => 'CourseNotInRoomException: ${reason.name}';
}
