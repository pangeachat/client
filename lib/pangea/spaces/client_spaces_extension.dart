import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/course_plans/courses/course_plan_room_extension.dart';
import 'package:fluffychat/features/join_codes/join_rule_extension.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/constants/default_power_level.dart';
import 'package:fluffychat/pangea/extensions/create_room_extension.dart';
import 'package:fluffychat/pangea/extensions/pangea_room_extension.dart';
import 'package:fluffychat/pangea/spaces/course_role_filter.dart';
import 'package:fluffychat/utils/matrix_sdk_extensions/matrix_locals.dart';

extension SpacesClientExtension on Client {
  Future<String> createPangeaSpace({
    required String name,
    String? topic,
    Visibility visibility = Visibility.private,
    JoinRules joinRules = JoinRules.public,
    String? avatarUrl,
    List<StateEvent>? initialState,
    int spaceChild = 50,
  }) async => createPangeaRoom(
    createRoom(
      creationContent: {'type': RoomCreationTypes.mSpace},
      visibility: visibility,
      name: name.trim(),
      topic: topic?.trim(),
      initialState: [
        await generateCustomJoinRules(joinRules),
        if (avatarUrl != null)
          StateEvent(type: EventTypes.RoomAvatar, content: {'url': avatarUrl}),
        ...?initialState,
      ],
      powerLevelContentOverride: RoomDefaults.defaultSpacePowerLevelsContent(
        spaceChild: spaceChild,
        ownerUserId: userID,
      ),
    ),
  );

  /// The Courses hub's and the nav rail's one order: invited courses first,
  /// then joined courses by recent activity ([ChildrenAndParentsRoomExtension.spaceActivityTime]).
  /// Invites carry no activity, so they — and activity ties — sort by title.
  List<Room> sortedCourses(L10n l10n) {
    final courses = rooms
        .where(
          (r) =>
              r.isSpace &&
              (r.membership == Membership.join ||
                  r.membership == Membership.invite),
        )
        .toList();
    // Resolved once per course rather than per comparison: activity walks the
    // client's rooms, and the rail re-sorts on every sync.
    final activityTimes = {
      for (final course in courses)
        if (course.membership == Membership.join)
          course.id: course.spaceActivityTime,
    };
    final titles = {
      for (final course in courses)
        course.id: course
            .getLocalizedDisplayname(MatrixLocals(l10n))
            .toLowerCase(),
    };
    return courses..sort((a, b) {
      final aInvited = a.membership == Membership.invite;
      if (aInvited != (b.membership == Membership.invite)) {
        return aInvited ? -1 : 1;
      }
      if (!aInvited) {
        final byActivity = activityTimes[b.id]!.compareTo(activityTimes[a.id]!);
        if (byActivity != 0) return byActivity;
      }
      return titles[a.id]!.compareTo(titles[b.id]!);
    });
  }

  /// The joined courses this account teaches ([CourseRoleFilter.teaching]),
  /// latest activity first like [sortedCourses]. Only spaces with a course
  /// plan, which is where a course records the language it teaches.
  List<Room> get taughtCourses {
    final courses = rooms
        .where(
          (r) =>
              r.isSpace &&
              r.coursePlan != null &&
              CourseRoleFilter.teaching.includes(r),
        )
        .toList();
    final activityTimes = {
      for (final course in courses) course.id: course.spaceActivityTime,
    };
    return courses
      ..sort((a, b) => activityTimes[b.id]!.compareTo(activityTimes[a.id]!));
  }
}
