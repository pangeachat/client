import 'package:flutter/foundation.dart';

import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/bot/utils/bot_name.dart';
import 'package:fluffychat/features/protected_courses/control_rules.dart';
import 'package:fluffychat/features/protected_courses/protected_course_status_store.dart';
import 'package:fluffychat/features/protected_courses/protected_courses_extension.dart';
import 'package:fluffychat/features/protected_courses/protected_refusal.dart';
import 'package:fluffychat/pangea/common/config/environment.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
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

  bool get _suspended =>
      ProtectedCourseStatusStore.instance.isSuspended(client.userID);

  static const ProtectedRefusal _paused = ProtectedRefusal(
    ProtectedRefusal.suspended,
  );

  /// Whether a suspended account may still write here, through
  /// `course_management/suspended_message` (synapse-pangea-chat
  /// student_invitations/suspended_message.py): a two-person, invite-only,
  /// unencrypted chat that is not a space, which `m.direct` lists under the
  /// other person, who is Pangea support or an admin of a course managing the
  /// account. The server also needs that admin joined to the course; an
  /// admin whose membership the client has not loaded yet (after a restart
  /// course members load lazily, and are asked for here) counts, so the box
  /// stays while they load, as the other controls keep what the client
  /// cannot rule out. If the server then refuses (403), the box gives the
  /// text back and shows the paused line. An admin known to have left does
  /// not count, nor does anything else the client cannot read.
  bool get suspendedMessageAllowed {
    if (isSpace || encrypted || joinRules != JoinRules.invite) return false;
    if (summary.mJoinedMemberCount != 2 ||
        (summary.mInvitedMemberCount ?? 0) != 0 ||
        // The server counts knocking members too; the summary does not.
        getParticipants(const [Membership.knock]).isNotEmpty) {
      return false;
    }
    final other = directChatMatrixID;
    if (other == null || other == client.userID) return false;
    // The two joined members are this account and [other]: a member event
    // the client has saying otherwise rules the chat out.
    for (final userId in [client.userID!, other]) {
      final membership = _membershipIn(this, userId);
      if (membership != null && membership != Membership.join.name) {
        return false;
      }
    }
    if (other == Environment.supportUserId) return true;
    for (final course in _ownStatus?.courses ?? const <ManagingCourse>[]) {
      if (course.isAdmin) continue;
      final room = client.getRoomById(course.roomId);
      if (room == null ||
          room.getPowerLevelByUserId(other) <
              SpaceConstants.powerLevelOfAdmin) {
        continue;
      }
      if (_isMember(course.roomId, other) != false) return true;
    }
    return false;
  }

  /// Whether sending in this room is refused: anywhere but
  /// [suspendedMessageAllowed] while the account is suspended, a direct
  /// message by either person's `dms` control, a course's room by
  /// `other_courses`.
  ProtectedRefusal? get sendRefusal {
    if (_suspended) return suspendedMessageAllowed ? null : _paused;
    final other = _directOther;
    if (other != null) return _withPerson(other, ProtectedControls.dms);
    final control = roomRefusedByControls(_ownStatus, id, protectedOwners);
    return control == null
        ? null
        : ProtectedRefusal(
            control,
            controlBy: 'you',
            courseIds: protectedOwners,
          );
  }

  /// Whether a call in this direct message is refused: always for a
  /// suspended account; otherwise a call needs both the `dms` and the
  /// `calls` control of each person (controls.py `_send`).
  ProtectedRefusal? get callRefusal {
    if (_suspended) return _paused;
    final other = _directOther;
    if (other == null) {
      // A direct chat a course owns: every event in it, a call too, is
      // taking part in that course's room.
      final control = roomRefusedByControls(_ownStatus, id, protectedOwners);
      return control == null
          ? null
          : ProtectedRefusal(
              control,
              controlBy: 'you',
              courseIds: protectedOwners,
            );
    }
    return _withPerson(other, ProtectedControls.dms) ??
        _withPerson(other, ProtectedControls.calls);
  }

  /// Whether sending an image, video or sticker here is refused by this
  /// account's `in_course.media` (the course's own chats, a direct message
  /// with a classmate) or `outside.media` (anywhere else) control, so the app
  /// does not offer attaching them. Never with the bot, support or a managing
  /// course's admin in a room of two, as the server reads it.
  ProtectedRefusal? get mediaRefusal {
    final other = _pairOther;
    // A room of two whose other person the client cannot name may be with
    // the bot, support or an admin: not sure, so no refusal.
    if (other == null && _isPair) return null;
    final control = mediaRefusedByControls(
      _ownStatus,
      other,
      protectedOwners,
      alwaysReachable: alwaysReachable,
      isMember: (courseId) => _isMember(courseId, other!),
      isAdmin: (courseId) => _isAdmin(courseId, other!),
    );
    return control == null ? null : ProtectedRefusal(control, controlBy: 'you');
  }

  /// Whether joining [childId], a room of this course, is refused: always for
  /// a suspended account; otherwise by this account's `other_courses`
  /// control. The course is taken as its owner, as
  /// the course lists it; a room a course lists that does not name the
  /// course back is not the course's on the server, which is not the shape
  /// the app makes rooms in.
  ProtectedRefusal? joinChildRefusal(String childId) {
    if (_suspended) return _paused;
    final owners = getState(PangeaEventTypes.coursePlan) != null
        ? {id}
        : const <String>{};
    final control = roomRefusedByControls(_ownStatus, childId, owners);
    return control == null
        ? null
        : ProtectedRefusal(control, controlBy: 'you', courseIds: owners);
  }

  /// Whether starting or joining a session with other people in this course
  /// is refused: a session is one of the course's rooms, so the same
  /// `other_courses` control as [joinChildRefusal] decides it.
  ProtectedRefusal? get sessionRefusal => joinChildRefusal(_newRoom);

  /// Whether listing a new room in this course is refused: that is sending
  /// in the course's own space, which a managing course always allows, so
  /// only another course's `outside.other_courses` refuses it. A session with
  /// Pangea Bot asks this: one the course cannot list would be in no course,
  /// shown on the course's pages but unreadable from them (#612).
  ProtectedRefusal? get courseLinkRefusal => joinChildRefusal(id);

  /// No room's id: a session not yet made, which is never the course itself.
  static const String _newRoom = '';

  /// The other person in a direct message no course owns: the only room the
  /// person-to-person controls apply to.
  ///
  /// The server's direct message is any room of the account and one other
  /// person, joined or invited, whether or not it is marked direct
  /// (controls.py `_dm_other`): a two-person group is one too. A room that
  /// has grown or emptied, or whose count is not known, is not one.
  String? get _directOther {
    final other = _pairOther;
    return other != null && protectedOwners.isEmpty ? other : null;
  }

  /// The other person in a room of this account and one other, joined or
  /// invited, whether or not a course owns it (controls.py `_dm_other`).
  /// Whether this room's joined and invited members are two people.
  bool get _isPair {
    final joined = summary.mJoinedMemberCount;
    return joined != null && joined + (summary.mInvitedMemberCount ?? 0) == 2;
  }

  String? get _pairOther {
    if (!_isPair) return null;
    final marked = directChatMatrixID;
    if (marked != null) return marked;
    final me = client.userID;
    final members = getParticipants(const [
      Membership.join,
      Membership.invite,
    ]).map((user) => user.id).where((id) => id != me).toSet();
    if (members.length == 1) return members.single;
    // Members not loaded: the server's summary names the other person among
    // its heroes, joined and invited members first.
    final heroes = summary.mHeroes?.where((id) => id != me).toSet();
    if (heroes != null && heroes.length == 1) return heroes.single;
    return null;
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
    if (own != null) {
      // An in-course control is the course the other person shares with the
      // viewer's account, which is the course whose teacher set it.
      final shared = <String>{
        for (final course in _ownStatus?.courses ?? const <ManagingCourse>[])
          if (!course.isAdmin &&
              course.allows(ProtectedControls.inCourse, name) == false &&
              _isMember(course.roomId, other) == true)
            course.roomId,
      };
      return ProtectedRefusal(own, controlBy: 'you', courseIds: shared);
    }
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
    if (course.participantListComplete) return false;
    _loadMembers(course);
    return null;
  }

  /// Fires when a course's members, loaded because a refusal needed one of
  /// them, have arrived, so what reads these refusals reads them again.
  static final ValueNotifier<int> membersLoaded = ValueNotifier(0);

  /// The member counts each course's members were last loaded at.
  static final Expando<String> _loadedAt = Expando();

  /// Loads [course]'s members once per member count. The client loads a
  /// course's members lazily, so after a restart it does not know whether
  /// the other person in a direct message is a classmate, and a control the
  /// server applies to classmates would stay on screen.
  void _loadMembers(Room course) {
    final counts =
        '${course.summary.mJoinedMemberCount} '
        '${course.summary.mInvitedMemberCount}';
    if (_loadedAt[course] == counts) return;
    _loadedAt[course] = counts;
    course
        .requestParticipants(const [Membership.join], true, true)
        .then<void>(
          (_) => membersLoaded.value++,
          // Not knowing keeps the control on screen, and the server's
          // refusal then says why.
          onError: (Object e, StackTrace s) =>
              ErrorHandler.logError(e: e, s: s, data: {'roomId': course.id}),
        );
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
