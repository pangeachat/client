import 'dart:async';

import 'package:flutter/foundation.dart';

import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/activity_sessions/activity_plan_model.dart';
import 'package:fluffychat/features/activity_sessions/activity_plan_repo.dart';
import 'package:fluffychat/features/activity_sessions/activity_roles_model.dart';
import 'package:fluffychat/features/activity_sessions/activity_roles_room_extension.dart';
import 'package:fluffychat/features/activity_sessions/activity_room_extension.dart';
import 'package:fluffychat/features/activity_sessions/play_level.dart';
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
    await room.joinActivity(open.first, plan: plan);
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
