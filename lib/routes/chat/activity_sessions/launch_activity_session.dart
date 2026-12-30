import 'dart:async';

import 'package:async/async.dart' show Result;
import 'package:matrix/matrix.dart' as sdk;
import 'package:matrix/matrix.dart' hide Result;
import 'package:sentry_flutter/sentry_flutter.dart';

import 'package:fluffychat/features/activity_sessions/activity_plan_model.dart';
import 'package:fluffychat/features/activity_sessions/activity_role_model.dart';
import 'package:fluffychat/features/activity_sessions/activity_roles_model.dart';
import 'package:fluffychat/features/activity_sessions/activity_session_constants.dart';
import 'package:fluffychat/features/activity_sessions/bot_activty_role_room_extension.dart';
import 'package:fluffychat/features/activity_sessions/play_level.dart';
import 'package:fluffychat/features/activity_sessions/unlisted_session_repair.dart';
import 'package:fluffychat/features/bot/utils/bot_name.dart';
import 'package:fluffychat/features/join_codes/join_rule_extension.dart';
import 'package:fluffychat/features/protected_courses/protected_refusal.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/constants/default_power_level.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/pangea/common/utils/named_timeout.dart';
import 'package:fluffychat/pangea/extensions/create_room_extension.dart';
import 'package:fluffychat/pangea/extensions/pangea_room_extension.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_room_types.dart';
import 'package:fluffychat/routes/world/activity_course_resolver.dart';

/// The steps [LaunchActivitySession.launchActivitySession] goes through, in
/// order. Creating the room is the step that can take a long time when the
/// homeserver is busy.
enum ActivityLaunchStage {
  findingCourses,
  creatingRoom,
  openingRoom;

  String label(L10n l10n) => switch (this) {
    findingCourses => l10n.activityLaunchFindingCourses,
    creatingRoom => l10n.activityLaunchCreatingRoom,
    openingRoom => l10n.activityLaunchOpeningRoom,
  };
}

