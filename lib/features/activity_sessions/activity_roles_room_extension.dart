import 'dart:math';

import 'package:flutter/foundation.dart';

import 'package:collection/collection.dart';
import 'package:matrix/matrix.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

import 'package:fluffychat/features/activity_sessions/activity_mode.dart';
import 'package:fluffychat/features/activity_sessions/activity_plan_model.dart';
import 'package:fluffychat/features/activity_sessions/activity_role_model.dart';
import 'package:fluffychat/features/activity_sessions/activity_roles_model.dart';
import 'package:fluffychat/features/activity_sessions/activity_room_extension.dart';
import 'package:fluffychat/features/activity_sessions/activity_session_filled_extension.dart';
import 'package:fluffychat/features/activity_sessions/play_level.dart';
import 'package:fluffychat/features/bot/utils/bot_name.dart';
import 'package:fluffychat/features/discussions/discussion_seat_room_extension.dart';
import 'package:fluffychat/pangea/common/config/environment.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/pangea/spaces/space_constants.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';

/// Whether the session counts as started: finished sessions always are;
/// otherwise every role in the plan is filled. With no plan (not yet hydrated,
/// or the activity was removed from the backend), the seat math would read
/// `0 - assigned <= 0` and misclassify every room as started — routing empty
/// orphan rooms into the chat timeline instead of the start page. Instead, a
/// plan-less room counts as started only when it has assigned roles (real
/// progress worth showing in the timeline).
@visibleForTesting
bool activityStartedGate({
  required bool finished,
  required int? planRoleCount,
  required int assignedRoleCount,
}) {
  if (finished) return true;
  if (planRoleCount == null) return assignedRoleCount > 0;
  return planRoleCount - assignedRoleCount <= 0;
}

class RoleException implements Exception {
  final String message;
  RoleException(this.message);

  @override
  String toString() => "RoleException: $message";
}

/// Whether a seat's holder has provably left the room. A role written in the
/// activity-role state event stays assigned unless a LOADED m.room.member
/// event says its holder left; `membership` is null when that event is not
/// loaded, which must count as still occupied (#7556): under lazy member
/// loading the holder — typically the bot — is routinely absent from the
/// loaded member list right after an invite refreshes it, and treating
/// "unknown" as "gone" made the bot's seat evaporate ("Waiting to fill 1
/// roles") and let the invitee overwrite it.
@visibleForTesting
bool roleHolderVacated(String? membership) =>
    membership == 'leave' || membership == 'ban';

@visibleForTesting
Map<String, ActivityRoleModel> filterAssignedRoles(
  Map<String, ActivityRoleModel> roles,
  String? Function(String userId) membershipOf,
) => Map.fromEntries(
  roles.entries.where((r) => !roleHolderVacated(membershipOf(r.value.userId))),
);

/// Whether [roles]' seat count is resting on the [roleHolderVacated] fallback
/// instead of on evidence: at least one holder has no LOADED `m.room.member`
/// event ([membershipOf] returns null), so its seat counts as occupied only
/// because nothing proves otherwise.
///
/// Member events never ride the SDK's preloaded-state path — they live in
/// their own store and come back into room state only through
/// [Room.requestParticipants] — so this is true for every session room the
/// learner hasn't opened this app session. The world map uses it to pick the
/// rooms worth a member refill before trusting their seats (#8045).
@visibleForTesting
bool hasUnresolvedSeatEvidence(
  Map<String, ActivityRoleModel>? roles,
  String? Function(String userId) membershipOf,
) => roles != null && roles.values.any((r) => membershipOf(r.userId) == null);

/// Claim guard for [ActivityRolesRoomExtension.joinActivity], keyed by role
/// ID: `updateRole` overwrites by id, so the guard must match on the same key
/// (the old name-based check on the membership-filtered map let a claim on an
/// occupied id slip through and overwrite the holder's entry).
@visibleForTesting
void guardSeatClaim({
  required String claimantId,
  required ActivityRoleModel? holder,
  required bool holderVacated,
  required bool claimantHoldsSeat,
}) {
  if (holder != null && holder.userId != claimantId && !holderVacated) {
    throw RoleException("Role already taken");
  }
  if (claimantHoldsSeat) {
    throw RoleException("User already has a role");
  }
}

extension ActivityRolesRoomExtension on Room {
  static const _adminReviewRoomIdsField = 'room_ids';

