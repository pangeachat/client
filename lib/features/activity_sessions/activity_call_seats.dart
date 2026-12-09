import 'dart:async';

import 'package:flutter/foundation.dart';

import 'package:collection/collection.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/activity_sessions/activity_plan_model.dart';
import 'package:fluffychat/features/activity_sessions/activity_plan_repo.dart';
import 'package:fluffychat/features/activity_sessions/activity_role_model.dart';
import 'package:fluffychat/features/activity_sessions/activity_roles_model.dart';
import 'package:fluffychat/features/activity_sessions/activity_roles_room_extension.dart';
import 'package:fluffychat/features/activity_sessions/activity_room_extension.dart';
import 'package:fluffychat/features/activity_sessions/play_level.dart';
import 'package:fluffychat/features/course_plans/courses/course_plan_room_extension.dart';
import 'package:fluffychat/features/room_summaries/room_summary_extension.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';

/// Where the answerer of a ring for an activity session stands once the app
/// tried to give them its seat.
enum ActivityCallSeat {
  /// They hold a seat in the session: answer, with the goals on screen.
  seated,

  /// The seat was taken first: the activity is full, the call is turned down.
  full,

  /// The learner withdrew the answer (the system call screen ended, the
  /// account signed out) before the seat was claimed: no seat, no call.
  withdrawn,

  /// The tag does not name a Hard session this account was invited to or
  /// plays in: the call is turned down rather than answered without it.
  notAnActivity,
}

/// How a ring for an activity session is answered, wherever it was answered
/// (activities-by-call plan, section 6, "Answer").
///
/// The seat comes first: an answerer who already holds it answers at once; a
/// called friend accepts the session invite and claims the open seat, and
/// only then answers. A seat that is gone turns the call down and says the
/// activity is full. A tagged call never opens the DM: the learner stays in
/// the activity, with the call over it.
///
/// [busy] is asked first: a learner already on another call is turned down
/// as busy before any seat is taken. [stillWanted] is asked once the seat is
/// settled: an answer the learner withdrew meanwhile (the system call screen
/// ended, the account signed out) starts no call.
Future<void> answerActivityRing({
  required bool Function() busy,
  required Future<void> Function() turnDownBusy,
  required Future<ActivityCallSeat> Function(bool Function() stillWanted)
  takeSeat,
  required bool Function() stillWanted,
  required bool Function() answer,
  required VoidCallback openSession,
  required Future<void> Function() turnDown,
  required VoidCallback tellFull,
  required VoidCallback tellFailed,
}) async {
  if (busy()) {
    await turnDownBusy();
    return;
  }
  final ActivityCallSeat seat;
  try {
    seat = await takeSeat(stillWanted);
  } catch (e, s) {
    ErrorHandler.logError(e: e, s: s, data: {});
    // A learner who withdrew the answer meanwhile is not told anything.
    if (stillWanted()) tellFailed();
    await turnDown();
    return;
  }
  // Withdrawn while the seat was being settled, whatever the outcome: no
  // call, no message.
  if (!stillWanted()) {
    await turnDown();
    return;
  }
  switch (seat) {
    case ActivityCallSeat.seated:
      if (answer()) openSession();
    case ActivityCallSeat.withdrawn:
      await turnDown();
    case ActivityCallSeat.full:
      tellFull();
      await turnDown();
    case ActivityCallSeat.notAnActivity:
      tellFailed();
      await turnDown();
  }
}