extension LaunchActivitySession on Client {
  /// Create an activity session room and share it into every joined
  /// course space whose plan includes the activity with a matching L2,
  /// so teachers and coursemates can see and join the session.
  ///
  /// [primarySpace] (the space the user launched from, if any) is always
  /// included. With no matching spaces the session is created private
  /// with a plain knock join rule.
  ///
  /// Returns once the room's initial state has reached the local store (or
  /// after 10 seconds without it). Course sharing and the bot invite may
  /// still be running.
  ///
  /// [playLevel] is how the starter chose to play; it is written once into the
  /// plan reference as `play_level` (see [PlayLevel.storedFor]), with what a
  /// goal pays at that level as `goal_xp`.
  ///
  /// [openedFromCanDoId] is the Can-Do the activity was opened from, if any.
  /// The one the session counts toward ([ActivityCourseResolver.sessionCanDo])
  /// is written with it as `can_do_id`, and left out when it can't be learned.
  ///
  /// [onStage] reports each step as it starts, so a waiting learner can be
  /// told what is happening.
  ///
  /// With [primarySpace], listing the session there is tried before this
  /// returns, for a session with Pangea Bot as for one with other people. If
  /// a Protected course's control refuses it, the session is left and
  /// forgotten and the refusal is thrown, so no session is left that no
  /// course owns and no control applies to (#612: a bot session left
  /// unlinked showed on the course's pages but could not be opened from
  /// them). Any other failure to list it is reported and the session goes
  /// on, as sharing always has: a network blip must not take a learner's
  /// session away.
  Future<String> launchActivitySession(
    ActivityPlanModel activity,
    ActivityRole? role, {
    Room? primarySpace,
    PlayLevel playLevel = PlayLevel.easy,
    String? openedFromCanDoId,
    void Function(ActivityLaunchStage stage)? onStage,
  }) async {
    onStage?.call(ActivityLaunchStage.findingCourses);
    // The join code doesn't depend on which courses match, so it is requested
    // alongside the course lookup rather than after it.
    final joinCode = requestJoinCodeOrNull();
    // Beside the course lookup too, which reads the same course outline.
    final canDo = _sessionCanDo(
      activity.activityId,
      course: primarySpace,
      openedFromCanDoId: openedFromCanDoId,
    );

    List<Room> matching = [];
    try {
      // Bounded: this runs inside a blocking loading dialog; a slow or
      // hung backend must not lock the UI. Sharing uses whatever courses DID
      // resolve; completeness only gates the source_course_id pin elsewhere.
      matching =
          (await ActivityCourseResolver.matchingCourseSpaces(
                this,
                activity.activityId,
                activity.req.targetLanguage,
              ).timeoutNamed(
                const Duration(seconds: 10),
                'matchingCourseSpaces: launch activity session',
              ))
              .matches;
    } catch (e, s) {
      // Sharing is best-effort; session creation must not fail on it.
      ErrorHandler.logError(
        e: e,
        s: s,
        data: {'activityId': activity.activityId},
        level: SentryLevel.warning,
      );
    }
    final spaces = <String, Room>{
      ?primarySpace?.id: ?primarySpace,
      for (final space in matching) space.id: space,
    };

    final joinRules = await generateCustomJoinRules(
      spaces.isEmpty ? JoinRules.knock : JoinRules.knockRestricted,
      allowRoomIds: spaces.keys.toList(),
      joinCode: joinCode,
    );

    final sessionCanDo = await canDo;
    final storedLevel = PlayLevel.storedFor(
      playLevel,
      seats: activity.req.numberOfParticipants,
    );

    onStage?.call(ActivityLaunchStage.creatingRoom);
    final roomID = await createPangeaRoom(
      createRoom(
        creationContent: {
          'type': "${PangeaRoomTypes.activitySession}:${activity.activityId}",
        },
        visibility: sdk.Visibility.private,
        name: activity.title,
        topic: activity.description,
        initialState: [
          // Thin reference, not the embedded plan: the body stays canonical in
          // CMS and is fetched live per-viewer. Pin the version at creation so
          // scoring is stable against later owner edits. See org
          // activities.instructions.md, "Editing semantics".
          StateEvent(
            type: PangeaEventTypes.activityPlan,
            content: {
              ActivitySessionConstants.activityId: activity.activityId,
              if (activity.versionId != null)
                ActivitySessionConstants.versionId: activity.versionId,
              if (primarySpace != null)
                ActivitySessionConstants.sourceCourseId: primarySpace.id,
              ActivitySessionConstants.playLevel: storedLevel.value,
              ActivitySessionConstants.goalXp: storedLevel.goalXp,
              if (sessionCanDo.asValue case final canDo?)
                ActivitySessionConstants.canDoId: canDo.value,
            },
          ),
          if (activity.sessionAvatarURL case final avatarURL?)
            StateEvent(
              type: EventTypes.RoomAvatar,
              content: {'url': avatarURL.toString()},
            ),
          if (role != null)
            StateEvent(
              type: PangeaEventTypes.activityRole,
              content: ActivityRolesModel({
                role.id: ActivityRoleModel(
                  id: role.id,
                  userId: userID!,
                  role: role.name,
                ),
              }).toJson(),
            ),
          joinRules,
          // Pin history visibility to `shared` at creation rather than relying
          // on the server default. A session room is a shared, course-scoped
          // conversation: a teacher who joins to review it — or a coursemate who
          // knocks in partway through — must be able to read what was said
          // BEFORE they joined, which the `joined`/`invited` defaults forbid.
          // Sending it as INITIAL state also means it is set atomically at
          // creation, so there is no window in which early messages land under a
          // stricter rule and stay unreadable forever.
          //
          // `shared` (not `world_readable`): history is open to room members,
          // never to non-members, and the room is created `private` with a
          // knock/knock-restricted join rule, so membership stays the gate.
          //
          // Rooms created before this shipped keep whatever default they got;
          // history visibility is not retroactive, so this fixes the future
          // only, and readers must still degrade gracefully to post-join-only
          // history for older sessions.
          StateEvent(
            type: EventTypes.HistoryVisibility,
            content: {'history_visibility': HistoryVisibility.shared.text},
          ),
        ],
        // Seeds the bot at PL 50 so it can write its state events without
        // the self-promotion dance that overloaded staging Synapse
        // (pangea-bot#1409). Same bot-id source as the invite below.
        powerLevelContentOverride: RoomDefaults.defaultPowerLevelsContent(
          ownUserId: userID!,
          botUserId: BotName.byEnvironment,
        ),
      ),
      waitForSync: false,
    );

    onStage?.call(ActivityLaunchStage.openingRoom);
    // One bounded wait for the room's initial state serves both the launcher
    // and the background setup below: two concurrent waits on the same room
    // reported one slow creation twice (CLIENT-EW3 and CLIENT-F2B).
    final sessionState = _waitForSessionState(roomID);

    final course = primarySpace;
    if (course != null) {
      // Claimed so [UnlistedSessionRepair] leaves this session's listing to
      // the launch. The launch lists it even when the repair got to the room
      // first: only the launch abandons a session a control refuses.
      SessionCourseListingClaims.of(this).claim(roomID);
      await sessionState;
      await _linkOrAbandon(roomID, course);
      spaces.remove(course.id);
    }

    // Course sharing and the bot invite are best-effort, so they finish behind
    // the chat instead of behind the loading dialog (#9297).
    unawaited(
      _finishActivitySessionSetup(roomID, spaces.values.toList(), sessionState),
    );

    await sessionState;
    return roomID;
  }

  /// [ActivityCourseResolver.sessionCanDo], waited for no longer than the
  /// course lookup it runs beside. A failure is reported and never thrown: the
  /// session starts without a saved Can-Do, and counts as one made before
  /// Can-Dos were saved.
  Future<Result<String?>> _sessionCanDo(
    String activityId, {
    required Room? course,
    required String? openedFromCanDoId,
  }) async {
    Result<String?> result;
    try {
      result =
          await ActivityCourseResolver.sessionCanDo(
            activityId,
            course: course,
            openedFromCanDoId: openedFromCanDoId,
          ).timeoutNamed(
            const Duration(seconds: 10),
            'sessionCanDo: launch activity session',
          );
    } catch (e, s) {
      result = Result.error(e, s);
    }
    if (result.asError case final error?) {
      ErrorHandler.logError(
        e: error.error,
        s: error.stackTrace,
        data: {'activityId': activityId, 'courseId': ?course?.id},
        level: SentryLevel.warning,
      );
    }
    return result;
  }