  ActivityRolesModel? get activityRoles {
    final content = getState(PangeaEventTypes.activityRole)?.content;
    if (content == null) return null;

    try {
      return ActivityRolesModel.fromJson(content);
    } catch (e, s) {
      if (!kDebugMode && !Environment.isStagingEnvironment) {
        ErrorHandler.logError(
          e: e,
          s: s,
          data: {"roomID": id, "stateEvent": content},
        );
      }
      return null;
    }
  }

  /// Null for a signed-out account: a world-map card can still build through
  /// logout, and it has no role to show (#9019).
  ActivityRoleModel? get ownRoleState {
    final userId = client.userID;
    return userId == null ? null : activityRoles?.role(userId);
  }

  /// The key the orchestrator files [userId]'s awards (and any per-seat
  /// output) under: their role id in a roleplay, and in a discussion, where
  /// every student holds the same role, their seat's key in
  /// `pangea.activity_roles` (`participant:<user id>`). Every reader of one
  /// learner's awards goes through it.
  String? awardKeyFor(String userId) {
    final roles = activityRoles;
    if (activityMode != ActivityMode.discussion) return roles?.role(userId)?.id;
    return roles?.roles.entries
        .firstWhereOrNull((e) => e.value.userId == userId)
        ?.key;
  }

  /// [awardKeyFor] the learner themselves; null for a signed-out account.
  String? get ownAwardKey {
    final userId = client.userID;
    return userId == null ? null : awardKeyFor(userId);
  }

  ActivityRole? get ownRole {
    final role = ownRoleState;
    if (role == null || activityPlan == null) return null;

    return activityPlan!.roles[role.id];
  }

  int get numRemainingRoles {
    final availableRoles = activityPlan?.roles;
    return max(0, (availableRoles?.length ?? 0) - (assignedRoles?.length ?? 0));
  }

  /// Whether the chat view shows the activity's **start page** (its role picker
  /// / waiting room) in place of the timeline.
  ///
  /// The one home for this question, because two places need the same answer and
  /// they drifted when each stated it: the chat view decides what to render, and
  /// anything asking "is the activity chat UI actually on screen?" has to agree.
  /// Note that [showActivityChatUI] does NOT answer it: that one is about
  /// whether role and summary state are locked down, not about what is being
  /// drawn.
  bool get showsActivityStartPage =>
      isActivitySession && activityId != null && !isActivityStarted;

  /// A discussion has started once it has had a seat: students who leave
  /// don't send the room back to its start page for those still reading it.
  bool get isActivityStarted => (activityMode?.endsPerSeat ?? false)
      ? (activityRoles?.roles.isNotEmpty ?? false)
      : activityStartedGate(
          finished: isActivityFinished,
          planRoleCount: activityPlan?.roles.length,
          assignedRoleCount: assignedRoles?.length ?? 0,
        );

  /// The session has ended: every non-bot role has finished or its occupant
  /// has left the room. There is no stored "ended" field; this is computed
  /// from role state and membership. Waiting for every human is deliberate,
  /// so one learner cannot end the activity for the room. It gates the
  /// automatic save (org activities.instructions.md, "Saving and goals";
  /// activity-session.instructions.md, "Completion saves itself") and the
  /// summary's whole-room parts, the header leaving and the "1st" marks; each
  /// learner's own card shows when they finish ([ActivityUserSummaries]).
  ///
  /// A discussion never ends as a whole: each student ends their own seat
  /// ([ActivityMode.endsPerSeat]), so this is always false there.
  bool get isActivityFinished {
    if (activityMode?.endsPerSeat ?? false) return false;
    final roles = activityRoles?.roles.values.where(
      (r) => r.userId != BotName.byEnvironment,
    );

    if (roles == null || roles.isEmpty) return false;
    if (!roles.any((r) => r.isFinished)) return false;

    return roles.every((r) {
      if (r.isFinished) return true;

      // if the user is in the chat (not null && membership is join),
      // then the activity is not finished for them
      final user = getParticipants().firstWhereOrNull((u) => u.id == r.userId);
      return user == null || user.membership != Membership.join;
    });
  }

  bool get hasPickedRole => ownRoleState != null;

  bool get hasCompletedRole => ownRoleState?.isFinished ?? false;

  bool get hasArchivedActivity => ownRoleState?.isArchived ?? false;

  /// The admin dashboard joined the user here to review the session, and they
  /// have not taken a role in it (#9364). Taking a role makes them a
  /// participant, so the room shows again. This only hides the room from the
  /// lists; a link still opens it, so the dashboard's Open chat link works.
  bool get isAdminReviewOnly {
    final reviewRoomIds = client
        .accountData[PangeaEventTypes.adminReviewRooms]
        ?.content[_adminReviewRoomIdsField];
    return reviewRoomIds is List &&
        reviewRoomIds.contains(id) &&
        !hasPickedRole;
  }