/// Gives this account a seat in the activity session [roomId] for a call it is
/// answering: already seated, or the session invite accepted and the open
/// seat claimed. Called only from answering, so a ring nobody answered never
/// seats anybody.
///
/// [stillWanted] is asked immediately before the claim: an answer withdrawn
/// while the invite or the members were loading takes no seat. One withdrawn
/// during the claim itself keeps it (accepted: no seat-release write).
Future<ActivityCallSeat> takeActivitySeat(
  Client client,
  String roomId, {
  bool Function()? stillWanted,
}) async {
  var existing = client.getRoomById(roomId);
  if (existing == null ||
      (existing.membership != Membership.join &&
          existing.membership != Membership.invite)) {
    // The caller invites before ringing, but the invite can reach this device
    // a moment after the ring (also when an old membership of it is kept).
    try {
      await client
          .waitForRoomInSync(roomId, invite: true)
          .timeout(const Duration(seconds: 10));
    } on TimeoutException {
      // silent-ok: no invite arrived; handled as "not invited" just below.
      Logs().w('No invite arrived for the activity a ring named');
    }
    existing = client.getRoomById(roomId);
  }
  if (existing != null &&
      existing.membership == Membership.join &&
      existing.hasPickedRole) {
    return existing.playLevel == PlayLevel.hard
        ? ActivityCallSeat.seated
        : ActivityCallSeat.notAnActivity;
  }
  // Only a membership taken for this answer is given up when the activity is
  // full; a learner who was already in the room stays in it.
  final joinedHere = existing == null || existing.membership != Membership.join;
  if (existing == null || existing.membership != Membership.join) {
    if (existing?.membership != Membership.invite) {
      // Only an invite is accepted here: a tag naming a room this account was
      // never invited to does not let a call put anybody in it.
      Logs().w('A ring named an activity this account is not invited to');
      return ActivityCallSeat.notAnActivity;
    }
    await client.joinRoom(roomId);
    final joined = client.getRoomById(roomId);
    if (joined == null || joined.membership != Membership.join) {
      await client
          .waitForRoomInSync(roomId, join: true)
          .timeout(const Duration(seconds: 20));
    }
  }
  final room = client.getRoomById(roomId);
  if (room == null || room.membership != Membership.join) {
    throw StateError('Joined the activity session but it did not arrive');
  }
  if (room.playLevel != PlayLevel.hard) return ActivityCallSeat.notAnActivity;
  Future<ActivityCallSeat> full() async =>
      joinedHere ? _leaveFull(room) : ActivityCallSeat.full;
  if (room.hasPickedRole) return ActivityCallSeat.seated;

  final plan =
      room.activityPlan ??
      await ActivityPlanRepo.instance.getPlan(
        room.activityId ?? '',
        version: room.pinnedActivityVersionId,
      );
  if (plan == null) throw StateError('The activity plan could not be read');
  await room.requestParticipants(
    const [Membership.join, Membership.invite, Membership.knock],
    false,
    true,
  );
  final open = openRoles(plan, room.assignedRoles?.keys.toSet() ?? {});
  // A seat this account took meanwhile (another of its devices) is a seat.
  if (room.hasPickedRole) return ActivityCallSeat.seated;
  if (open.isEmpty) return full();
  Future<bool?> holdsSeat() async {
    try {
      final content = await client.getRoomStateWithKey(
        room.id,
        PangeaEventTypes.activityRole,
        '',
      );
      final holder = ActivityRolesModel.fromJson(content).roles[open.first.id];
      return holder?.userId == client.userID;
    } catch (e, s) {
      ErrorHandler.logError(e: e, s: s, data: {'roomId': room.id});
      return null;
    }
  }

  if (!(stillWanted?.call() ?? true)) return ActivityCallSeat.withdrawn;
  try {
    await room.joinActivity(open.first);
  } on RoleException {
    if (room.hasPickedRole) return ActivityCallSeat.seated;
    return full();
  } catch (_) {
    // The roles write can land and a step after it (announcing the session
    // is full) fail: the seat then counts as taken.
    if (await holdsSeat() == true) return ActivityCallSeat.seated;
    rethrow;
  }
  // The claim rewrites the whole roles state, so a simultaneous claim can
  // overwrite it; reading it back catches that. An unreadable check keeps
  // the seat, as the open-session join does.
  if (await holdsSeat() == false) return full();
  return ActivityCallSeat.seated;
}

/// The plan's roles nobody holds, in plan order.
@visibleForTesting
List<ActivityRole> openRoles(ActivityPlanModel plan, Set<String> taken) => [
  for (final role in plan.roles.values)
    if (!taken.contains(role.id)) role,
];