  /// Lists [roomID] in [course]. A Protected course control refusing it
  /// leaves and forgets the session and rethrows the refusal; any other
  /// failure is reported and the session goes on, as sharing always has, and
  /// [UnlistedSessionRepair] is left to list it.
  Future<void> _linkOrAbandon(String roomID, Room course) async {
    if (getRoomById(roomID) == null) {
      // The wait for the room gave up, and reported it.
      // addSpaceChildKeepingParents writes nothing for a room this device
      // does not hold, so the repair lists it once it arrives.
      SessionCourseListingClaims.of(this).handBack(roomID);
      return;
    }
    try {
      await course.addSpaceChildKeepingParents(roomID);
    } catch (e, s) {
      if (ProtectedRefusal.fromError(e) == null) {
        SessionCourseListingClaims.of(this).handBack(roomID);
        ErrorHandler.logError(
          e: e,
          s: s,
          data: {'roomId': roomID, 'spaceId': course.id},
          level: SentryLevel.warning,
        );
        return;
      }
      try {
        // Forgetting needs the leave to have happened; a failed leave is
        // reported below and cannot be forgotten anyway.
        await leaveRoom(roomID);
        await forgetRoom(roomID);
      } catch (leaveError, leaveStack) {
        // The refusal below is still what the learner is told; a session
        // left behind is reported.
        ErrorHandler.logError(
          e: leaveError,
          s: leaveStack,
          data: {'roomId': roomID, 'spaceId': course.id},
        );
      }
      rethrow;
    }
  }

  /// Waits, bounded, for [roomID]'s initial state to reach the local store.
  /// Synapse delivers a new room in two syncs: the create event and the
  /// creator's join first, the rest of the initial state (activity reference,
  /// roles) in the next. Opening the session between the two shows the start
  /// page without the launcher's role, and reads the latest activity version
  /// instead of the pinned one.
  Future<void> _waitForSessionState(String roomID) async {
    bool arrived() =>
        getRoomById(roomID)?.getState(PangeaEventTypes.activityPlan) != null;
    if (arrived()) return;
    try {
      // Stream.timeout (not Future.timeout) so the sync listener is cancelled
      // when the wait gives up.
      await onSync.stream
          .where((_) => arrived())
          .timeout(const Duration(seconds: 10))
          .first;
    } on TimeoutException catch (e, s) {
      // Open the session anyway; the room panel waits for the room itself.
      ErrorHandler.logError(
        e: e,
        s: s,
        data: {'roomId': roomID},
        level: SentryLevel.warning,
      );
    }
  }

  Future<void> _finishActivitySessionSetup(
    String roomID,
    List<Room> spaces,
    Future<void> sessionState,
  ) async {
    try {
      // Sharing needs the room in the local store (addSpaceChildKeepingParents
      // skips a room it cannot resolve); the launcher's wait for the room's
      // initial state covers that.
      await sessionState;
    } catch (_) {
      // silent-ok: the launcher awaits the same future and reports it;
      // sharing and the invite below are still worth attempting.
    }

    for (final space in spaces) {
      try {
        await space.addSpaceChildKeepingParents(roomID);
      } catch (e, s) {
        // One space failing to attach must not block the others or the
        // session itself (e.g. insufficient power level in that space).
        ErrorHandler.logError(
          e: e,
          s: s,
          data: {'roomId': roomID, 'spaceId': space.id},
          level: SentryLevel.warning,
        );
      }
    }

    // Invite the bot so it is present in every session from the start — idle (no
    // role, no messages) until the room admin chooses "play with bot", which
    // writes pangea.bot_participant (the bot's gate to claim a role). On the
    // "invite a friend" path no marker is written, so the seat stays open and the
    // bot moderates silently once the friend joins (#2595, #7027).
    //
    // Best-effort AND by room id (not the local Room object): inviteUser targets
    // the homeserver directly, so it neither fails session creation on a transient
    // invite error nor races the fresh room syncing into the local store — the old
    // getRoomById(roomID) == null path silently skipped the invite, leaving the
    // marker written but no bot in the room.
    try {
      await inviteUser(roomID, BotName.byEnvironment);
    } catch (e, s) {
      // silent-ok: a refusal because the bot already joined (the play-with-bot
      // dialog invited it first) means the invite's work is done.
      if (!isBotAlreadyJoinedRefusal(e, BotName.byEnvironment)) {
        ErrorHandler.logError(
          e: e,
          s: s,
          data: {'roomId': roomID},
          level: SentryLevel.warning,
        );
      }
    }
  }
}