  bool get isActiveInActivity => hasPickedRole && !hasCompletedRole;

  /// Whether the learner can write in this session's chat: they hold a seat
  /// they haven't finished, or they are a course admin reading a discussion
  /// without a seat, who reads and posts like any member but never counts.
  /// The server mirrors a course's admins into its discussion rooms as
  /// moderators; a student in one without a seat (invited some other way)
  /// gets Join instead ([seatlessStudentInDiscussion]).
  bool get writesInActivity =>
      isActiveInActivity || (_seatlessInDiscussion && _moderates);

  /// A student who is in a discussion room without a seat in it: Join is the
  /// only way to take part, so it is offered in place of the composer.
  bool get seatlessStudentInDiscussion => _seatlessInDiscussion && !_moderates;

  bool get _seatlessInDiscussion =>
      activityMode == ActivityMode.discussion && !hasPickedRole;

  bool get _moderates =>
      client.userID != null &&
      ownPowerLevel >= SpaceConstants.powerLevelOfModerator;

  /// The Chats-list mirror of the map's `ongoingActive` pin state: the learner
  /// holds a seat, every seat is filled so the chat has really started, and
  /// their own role is neither finished nor archived. Split on the same
  /// discriminator the map uses — [numRemainingRoles] > 0 is Waiting (pending),
  /// 0 is active — over the same seat-held / own-role-live terms its session
  /// facts carry, so a session's tile and its large card can never disagree on
  /// when it is live (world-map.instructions.md, "Goal Progress").
  bool get isOngoingActiveSession =>
      isActiveInActivity && !hasArchivedActivity && numRemainingRoles == 0;

  /// Loaded membership of [userId] via [getParticipants] with the full
  /// membership filter — the DEFAULT filter drops leave/ban members, which is
  /// exactly the evidence [roleHolderVacated] needs. Null when the member
  /// event isn't loaded (lazy loading), which counts as still occupied.
  String? _membershipOf(String userId) => getParticipants(
    Membership.values,
  ).firstWhereOrNull((u) => u.id == userId)?.membership.name;

  Map<String, ActivityRoleModel>? get assignedRoles {
    final roles = activityRoles?.roles;
    if (roles == null) return null;
    return filterAssignedRoles(roles, _membershipOf);
  }

  /// True when this session's seat math is resting on unloaded member state —
  /// see [hasUnresolvedSeatEvidence]. Cheap: reads the loaded member list, never
  /// fetches. It flags the room for the world map's member-refill sweep
  /// (`WorldMapPinsManager.loadSessionParticipants`).
  bool get hasUnresolvedSeats =>
      hasUnresolvedSeatEvidence(activityRoles?.roles, _membershipOf);

  /// [plan] is the plan the caller picked [role] from. A reference session's
  /// own plan may not have hydrated yet when the learner joins straight from
  /// a start page, so the seat count falls back to it (CLIENT-F7Z).
  Future<void> joinActivity(
    ActivityRole role, {
    ActivityPlanModel? plan,
  }) async {
    final currentRoles = activityRoles ?? ActivityRolesModel.empty;
    final holder = currentRoles.roles[role.id];
    guardSeatClaim(
      claimantId: client.userID!,
      holder: holder,
      holderVacated:
          holder != null && roleHolderVacated(_membershipOf(holder.userId)),
      claimantHoldsSeat: currentRoles.roles.values.any(
        (r) =>
            r.userId == client.userID &&
            !roleHolderVacated(_membershipOf(r.userId)),
      ),
    );

    final activityRole = ActivityRoleModel(
      id: role.id,
      userId: client.userID!,
      role: role.name,
    );

    currentRoles.updateRole(activityRole);
    await client.setRoomStateWithKey(
      id,
      PangeaEventTypes.activityRole,
      "",
      currentRoles.toJson(),
    );
    if (_leavesNoOpenSeat(currentRoles, plan)) {
      await announceActivitySessionFilled();
    }
  }