Future<ActivityCallSeat> _leaveFull(Room room) async {
  try {
    await room.leave();
  } catch (e, s) {
    // silent-ok: the call is still turned down; the stray membership is
    // logged.
    ErrorHandler.logError(e: e, s: s, data: {'roomId': room.id});
  }
  return ActivityCallSeat.full;
}

/// Whether the direct-message invite [invite] is accepted without asking:
/// its sender holds a seat in a Hard session where this account holds a seat
/// too, so the two can call (owner decision D9). Nothing else is accepted
/// automatically.
bool acceptsDmInviteAutomatically(Client client, Room invite) {
  final me = client.userID;
  if (me == null || invite.membership != Membership.invite) return false;
  final mine = invite.getState(EventTypes.RoomMember, me);
  if (mine == null || mine.content['is_direct'] != true) return false;
  final inviter = mine.senderId;
  if (inviter == me) return false;
  return client.rooms.any(
    (room) =>
        room.membership == Membership.join &&
        room.playLevel == PlayLevel.hard &&
        seatedTogether(room.assignedRoles, me, inviter),
  );
}

/// Whether [a] and [b] both hold a seat in [assigned] (the roles whose holder
/// has not left).
@visibleForTesting
bool seatedTogether(
  Map<String, ActivityRoleModel>? assigned,
  String a,
  String b,
) {
  if (assigned == null) return false;
  final holders = assigned.values.map((r) => r.userId).toSet();
  return holders.contains(a) && holders.contains(b);
}

/// Reads one session's room preview (the open-session list's read), or null
/// when it cannot be read.
typedef SessionPreviewReader =
    Future<RoomSummaryResponse?> Function(String sessionRoomId);

/// Whether the direct-message invite in room [inviteId] is accepted without
/// asking because its sender rings a coursemate into a Hard session (owner
/// decision, 2026-12-03): the sender invited me to a session that a course we
/// are both members of lists, and that session, read through its room preview
/// ([preview]), is Hard with the sender in a seat. Same course only; nothing
/// for Easy or Medium. The invited session's own state is not readable before
/// joining, so its level and seats come from the preview; the course link and
/// both memberships come from the course, which I have joined. Every local
/// condition is read from the client's current rooms, and read again after
/// the one preview read. An unreadable preview accepts nothing: the invite
/// stays pending until a later sync considers it again.
Future<bool> acceptsDmInviteForCoursemateCall(
  Client client,
  String inviteId,
  SessionPreviewReader preview,
) async {
  final sessionId = await coursemateCallSession(client, inviteId, preview);
  return sessionId != null && coursemateCallHolds(client, inviteId, sessionId);
}

/// The session the invite in [inviteId] was rung into, when its one preview
/// read shows it Hard with the inviter seated; null otherwise. The local
/// half is then checked with [coursemateCallHolds] right before joining.
Future<String?> coursemateCallSession(
  Client client,
  String inviteId,
  SessionPreviewReader preview,
) async {
  final inviter = _directInviter(client, inviteId);
  if (inviter == null) return null;
  final sessionId = client.rooms
      .firstWhereOrNull(
        (room) =>
            room.id != inviteId &&
            coursemateCallHolds(client, inviteId, room.id),
      )
      ?.id;
  if (sessionId == null) return null;
  final summary = await preview(sessionId);
  if (summary == null ||
      summary.playLevel != PlayLevel.hard ||
      !summary.joinedUsersWithRoles.values.any((r) => r.userId == inviter)) {
    return null;
  }
  return sessionId;
}

/// The local half of the coursemate rule, on the client's current rooms:
/// the invite in [inviteId] is a pending direct-chat invite, its sender
/// invited me to [sessionId], and a course I have joined lists that session
/// with the sender as a joined member.
bool coursemateCallHolds(Client client, String inviteId, String sessionId) {
  final me = client.userID;
  final inviter = _directInviter(client, inviteId);
  return me != null &&
      inviter != null &&
      _invitedBy(client, sessionId, me, inviter) &&
      sharedCourseListing(client, sessionId, inviter) != null;
}

