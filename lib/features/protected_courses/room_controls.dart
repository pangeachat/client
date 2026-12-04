import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/bot/utils/bot_name.dart';
import 'package:fluffychat/features/protected_courses/control_rules.dart';
import 'package:fluffychat/features/protected_courses/protected_course_status_store.dart';
import 'package:fluffychat/features/protected_courses/protected_courses_extension.dart';
import 'package:fluffychat/features/protected_courses/protected_refusal.dart';
import 'package:fluffychat/pangea/common/config/environment.dart';
import 'package:fluffychat/pangea/spaces/space_constants.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';

/// What the Protected course controls refuse in a room, read from this
/// client's rooms and its last `course_management/mine`
/// ([ProtectedCourseStatusStore]) with the rules in `control_rules.dart`, so
/// the app does not offer what the server will turn down
/// (managed-accounts.instructions.md). Each answer is the refusal the server
/// would send, worded by [ProtectedRefusal.message]; null when the client is
/// not sure of one.
extension ProtectedRoomControls on Room {
  /// The accounts that can always be reached (controls.py `reachable`).
  static Set<String> get alwaysReachable => {
    BotName.byEnvironment,
    Environment.supportUserId,
  };

  ProtectedCourseStatus? get _ownStatus =>
      ProtectedCourseStatusStore.instance.statusOf(client.userID);

  /// The courses owning this room as the server reads them (moderation
  /// courses.py `for_room`): the room itself when it is a course, else each
  /// parent course that also lists it as a child. A parent the client does
  /// not have is left out, which only drops a refusal.
  Set<String> get protectedOwners {
    if (getState(PangeaEventTypes.coursePlan) != null) return {id};
    final owners = <String>{};
    for (final parent in spaceParents) {
      final parentId = parent.roomId;
      if (parentId == null || parent.via.isEmpty) continue;
      final course = client.getRoomById(parentId);
      if (course == null ||
          course.getState(PangeaEventTypes.coursePlan) == null) {
        continue;
      }
      if (course.spaceChildren.any((child) => child.roomId == id)) {
        owners.add(parentId);
      }
    }
    return owners;
  }

  /// Whether sending in this room is refused: a direct message by either
  /// person's `dms` control, a course's room by `other_courses`.
  ProtectedRefusal? get sendRefusal {
    final other = _directOther;
    if (other != null) return _withPerson(other, ProtectedControls.dms);
    final control = roomRefusedByControls(_ownStatus, id, protectedOwners);
    return control == null ? null : ProtectedRefusal(control, controlBy: 'you');
  }

  /// Whether a call in this direct message is refused: a call needs both the
  /// `dms` and the `calls` control of each person (controls.py `_send`).
  ProtectedRefusal? get callRefusal {
    final other = _directOther;
    if (other == null) {
      // A direct chat a course owns: every event in it, a call too, is
      // taking part in that course's room.
      final control = roomRefusedByControls(_ownStatus, id, protectedOwners);
      return control == null
          ? null
          : ProtectedRefusal(control, controlBy: 'you');
    }
    return _withPerson(other, ProtectedControls.dms) ??
        _withPerson(other, ProtectedControls.calls);
  }

  /// Whether joining [childId], a room of this course, is refused by this
  /// account's `other_courses` control. The course is taken as its owner, as
  /// the course lists it; a room a course lists that does not name the
  /// course back is not the course's on the server, which is not the shape
  /// the app makes rooms in.
  ProtectedRefusal? joinChildRefusal(String childId) {
    final owners = getState(PangeaEventTypes.coursePlan) != null
        ? {id}
        : const <String>{};
    final control = roomRefusedByControls(_ownStatus, childId, owners);
    return control == null ? null : ProtectedRefusal(control, controlBy: 'you');
  }

  /// Whether starting or joining a session with other people in this course
  /// is refused: a session is one of the course's rooms, so the same
  /// `other_courses` control as [joinChildRefusal] decides it. Playing with
  /// Pangea Bot is not asked (owner: always allowed).
  ProtectedRefusal? get sessionRefusal => joinChildRefusal(_newRoom);

  /// No room's id: a session not yet made, which is never the course itself.
  static const String _newRoom = '';

  /// The other person in a direct message no course owns: the only room the
  /// person-to-person controls apply to.
  String? get _directOther {
    if (!isDirectChat) return null;
    // The server's direct message is a room of the account and one other
    // person, joined or invited (controls.py `_dm_other`); a direct chat
    // that has grown or emptied, or whose count is not known, is not one.
    final joined = summary.mJoinedMemberCount;
    if (joined == null || joined + (summary.mInvitedMemberCount ?? 0) != 2) {
      return null;
    }
    final other = directChatMatrixID;
    if (other == null || protectedOwners.isNotEmpty) return null;
    return other;
  }

  ProtectedRefusal? _withPerson(String other, String name) {
    final own = personRefusedByControls(
      _ownStatus,
      other,
      name,
      alwaysReachable: alwaysReachable,
      isMember: (courseId) => _isMember(courseId, other),
      isAdmin: (courseId) => _isAdmin(courseId, other),
    );
    if (own != null) return ProtectedRefusal(own, controlBy: 'you');
    final theirs = theirControlsRefuse(
      _sharedProtectedCourses(other, name),
      name,
      // An admin check it cannot answer counts as one: only a refusal the
      // client is sure of hides anything.
      viewerAdminsAProtectedCourse: client.rooms.any(
        (room) =>
            room.isProtectedCourse &&
            _isAdmin(room.id, client.userID!) != false,
      ),
      viewerAlwaysReachable: alwaysReachable.contains(client.userID),
    );
    return theirs == null ? null : ProtectedRefusal(theirs, controlBy: 'them');
  }

  Iterable<SharedProtectedCourse> _sharedProtectedCourses(
    String other,
    String name,
  ) => client.rooms
      .where(
        (room) => room.membership == Membership.join && room.isProtectedCourse,
      )
      .map(
        (course) => SharedProtectedCourse(
          otherIsManagedMember: switch ((
            _isMember(course.id, other),
            _isAdmin(course.id, other),
          )) {
            (true, false) => true,
            (false, _) || (_, true) => false,
            _ => null,
          },
          inCourseAllows: ProtectedControls.inCourseAllows(course, name),
        ),
      );

  String? _membershipIn(Room course, String userId) => course
      .getState(EventTypes.RoomMember, userId)
      ?.content
      .tryGet<String>('membership');

  /// Whether [userId] is joined to the course: null when the client cannot
  /// tell.
  bool? _isMember(String courseId, String userId) {
    final course = client.getRoomById(courseId);
    if (course == null) return null;
    final membership = _membershipIn(course, userId);
    if (membership != null) return membership == Membership.join.name;
    return course.participantListComplete ? false : null;
  }

  /// Whether [userId] is a joined admin of the course: null when the client
  /// cannot tell.
  bool? _isAdmin(String courseId, String userId) {
    final course = client.getRoomById(courseId);
    if (course == null) return null;
    if (course.getPowerLevelByUserId(userId) <
        SpaceConstants.powerLevelOfAdmin) {
      // A room creator is an admin by the server's reading in room versions
      // the SDK may not give creator power to, and with no create event
      // loaded the creators are unknown: cannot tell either way.
      if (course.getState(EventTypes.RoomCreate) == null ||
          course.creatorUserIds.contains(userId)) {
        return null;
      }
      return false;
    }
    final membership = _membershipIn(course, userId);
    if (membership != null) return membership == Membership.join.name;
    return null;
  }
}