  /// Whether [roles] — the role state just written, read from the written
  /// model because its sync echo has not landed yet — leaves this session with
  /// no open seat, by the same plan-role count [numRemainingRoles] uses. The
  /// room's own plan wins; [callerPlan], the plan the role was picked from,
  /// stands in until it hydrates. With neither, the caller picked a role off
  /// no plan at all, a bug worth reporting, not a state to default.
  bool _leavesNoOpenSeat(
    ActivityRolesModel roles,
    ActivityPlanModel? callerPlan,
  ) {
    final plan = activityPlan ?? callerPlan;
    if (plan == null) {
      ErrorHandler.logError(
        e: "joinActivity without a hydrated plan",
        data: {"roomId": id},
        level: SentryLevel.warning,
      );
      return false;
    }
    return filterAssignedRoles(roles.roles, _membershipOf).length >=
        plan.roles.length;
  }

  /// In a session played by call (Hard) only the bot writes a seat's finish,
  /// on the learner's finish request (activities-by-call contract, section
  /// 4): two phones rewriting the one roles event lose each other's writes
  /// (#8258). Every client-side finish write refuses there.
  void _refuseFinishWriteWhenPlayedByCall() {
    if (playLevel == PlayLevel.hard) {
      throw StateError('A Hard session seat is finished by its finish request');
    }
  }

  Future<void> continueActivity() async {
    _refuseFinishWriteWhenPlayedByCall();
    if (activityMode?.endsPerSeat ?? false) return setOwnSeatEnded(false);
    final currentRoles = activityRoles ?? ActivityRolesModel.empty;
    final role = ownRoleState;
    if (role == null || !role.isFinished) return;

    role.finishedAt = null; // Reset finished state
    currentRoles.updateRole(role);
    await client.setRoomStateWithKey(
      id,
      PangeaEventTypes.activityRole,
      "",
      currentRoles.toJson(),
    );
  }

  Future<void> finishActivity() async {
    _refuseFinishWriteWhenPlayedByCall();
    if (activityMode?.endsPerSeat ?? false) return setOwnSeatEnded(true);
    final currentRoles = activityRoles ?? ActivityRolesModel.empty;
    final role = ownRoleState;
    if (role == null || role.isFinished) return;
    role.finishedAt = DateTime.now();
    currentRoles.updateRole(role);

    await client.setRoomStateWithKey(
      id,
      PangeaEventTypes.activityRole,
      "",
      currentRoles.toJson(),
    );
  }

  /// Never offered in a discussion, where each student ends their own seat.
  Future<void> finishActivityForAll() async {
    _refuseFinishWriteWhenPlayedByCall();
    if (activityMode?.endsPerSeat ?? false) {
      throw StateError('A discussion has no End for all');
    }
    final currentRoles = activityRoles ?? ActivityRolesModel.empty;
    currentRoles.finishAll();
    await client.setRoomStateWithKey(
      id,
      PangeaEventTypes.activityRole,
      "",
      currentRoles.toJson(),
    );
  }

  /// Archives this user's finished role and returns the canonical archived-at
  /// marker it persisted — the SAME value the room state carries once the write
  /// syncs back, so a caller gets it WITHOUT racing `/sync` (reading
  /// `ownRoleState.archivedAt` right after this races the sync echo and can read
  /// null). Returns the existing archived-at when the role is already archived
  /// (no re-write), or null when there is no finished role to archive.
  ///
  /// [at] re-persists an archived-at this client already banked instead of
  /// stamping a fresh one. Every role lives in ONE shared state event, so
  /// archiving is a read-modify-write of the whole role map and a co-player
  /// archiving from a stale read drops this user's `archived_at` (#8258). The
  /// re-write that repairs that must replay the original instant, or the room
  /// would end up disagreeing with the dosage outcome already emitted against
  /// it.
  Future<DateTime?> archiveActivity({DateTime? at}) async {
    // The server archives a discussion seat on "I'm done"; a client never
    // writes a discussion's roles.
    if (activityMode?.endsPerSeat ?? false) {
      ErrorHandler.logError(
        e: 'archiveActivity called for a discussion',
        data: {'roomId': id},
        level: SentryLevel.warning,
      );
      return ownRoleState?.archivedAt;
    }
    final currentRoles = activityRoles ?? ActivityRolesModel.empty;
    final role = ownRoleState;
    if (role == null || !role.isFinished) return null;
    if (role.isArchived) return role.archivedAt;

    // UTC so the persisted archived_at (and the dosage completed_at derived from
    // it) is an unambiguous instant with an offset, never a bare local
    // wall-clock the server would have to guess a zone for.
    final archivedAt = at ?? DateTime.now().toUtc();
    role.archivedAt = archivedAt;
    currentRoles.updateRole(role);
    await client.setRoomStateWithKey(
      id,
      PangeaEventTypes.activityRole,
      "",
      currentRoles.toJson(),
    );
    return archivedAt;
  }
}