/// The sender of the pending direct-chat invite in [roomId], or null.
String? _directInviter(Client client, String roomId) {
  final me = client.userID;
  final room = client.getRoomById(roomId);
  if (me == null || room == null || room.membership != Membership.invite) {
    return null;
  }
  final member = room.getState(EventTypes.RoomMember, me);
  if (member == null || member.content['is_direct'] != true) return null;
  final inviter = member.senderId;
  return inviter == me ? null : inviter;
}

/// Whether the client's current room [roomId] is a pending invite to me from
/// [inviter].
bool _invitedBy(Client client, String roomId, String me, String inviter) {
  final room = client.getRoomById(roomId);
  return room != null &&
      room.membership == Membership.invite &&
      room.getState(EventTypes.RoomMember, me)?.senderId == inviter;
}

/// The joined course that lists [sessionRoomId] among its children and has
/// [userId] as a joined member, or null.
@visibleForTesting
Room? sharedCourseListing(Client client, String sessionRoomId, String userId) =>
    client.rooms.firstWhereOrNull(
      (course) =>
          course.membership == Membership.join &&
          course.isSpace &&
          course.coursePlan != null &&
          course.spaceChildren.any((c) => c.roomId == sessionRoomId) &&
          course.getParticipants([Membership.join]).any((u) => u.id == userId),
    );

/// Accepts the direct-message invites [acceptsDmInviteAutomatically] and
/// [acceptsDmInviteForCoursemateCall] allow, as they arrive. One per account.
class HardSessionDmAutoAccept {
  final Client client;
  StreamSubscription<SyncUpdate>? _sub;
  final Set<String> _joining = {};

  /// Coursemate-call invites whose preview read is in flight: one per invite.
  final Set<String> _previewing = {};
  final SessionPreviewReader _preview;
  bool _disposed = false;

  HardSessionDmAutoAccept(
    this.client, {
    @visibleForTesting SessionPreviewReader? preview,
  }) : _preview = preview ?? _previewOf(client);

  /// The open-session list's preview read, bounded; a failure reads as null.
  static SessionPreviewReader _previewOf(Client client) => (id) async {
    try {
      final summaries = await client
          .loadRoomSummaries([id], l1Code: null)
          .timeout(const Duration(seconds: 10));
      return summaries[id];
    } catch (e, s) {
      // The invite stays pending; logged.
      ErrorHandler.logError(e: e, s: s, data: {'roomId': id});
      return null;
    }
  };

  void start() {
    // Every sync looks at every pending DM invite, not only new ones: the
    // seat that makes an invite acceptable can arrive after the invite.
    _sub = client.onSync.stream.listen((_) => _considerAll());
    _considerAll();
  }

  void _considerAll() {
    for (final room in client.rooms) {
      if (room.membership == Membership.invite) unawaited(_consider(room));
    }
    for (final room in client.rooms) {
      if (room.membership == Membership.invite) {
        unawaited(_considerCoursemateCall(room.id));
      }
    }
  }

  Future<void> _consider(Room room) async {
    if (!_joining.add(room.id)) return;
    try {
      if (!acceptsDmInviteAutomatically(client, room)) return;
      await room.join();
    } catch (e, s) {
      ErrorHandler.logError(e: e, s: s, data: {'roomId': room.id});
    } finally {
      _joining.remove(room.id);
    }
  }

  /// The coursemate rule for the invite in [roomId]: one preview read, at
  /// most one in flight per invite; joins the client's current room.
  Future<void> _considerCoursemateCall(String roomId) async {
    if (!_previewing.add(roomId)) return;
    try {
      final sessionId = await coursemateCallSession(client, roomId, _preview);
      // The local half again, on current rooms, with nothing awaited between
      // this check and the join.
      if (sessionId == null ||
          _disposed ||
          _joining.contains(roomId) ||
          !coursemateCallHolds(client, roomId, sessionId)) {
        return;
      }
      await client.getRoomById(roomId)?.join();
    } catch (e, s) {
      ErrorHandler.logError(e: e, s: s, data: {'roomId': roomId});
    } finally {
      _previewing.remove(roomId);
    }
  }

  void dispose() {
    _disposed = true;
    _sub?.cancel();
  }
}
