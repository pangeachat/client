import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:async/async.dart' show Result;
import 'package:go_router/go_router.dart';
import 'package:matrix/matrix.dart' hide Result;

import 'package:fluffychat/features/activity_sessions/activity_mode.dart';
import 'package:fluffychat/features/activity_sessions/activity_plan_model.dart';
import 'package:fluffychat/features/activity_sessions/activity_plan_repo.dart';
import 'package:fluffychat/features/activity_sessions/activity_role_model.dart';
import 'package:fluffychat/features/activity_sessions/activity_roles_room_extension.dart';
import 'package:fluffychat/features/activity_sessions/activity_room_extension.dart';
import 'package:fluffychat/features/activity_sessions/activity_session_discovery.dart';
import 'package:fluffychat/features/activity_sessions/activity_session_preview_repo.dart';
import 'package:fluffychat/features/activity_sessions/discovered_sessions_cache.dart';
import 'package:fluffychat/features/activity_sessions/play_level.dart';
import 'package:fluffychat/features/analytics/xp_values.dart';
import 'package:fluffychat/features/attention_badges/course_ping_store.dart';
import 'package:fluffychat/features/join_codes/knocked_rooms_extension.dart';
import 'package:fluffychat/features/navigation/panel_focus.dart';
import 'package:fluffychat/features/navigation/panel_token.dart';
import 'package:fluffychat/features/navigation/room_close_location.dart';
import 'package:fluffychat/features/navigation/room_id_url.dart';
import 'package:fluffychat/features/navigation/route_paths.dart';
import 'package:fluffychat/features/navigation/token_params/activity_token.dart';
import 'package:fluffychat/features/navigation/token_params/room_token.dart';
import 'package:fluffychat/features/navigation/workspace_nav.dart';
import 'package:fluffychat/features/quests/quests_client_extension.dart';
import 'package:fluffychat/features/quests/repo/pending_translation_reread.dart';
import 'package:fluffychat/features/room_summaries/activity_session_previews_extension.dart';
import 'package:fluffychat/features/room_summaries/room_summaries_model.dart';
import 'package:fluffychat/features/room_summaries/room_summary_extension.dart';
import 'package:fluffychat/features/tutorials/tutorial_enum.dart';
import 'package:fluffychat/features/tutorials/tutorial_model.dart';
import 'package:fluffychat/features/tutorials/tutorial_overlay_controller.dart';
import 'package:fluffychat/features/tutorials/tutorial_seen_backfill.dart';
import 'package:fluffychat/features/tutorials/tutorial_sequences.dart';
import 'package:fluffychat/features/tutorials/tutorial_step_model.dart';
import 'package:fluffychat/features/tutorials/tutorial_target.dart';
import 'package:fluffychat/features/tutorials/tutorial_target_ids.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/config/environment.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/pangea/common/utils/named_timeout.dart';
import 'package:fluffychat/pangea/extensions/leave_room_extension.dart';
import 'package:fluffychat/pangea/extensions/pangea_room_extension.dart';
import 'package:fluffychat/routes/chat/activity_sessions/archived_session_controller.dart';
import 'package:fluffychat/routes/chat/activity_sessions/confirmed_role_session_controller.dart';
import 'package:fluffychat/routes/chat/activity_sessions/full_session_controller.dart';
import 'package:fluffychat/routes/chat/activity_sessions/not_started_session_controller.dart';
import 'package:fluffychat/routes/chat/activity_sessions/select_role_session_controller.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';
import 'package:fluffychat/routes/world/map_context.dart';
import 'package:fluffychat/widgets/adaptive_dialogs/show_ok_cancel_alert_dialog.dart';
import 'package:fluffychat/widgets/announcing_snackbar.dart';
import 'package:fluffychat/widgets/future_loading_dialog.dart';
import 'package:fluffychat/widgets/matrix.dart';

enum SessionState {
  /// The room hasn't been created yet.
  notStarted,

  /// The room exists and all roles are full. The user cannot get a role in this session.
  selectedSessionFull,

  /// The room exists or is being created, but the user hasn't confirmed a role yet.
  selectRole,

  /// The user has confirmed their role.
  confirmedRole,

  /// The backend confirmed the activity no longer exists (404) AND there is a
  /// session to review. The page is read-only: it renders the plan recovered
  /// from legacy room state when one exists, else the archived fallback body —
  /// never role selection.
  archived,
}

/// Whether a confirmed-removed activity renders the read-only archived view
/// and its "no longer supported" notice.
///
/// The removed-activity ladder is scoped to session ROOMS: every rung renders
/// what the room itself holds — the plan it kept, else each role's occupant
/// and earned diamonds — so a learner or their teacher can always reopen an
/// old session and see who played it and how far they got
/// (activity-start-page.instructions.md, "When the activity can't be fetched").
/// Reached WITHOUT a session, as a bare world-map pin is, there is no such
/// thing to review: the archived body would render empty and the notice would
/// tell the learner an activity they never ran is out of date (#7918). That
/// case is a plain not-found instead.
bool archivedSessionGate({
  required bool activityRemoved,
  required bool hasSessionRoom,
}) => activityRemoved && hasSessionRoom;

/// Whether the archived view offers a way out of the session room.
///
/// A removed activity's session can never be continued or finished — no one
/// else can be invited into it — so without this the room sits in the chat
/// list forever with no exit (#8064). Offered only to a learner actually
/// joined: an observer previewing the room has nothing to leave.
bool archivedLeaveGate({
  required bool isArchived,
  required Membership? membership,
}) => isArchived && membership == Membership.join;

class ActivitySessionStartPage extends StatefulWidget {
  final String activityId;
  final String? roomId;
  final String? parentId;
  final bool launch;

  /// Whether the join list offers only the sessions [parentId] lists (#9026).
  /// True when the page was opened from that course; false for a bare map pin,
  /// whose [parentId] is only a resolved guess to attribute a new session to,
  /// while its green came from every joined course.
  final bool scopeSessionsToCourse;

  /// Whether the course is still being looked up, so a null [parentId] means
  /// "not known yet" rather than "none". The page shows at once either way;
  /// only what depends on the course waits, so a session can't start
  /// attributed to no course (#10363).
  final bool parentPending;

  const ActivitySessionStartPage({
    super.key,
    required this.activityId,
    required this.parentId,
    this.roomId,
    this.launch = false,
    this.scopeSessionsToCourse = false,
    this.parentPending = false,
  });

  @override
  ActivitySessionStartState createState() => ActivitySessionStartState();
}

class ActivitySessionStartState extends State<ActivitySessionStartPage> {
  bool loading = true;

  /// Set while the start is a step in (the level choice): the top-left back
  /// goes back that one step instead of leaving the page.
  final ValueNotifier<VoidCallback?> stepBack = ValueNotifier(null);

  /// Whether the open-session summaries are still being fetched (a cache miss —
  /// no data from the map's discovery). Drives the CTA's loading indicator so the
  /// join/start choice never flashes "Start" before the sessions land.
  bool _summariesLoading = true;

  /// Whether this page's own read has ended for the session it shows, answered
  /// or failed. [_summariesLoading] can't say: discovery may have cached this
  /// activity's sessions without the one the learner is invited to.
  bool _sessionReadEnded = false;

  /// The page's read of its plan has not ended. The plan may be on screen
  /// already, from the copy on the device, but its uploaded pictures may have
  /// no address yet.
  bool planReadPending = false;

  Object? error;

  /// The backend confirmed this activity no longer exists (404). [activity]
  /// may still be populated from the plan embedded in legacy room state; when
  /// it stays null the view renders the archived fallback from room state
  /// alone. Distinct from [error], a transient failure the view shows as an
  /// error, with no retry button.
  bool activityRemoved = false;

  ActivityPlanModel? activity;

  /// Reads the plan again while it is shown in its original language and its
  /// translation is on its way.
  PendingTranslationReread<ActivityPlanLookup>? _translationReread;

  /// About as long as one translation takes.
  static const Duration _translationInterval = Duration(seconds: 3);

  /// Whether the page says that its text is being translated.
  bool get translating => _translationReread?.isActive ?? false;
  late ActivitySessionSummariesModel _roomSummariesModel;

  /// The learner's saved sessions of this activity outside the course in
  /// context (#9559), for the finished view's "Other courses".
  Map<String, RoomSummaryResponse> _otherCompletedSessions = const {};

  /// The ones among [_otherCompletedSessions] still being read.
  final Set<String> _otherCompletedBeingRead = {};

  bool showInstructions = false;

  final ScrollController scrollController = ScrollController();

  /// The hero, role cards included, so the page can keep them in view.
  final GlobalKey heroKey = GlobalKey();

  /// Scrolls the page so the role cards stay in view once the goals appear
  /// above the buttons and take some of the page's height (#9929).
  void revealRoleCards() {
    final hero = heroKey.currentContext;
    if (hero == null) return;
    Scrollable.ensureVisible(
      hero,
      duration: const Duration(milliseconds: 250),
      curve: Curves.easeOut,
      alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
    );
  }

  StreamSubscription? _tutorialRoomStateSubscription;

  /// The role currently picked (not yet confirmed) during role selection,
  /// published by [SelectRoleSessionController] — the roles tutorial's armed
  /// step listens for the pick, which is the thing it asked for.
  final ValueNotifier<String?> pickedRoleNotifier = ValueNotifier(null);

  /// The ping this page's opening answered, if any: its session keeps the
  /// bell in the list of open sessions and is the one Join prefers (#8319).
  CoursePing? followedPing;

  /// Opening the pinged activity is acting on its ping, however the learner
  /// got here: the Catch up row, the activity's card, a map pin or a push
  /// (attention-badges.instructions.md, "When a badge clears").
  Future<void> _actOnPing() async {
    final activityId = widget.activityId;
    final ping = await CoursePingStore.of(Matrix.of(context).client).actOn(
      activityId,
      // A bare map pin's course is a guess: the ping may be another's.
      courseId: widget.scopeSessionsToCourse ? widget.parentId : null,
      sessionRoomId: widget.roomId,
    );
    if (!mounted || ping == null || activityId != widget.activityId) return;
    setState(() => followedPing = ping);
  }

  @override
  void initState() {
    super.initState();
    unawaited(_actOnPing());
    _initSummariesFromCache();
    _load();

    DiscoveredSessionsCache.instance.addListener(_onDiscoveredSessionsChanged);
    PanelFocusController.instance.addListener(_onPanelFocusChanged);
    _syncTutorialRegistration();
    _subscribeTutorialRoomState();
    // Re-asks, because a trigger keeps asking (see
    // TutorialOverlayController.isPending): the profile reports every tutorial
    // as seen until it loads, so its arrival is a trigger of its own — and so
    // is the veteran backfill's evaluation, which may be about to mark the
    // roles tutorial seen.
    MatrixState.pangeaController.userController.initCompleter.future.then(
      (_) => _maybeStartStartPageTutorials(),
    );
    TutorialSeenBackfill.instance.ensureResolved().then(
      (_) => _maybeStartStartPageTutorials(),
    );
    _maybeStartStartPageTutorials();
  }

  /// Seed the summaries from the world map's discovery cache when we arrived from
  /// a pin it already knows is joinable — an instant join list, no spinner. On a
  /// miss the model starts empty and [_summariesLoading] stays true, so the CTA
  /// shows a spinner until [_loadSummary] lands. Either way [_loadSummary] still
  /// fetches: the cache can hold a session whose members have since left, which
  /// nothing in B's sync will ever correct (#8150), so a seeded render is a
  /// stale-while-revalidate, not a fetch skip. Opened from a course, only the
  /// sessions that course lists are offered ([_sessionScope], #9026).
  void _initSummariesFromCache() {
    final cached = DiscoveredSessionsCache.instance.forActivity(
      widget.activityId,
      course: _sessionScope,
    );
    _roomSummariesModel = ActivitySessionSummariesModel(
      cached ?? {},
      activityId: widget.activityId,
    );
    _summariesLoading = cached == null;
    _sessionReadEnded = false;
  }

  /// Keep the join list live while the page stays open, from the same cache
  /// the course page renders its Open state from (#9134). Discovery re-reads
  /// the course spaces on sync, and a session filling announces itself into
  /// them (#8735), so a session that fills while the learner waits stops being
  /// offered. Laid over the page's own read rather than replacing it:
  /// discovery leaves out sessions the learner has joined and the page's
  /// per-room extras.
  ///
  /// The map reads live sessions only, so a session that ends or empties
  /// drops out of the cache instead of arriving in its new state. One this
  /// page still shows as live is re-read here, the page's own read of this
  /// activity, which answers it as it is now. Sessions the learner is in or
  /// invited to, and a linked room no joined course lists, are not in the
  /// map's read and are left alone.
  void _onDiscoveredSessionsChanged() {
    if (!mounted) return;
    final cached = DiscoveredSessionsCache.instance.forActivity(
      widget.activityId,
      course: _sessionScope,
    );
    final client = Matrix.of(context).client;
    // Against the map's whole read, not this page's course scope: the linked
    // room may be another of the learner's courses' session.
    final gone = _roomSummariesModel.liveSessionsMissingFrom(
      DiscoveredSessionsCache.instance.forActivity(widget.activityId) ??
          const {},
      keep: (id) =>
          (id == widget.roomId &&
              !client.joinedCourseSpaces.any(
                (course) => course.spaceChildIds.contains(id),
              )) ||
          client.getRoomById(id)?.membership == Membership.join ||
          client.getRoomById(id)?.membership == Membership.invite,
    );
    if (cached != null) {
      setState(
        () => _roomSummariesModel = _roomSummariesModel.withPreviews(cached),
      );
      _maybeStartStartPageTutorials();
    }
    if (gone.isNotEmpty && !_rereadingGoneSessions) {
      _rereadingGoneSessions = true;
      _loadSummary().whenComplete(() => _rereadingGoneSessions = false);
    }
  }

  /// A re-read for sessions the map's read dropped is under way.
  bool _rereadingGoneSessions = false;

  @override
  void didUpdateWidget(covariant ActivitySessionStartPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.roomId != widget.roomId ||
        oldWidget.activityId != widget.activityId) {
      // The same activity opened on another session, as Join on a Catch up
      // row or a tapped push does with its page already open, is acting too.
      if (oldWidget.activityId != widget.activityId) followedPing = null;
      unawaited(_actOnPing());
      setState(() {
        showInstructions = false;
        _initSummariesFromCache();
      });
      _load();
      _syncTutorialRegistration();
      _subscribeTutorialRoomState();
    } else if (_scopeId(oldWidget) != _scopeId(widget)) {
      // The sessions on the page are the other scope's.
      setState(_initSummariesFromCache);
      unawaited(_loadSummary());
    }
    // Unconditional: the launch flag alone flips [_sessionState] to role
    // selection with no id change, and narrow layouts publish no focus token
    // that would otherwise re-ask.
    _maybeStartStartPageTutorials();
  }

  /// The course that scopes [page]'s join list, by id ([_sessionScope]).
  static String? _scopeId(ActivitySessionStartPage page) =>
      page.scopeSessionsToCourse ? page.parentId : null;

  /// A page taken out of the tree is cut off from its ancestors while
  /// [mounted] still says true, so it stops hearing the map's reads until it
  /// is put back.
  @override
  void deactivate() {
    DiscoveredSessionsCache.instance.removeListener(
      _onDiscoveredSessionsChanged,
    );
    super.deactivate();
  }

  @override
  void activate() {
    super.activate();
    DiscoveredSessionsCache.instance.addListener(_onDiscoveredSessionsChanged);
  }

  @override
  void dispose() {
    // The next activity opens at the usual height until its CTAs measure.
    ActivitySheetCtaHeight.set(ActivitySheetCtaHeight.defaultHeight);
    _translationReread?.cancel();
    scrollController.dispose();
    pickedRoleNotifier.dispose();
    stepBack.dispose();
    DiscoveredSessionsCache.instance.removeListener(
      _onDiscoveredSessionsChanged,
    );
    PanelFocusController.instance.removeListener(_onPanelFocusChanged);
    _tutorialRoomStateSubscription?.cancel();
    _unregisterTutorialLaunchers();
    // A sequence this page owns can't be shown by anyone else — give it up so
    // anything queued behind it isn't stranded. Progress is already saved.
    _tutorials.releaseSequence(TutorialSequences.openSessionsSequence);
    _tutorials.releaseSequence(TutorialSequences.activityRolesSequence);
    super.dispose();
  }

  /// Back out of a session viewed from the join list: leave it if no role
  /// was picked (joining only to look shouldn't keep you a member), then
  /// return to the activity, which lands on its join list again. Only this
  /// arrow leaves: browser or phone back keeps the room joined (an open
  /// question in activity-start-page.instructions.md).
  void backToJoinList() {
    final room = activityRoom;
    if (room != null &&
        room.membership == Membership.join &&
        !room.hasPickedRole) {
      unawaited(_leaveViewedSession(room));
    }
    context.go(
      WorkspaceNav.closeActivitySession(
        GoRouterState.of(context).uri,
        widget.activityId,
      ),
    );
  }

  Future<void> _leaveViewedSession(Room room) async {
    try {
      await room.leaveIgnoringUnknownRoom();
    } catch (e, s) {
      ErrorHandler.logError(e: e, s: s, data: {'roomId': room.id});
    } finally {
      await ActivitySessionPreviewRepo.remove(room.id);
    }
  }

  Room? get activityRoom => widget.roomId != null
      ? Matrix.of(context).client.getRoomById(widget.roomId!)
      : null;

  Room? get courseParent => widget.parentId != null
      ? Matrix.of(context).client.getRoomById(widget.parentId!)
      : null;

  /// The session room, while the learner has not answered an invite to it.
  /// Only a roleplay's: a discussion is entered through Join, never an invite.
  Room? get invitedRoom {
    final room = activityRoom;
    return room != null &&
            room.isPendingInvite &&
            room.activityMode == ActivityMode.roleplay
        ? room
        : null;
  }

  /// What one goal pays in the session on this page: what the session saved,
  /// from its room once that has synced, else from its preview. Before there
  /// is a session, what the level picked for it will pay.
  int get goalXp {
    final roomId = widget.roomId;
    if (roomId == null) return PlayLevelIntent.peek(widget.activityId).goalXp;
    final room = activityRoom;
    return room?.getState(PangeaEventTypes.activityPlan) != null
        ? room!.goalXp
        : _roomSummariesModel.getRoomSummary(roomId)?.goalXp ?? kGoalXp;
  }

  /// A new session can't be made yet: its course isn't known, or the plan's
  /// pictures have no address, one of which becomes the session's avatar.
  bool get awaitingLaunch =>
      widget.roomId == null && (widget.parentPending || planReadPending);

  /// The preview hasn't said yet which seats are taken in the session a ping,
  /// a push or a link led to, or whether it can still be joined, so the page
  /// can't offer a seat in it. A member's seats come from the room instead.
  bool get awaitingLinkedSession =>
      widget.roomId != null &&
      activityRoom?.membership != Membership.join &&
      !_sessionReadEnded;

  /// The session this learner is invited to has finished. Only the preview
  /// can say, because an invite's local state carries no roles. Finished is
  /// asked apart from full, since a finished session can still have a seat
  /// open on paper when a player left.
  bool get invitedSessionFinished =>
      invitedRoom != null &&
      _roomSummariesModel.getRoomSummary(widget.roomId!)?.isFinished == true;

  /// The course whose listing filters the sessions this page offers, or null
  /// for every joined course's — so a pin the map showed joinable always finds
  /// its session here, never a green pin that dead-ends at Start (#9026).
  Room? get _sessionScope => widget.scopeSessionsToCourse ? courseParent : null;

  /// Whether nobody new can join the session on show
  /// ([RoomSummaryResponse.closedToNewMembers]), as of the page's last read.
  bool get sessionClosedToNewMembers {
    final roomId = widget.roomId;
    return roomId != null &&
        _roomSummariesModel.getRoomSummary(roomId)?.closedToNewMembers == true;
  }

  /// Whether a ping, a push or a link led to a session this learner cannot
  /// join: closed to new members, and they hold no invite to it (the page's
  /// read clears the mark for an invitee, [openToInvitees]).
  bool get linkedSessionClosed =>
      sessionClosedToNewMembers && activityRoom?.membership != Membership.join;

  Map<String, ActivityRoleModel> get assignedRoles {
    final roomId = widget.roomId;
    if (roomId == null) return {};

    final activityRoom = this.activityRoom;
    if (activityRoom != null && activityRoom.membership == Membership.join) {
      return activityRoom.assignedRoles ?? {};
    }

    return _roomSummariesModel.getRoomSummary(roomId)?.joinedUsersWithRoles ??
        {};
  }

  void toggleInstructions() {
    setState(() {
      showInstructions = !showInstructions;
    });
  }

  /// Whether the plan on screen is already the one the session is pinned to,
  /// so the page needn't empty while it is read again (#10120). Another
  /// version's plan can't stand in for it: its role ids differ.
  bool get _showsSessionPlan {
    final pinned = activityRoom?.pinnedActivityVersionId;
    return pinned != null &&
        activity?.activityId == widget.activityId &&
        activity?.versionId == pinned;
  }

  /// The plan this page can show before its read: the one on screen when it
  /// is still the right one, else the copy on the device. A session's must be
  /// the version it is pinned to, since role ids differ between versions and
  /// another's would show taken roles as open (#8213). So a session whose
  /// version isn't known here waits for the read.
  ActivityPlanModel? get _planOnDevice {
    if (_showsSessionPlan) return activity;
    final pinned = activityRoom?.pinnedActivityVersionId;
    if (widget.roomId != null && pinned == null) return null;
    final repo = ActivityPlanRepo.instance;
    if (repo.isKnownRemoved(widget.activityId)) return null;
    return repo.cachedPlan(widget.activityId, version: pinned);
  }

  Future<void> _load() async {
    final activityId = widget.activityId;
    final roomId = widget.roomId;
    final planOnDevice = _planOnDevice;
    _translationReread?.cancel();
    _translationReread = null;
    setState(() {
      activity = planOnDevice ?? activity;
      loading = planOnDevice == null;
      planReadPending = true;
      error = null;
      activityRemoved = false;
    });
    // Beside the activity's read, which it needs nothing from. Never awaited,
    // so a slow or stalled read of the sessions cannot block the
    // activity-or-error render (#7085, #7159).
    unawaited(_loadSummary());
    try {
      await _loadActivity();
    } catch (e, s) {
      // A plan already on screen is still good when its read fails.
      if (_stillShows(activityId, roomId) && planOnDevice == null) error = e;
      ErrorHandler.logError(
        e: e,
        s: s,
        data: {
          "activityId": activityId,
          "roomId": roomId,
          "parentId": widget.parentId,
        },
      );
    }
    if (!_stillShows(activityId, roomId)) return;
    setState(() {
      loading = false;
      planReadPending = false;
    });
    // Some saved sessions are known to be in the learner's language only by
    // their plan, so ones the sessions' read passed over may count now.
    if (_sessionReadEnded) unawaited(_loadOtherCompletedSessions());
    _maybeStartStartPageTutorials();
  }

  /// Whether the page still shows what a read was started for. The page stays
  /// while its session changes, and the change starts a read of its own, so an
  /// older one must not replace its answer.
  bool _stillShows(String activityId, String? roomId) =>
      mounted && widget.activityId == activityId && widget.roomId == roomId;

  Future<void> _loadSummary() async {
    if (!mounted) return;
    final activityId = widget.activityId;
    final roomId = widget.roomId;
    try {
      await _fetchSummaries();
    } catch (e, s) {
      // Summaries are non-essential (member counts / role availability); a slow
      // or stalled preview read must not block or fail the activity render, so
      // degrade to the empty model initialized in initState (#7085, #7159).
      ErrorHandler.logError(e: e, s: s, data: {"activityId": activityId});
      if (_stillShows(activityId, roomId)) {
        setState(() {
          _summariesLoading = false;
          _sessionReadEnded = true;
        });
        _maybeStartStartPageTutorials();
      }
    }
    await _loadOtherCompletedSessions();
  }

  /// Re-reads this activity's sessions now and returns them. Unlike
  /// [_loadSummary] it throws on a failed read, so Play with others never
  /// joins from a list it couldn't refresh: the list on screen can hold a
  /// session that has since filled, and joining it would send the learner
  /// into a full room.
  Future<ActivitySessionSummariesModel> refreshSummaries() => _fetchSummaries();

  /// The read behind [_loadSummary] and [refreshSummaries]; throws on failure.
  Future<ActivitySessionSummariesModel> _fetchSummaries() async {
    if (!mounted) return _roomSummariesModel;
    final client = Matrix.of(context).client;
    final activityId = widget.activityId;
    final roomId = widget.roomId;

    // This activity's session rooms across ALL the learner's joined courses —
    // not just a course in scope, since a bare map pin carries no course
    // context, and the read also refreshes the shared cache the map and the
    // course page render from; what THIS page offers is scoped below (#9026).
    // Discovered server-side by the space-scoped
    // activity_session_previews module: one batched read of the joined course
    // spaces returns previews for only this activity's session rooms, complete
    // regardless of how many rooms a course holds (#7982). See
    // world-map.instructions.md ("Open sessions").
    final courseSpaceIds = client.joinedCourseSpaces.map((r) => r.id).toList();

    // Rooms the module can't see: the deep-linked room itself, and sessions the
    // learner is invited to (possibly outside any shared course) — in the room
    // list, but only a preview carries accurate seats, and without this a green
    // invited pin dead-ends at a joinless start page (#7488). These keep the
    // per-room room_preview read.
    final Set<String> extraRoomIds = {
      ?roomId,
      ...client.rooms
          .where(
            (r) =>
                r.membership == Membership.invite && r.activityId == activityId,
          )
          .map((r) => r.id),
    };

    if (courseSpaceIds.isEmpty && extraRoomIds.isEmpty) {
      if (mounted) {
        setState(() {
          _summariesLoading = false;
          _sessionReadEnded = true;
        });
      }
      return _roomSummariesModel;
    }
    final l1Code = MatrixState.pangeaController.userController.userL1Code;
    final results =
        await Future.wait([
          courseSpaceIds.isNotEmpty
              ? client.loadActivitySessionPreviews(
                  courseSpaceIds,
                  activityId: activityId,
                  l1Code: l1Code,
                )
              : Future.value(<String, RoomSummaryResponse>{}),
          extraRoomIds.isNotEmpty
              ? client.loadRoomSummaries(extraRoomIds.toList(), l1Code: l1Code)
              : Future.value(<String, RoomSummaryResponse>{}),
        ]).timeoutNamed(
          const Duration(seconds: 30),
          'loadRoomSummaries: activity start page',
        );
    if (!mounted) return _roomSummariesModel;
    // Write the fresh space-scoped previews back so views rendering off the
    // cache (the course card's Open state) correct themselves now instead of
    // on the map's next discovery pass (#8150). Only results[0]: the per-room
    // extras (deep-linked / invited rooms) are outside what discovery caches.
    // Written first, so the join list below is that same read scoped to the
    // course in context (#9026).
    if (courseSpaceIds.isNotEmpty) {
      DiscoveredSessionsCache.instance.updateActivity(
        activityId,
        client.openToInvitees(results[0]),
      );
    }
    // Opened from a course, the join list offers only the sessions that
    // course lists ([_sessionScope]); a bare pin or link offers every joined
    // course's. The extras — the linked room, invited rooms — are never
    // scoped out.
    final courseSessions = courseSpaceIds.isEmpty
        ? const <String, RoomSummaryResponse>{}
        : DiscoveredSessionsCache.instance.forActivity(
                activityId,
                course: _sessionScope,
              ) ??
              const <String, RoomSummaryResponse>{};
    final summaries = ActivitySessionSummariesModel(
      client.openToInvitees({...courseSessions, ...results[1]}),
      activityId: activityId,
    );
    if (!_stillShows(activityId, roomId)) return summaries;
    setState(() {
      _roomSummariesModel = summaries;
      _summariesLoading = false;
      _sessionReadEnded = true;
    });
    // The summaries decide what the join list shows — their arrival is a
    // tutorial re-ask.
    _maybeStartStartPageTutorials();
    return summaries;
  }

  /// Reads the learner's own saved sessions of this activity that the page's
  /// list leaves out: played in another course, or in none. The finished view
  /// lists them under "Other courses", since the total over it counts them
  /// (#9559). Nothing else waits for them, so they are read once the page's
  /// own sessions are in, and only the ones that read didn't come across.
  Future<void> _loadOtherCompletedSessions() async {
    if (!mounted) return;
    final activityId = widget.activityId;
    final saved = Matrix.of(context).client.savedSessionsByActivity[activityId];
    final discovered =
        DiscoveredSessionsCache.instance.forActivity(activityId) ?? const {};
    final others = {
      for (final room in saved ?? const <Room>[])
        if (_roomSummariesModel.getRoomSummary(room.id) == null &&
            !_otherCompletedSessions.containsKey(room.id) &&
            !_otherCompletedBeingRead.contains(room.id))
          room.id,
    };
    if (others.isEmpty) return;
    final unread = others.difference(discovered.keys.toSet());
    setState(() {
      _otherCompletedSessions = {
        ..._otherCompletedSessions,
        for (final id in others) id: ?discovered[id],
      };
      _otherCompletedBeingRead.addAll(unread);
    });
    if (unread.isEmpty) return;
    final read = await _loadSavedSessions(unread);
    if (!mounted || widget.activityId != activityId) return;
    setState(() {
      _otherCompletedSessions = {..._otherCompletedSessions, ...read};
      _otherCompletedBeingRead.removeAll(unread);
    });
  }

  /// The learner's saved sessions [roomIds], in one batched read.
  /// Best-effort: a failed read lists none of them (the total over the
  /// finished view still counts them).
  Future<Map<String, RoomSummaryResponse>> _loadSavedSessions(
    Set<String> roomIds,
  ) async {
    try {
      return await Matrix.of(context).client
          .loadRoomSummaries(
            roomIds.toList(),
            l1Code: MatrixState.pangeaController.userController.userL1Code,
          )
          .timeoutNamed(
            const Duration(seconds: 30),
            'loadRoomSummaries: other courses\' sessions',
          );
    } catch (e, s) {
      ErrorHandler.logError(
        e: e,
        s: s,
        data: {"activityId": widget.activityId},
      );
      return const {};
    }
  }

  Future<void> _loadActivity() async {
    // v3: read the plan through choreo's localized activity read. The page
    // shows a spinner until this resolves, unlike the chat view, which shows
    // timeline, roles and progress at once (activity-start-page.instructions.md,
    // "When the activity can't be fetched").
    //
    // On an existing session room, read at the room's pinned version, not the
    // latest: role ids re-mint on owner edits, and the room's role state (and
    // the session previews derived from it) key on the pinned ids, so a latest
    // read makes every assignedRoles lookup miss and renders occupied role
    // cards as OPEN (#8213). Null (no room, or legacy embedded room) reads the
    // latest, as before.
    final activityId = widget.activityId;
    final roomId = widget.roomId;
    final lookup = await ActivityPlanRepo.instance.lookup(
      activityId,
      version: activityRoom?.pinnedActivityVersionId,
    );
    if (!_stillShows(activityId, roomId)) return;
    switch (lookup.status) {
      case ActivityPlanLookupStatus.found:
        activity = lookup.plan;
        _followTranslation(lookup);
      case ActivityPlanLookupStatus.removed:
        // Removed-activity fallback ladder
        // (activity-start-page.instructions.md, "When the activity can't be
        // fetched"): legacy rooms embed the full
        // plan in room state — render it view-only; with no plan anywhere the
        // view shows the archived body
        // built from role/goal state.
        final statePlan = activityRoom?.activityPlan;
        final plan = statePlan == null
            ? null
            : await ActivityPlanRepo.instance.resolveMedia(statePlan);
        if (!_stillShows(activityId, roomId)) return;
        activity = plan;
        activityRemoved = true;
      case ActivityPlanLookupStatus.failed:
        // Re-throw the lookup's own failure when it has one: the error view
        // keys its copy on it (a 429 shows "wait a moment", not "check your
        // connection") (#8705).
        throw lookup.error ?? Exception("Activity plan fetch failed");
    }
  }

  void _followTranslation(ActivityPlanLookup first) {
    final activityId = widget.activityId;
    final roomId = widget.roomId;
    final version = activityRoom?.pinnedActivityVersionId;
    final repo = ActivityPlanRepo.instance;
    _translationReread?.cancel();
    _translationReread = PendingTranslationReread(
      every: _translationInterval,
      read: () async {
        final lookup = await repo.lookup(
          activityId,
          version: version,
          // Behind another panel it asks nothing of its own, and takes what
          // the repo's slower re-reads bring.
          forceRefresh: _isFocused,
        );
        return lookup.plan == null
            ? Result.error(lookup.error ?? lookup.status)
            : Result.value(lookup);
      },
      pendingCount: (lookup) => lookup.translationPending ? 1 : 0,
      onRead: (lookup) {
        if (_stillShows(activityId, roomId)) {
          setState(() => activity = lookup.plan);
        }
      },
    )..follow(first);
  }

  /// Copy the activity's standalone shareable link to the clipboard. Mirrors
  /// the course [ShareRoomButton]: copy-only (never the OS share sheet), and
  /// `hideCurrentSnackBar` + `showCloseIcon` so rapid taps replace the toast
  /// (with a dismissal X) instead of queueing a backlog. See
  /// activity-start-page.instructions.md, "The top of the page".
  ///
  /// Path URL strategy (main.dart) means the link carries no `#` — on web a
  /// fragment is ignored (`shouldNavigateToIncomingUri` is false there) and the
  /// link would dead-end on the world map. A first-class UUID rides the pretty
  /// `/<uuid>` contract that LegacyRedirects folds in.
  Future<void> copyActivityLink() async {
    final activityId = widget.activityId;
    final path = PRoutes.isWorldObjectId(activityId)
        ? PRoutes.worldObject(activityId)
        : '${PRoutes.world}?left='
              '${ActivityPanelToken(ActivityTokenParam(activityId: activityId)).encode()}';
    await Clipboard.setData(
      ClipboardData(text: '${Environment.frontendURL}$path'),
    );
    if (!mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBarAnnounced(
      SnackBar(
        content: Text(L10n.of(context).copiedToClipboard),
        showCloseIcon: true,
      ),
    );
  }

  /// See [archivedSessionGate]. Also read by the view, which picks the
  /// archived body over the not-found error on the same condition.
  bool get isArchived => archivedSessionGate(
    activityRemoved: activityRemoved,
    hasSessionRoom: widget.roomId != null,
  );

  /// See [archivedLeaveGate].
  bool get canLeaveArchivedSession => archivedLeaveGate(
    isArchived: isArchived,
    membership: activityRoom?.membership,
  );

  /// The learner has confirmed a role and is waiting for the room to fill, but
  /// the activity chat hasn't begun — the one live state where they can still
  /// back out via the app-bar "…" menu. See
  /// activity-start-page.instructions.md, "The waiting room".
  bool get isPendingSession {
    final room = activityRoom;
    return _sessionState == SessionState.confirmedRole &&
        room != null &&
        !room.isActivityStarted;
  }

  /// Leave the current session room and close its panel: the archived
  /// fallback's lone exit — a session that can never continue would otherwise
  /// sit in the chat list forever (#8064). An archived session is often one the
  /// homeserver has already forgotten, so it leaves via
  /// [LeaveRoomExtension.leaveIgnoringUnknownRoom]. The waiting room's "…" menu
  /// leaves through the shared chat menu instead.
  Future<void> leaveSession() => _exitSessionRoom(
    action: (room) => room.leaveIgnoringUnknownRoom(),
    message: L10n.of(context).leaveRoomDescription,
    okLabel: L10n.of(context).leave,
  );

  /// Confirm, run [action] on the session room, wait for the resulting leave to
  /// land in sync, then close the panel — so the room is gone from the chat
  /// list before its panel closes.
  Future<void> _exitSessionRoom({
    required Future<void> Function(Room room) action,
    required String message,
    required String okLabel,
  }) async {
    final room = activityRoom;
    if (room == null) return;

    final confirmed = await showOkCancelAlertDialog(
      context: context,
      title: L10n.of(context).areYouSure,
      message: message,
      okLabel: okLabel,
      cancelLabel: L10n.of(context).cancel,
      isDestructive: true,
    );
    if (confirmed != OkCancelResult.ok || !mounted) return;

    final result = await showFutureLoadingDialog(
      context: context,
      future: () => action(room),
    );
    if (result.isError || !mounted) return;

    final left = Matrix.of(context).client.getRoomById(room.id);
    if (left != null && left.membership != Membership.leave) {
      await Matrix.of(context).client.waitForRoomInSync(room.id, leave: true);
    }

    if (!mounted) return;
    closeOwnRoomPanel(context, room.id);
  }

  /// The page stores no state of its own: its step is read from the room —
  /// whether one exists, whether the learner is in it, whether they hold a
  /// role, whether every role is filled (activity-start-page.instructions.md,
  /// "Purpose").
  SessionState get _sessionState {
    if (isArchived) return SessionState.archived;

    final roomExists = widget.roomId != null;
    final userIsCreatingRoom = widget.launch;

    final room = activityRoom;
    final userIsInRoom = room != null && room.membership == Membership.join;
    final userHasPickedRole = userIsInRoom && room.hasPickedRole;

    if (!roomExists) {
      if (!userIsCreatingRoom) {
        return SessionState.notStarted;
      }
      return SessionState.selectRole;
    }

    if (!userIsInRoom) {
      final assigned = assignedRoles.length;
      final total = activity?.roles.length ?? 0;
      final canSelectRole = assigned < total;

      if (!canSelectRole || invitedSessionFinished || linkedSessionClosed) {
        return SessionState.selectedSessionFull;
      }

      return SessionState.selectRole;
    }

    if (!userHasPickedRole) {
      return SessionState.selectRole;
    }

    return SessionState.confirmedRole;
  }

  // Tutorial hosting: the open-sessions and role-selection orientation steps.
  // This state hosts because it owns [_sessionState], the gate both read.
  // Design: tutorials.instructions.md.

  TutorialOverlayController get _tutorials =>
      MatrixState.tutorialOverlayController;

  bool _tutorialCheckScheduled = false;
  bool _tutorialLaunchersRegistered = false;

  /// Whether THIS instance is the focused start page — the only one allowed to
  /// claim the tutorial targets, drive the sequences and keep asking for its
  /// translation, because the page can
  /// be mounted twice at once (an `activity` panel and a session room's start
  /// view) and a target id has one claimant ([TutorialTarget]). Mirrors
  /// [ChatController.isFocused]: the shell publishes the one live left token;
  /// with none published, this is the single route-driven mount.
  bool get _isFocused {
    final focused = PanelFocusController.instance.focusedLeftToken;
    if (focused == null) return true;
    // [PanelToken.parse] returns null for a malformed token rather than
    // throwing, so nothing here can throw.
    final param = PanelToken.parse(focused)?.param;
    if (param is ActivityTokenParam) {
      return param.activityId == widget.activityId && _shows(param.roomId);
    }
    return param is RoomTokenParam && _shows(param.id);
  }

  /// Whether this page is on the session [roomId], or on none when null.
  bool _shows(String? roomId) {
    final own = widget.roomId;
    if (own == null || roomId == null) return own == roomId;
    return shortRoomId(own) == shortRoomId(roomId);
  }

  /// The join list's target id, passed into the view only while this instance
  /// hosts — the non-hosting mount gets null and stays a pass-through.
  String? get openSessionsTargetId =>
      _isFocused ? TutorialTargetIds.openSessionsList : null;

  /// The role grid's target id; same hosting rule as [openSessionsTargetId].
  String? get activityRolesTargetId =>
      _isFocused ? TutorialTargetIds.activityRolesList : null;

  /// A level tile's target id; same hosting rule as [openSessionsTargetId].
  String? playLevelTargetId(PlayLevel level) =>
      _isFocused ? TutorialTargetIds.playLevel(level.name) : null;

  /// A tutorial surface changed below this state's own setState horizon —
  /// the sub-page switched ([NotStartedSessionController]), or a target
  /// finished mounting ([TutorialTarget.onMounted], which on mobile happens
  /// only after the sheet's expand animation crosses the compact threshold).
  void onTutorialSurfaceChanged() => _maybeStartStartPageTutorials();

  void _onPanelFocusChanged() {
    if (!mounted) return;
    // The target-id getters read [_isFocused]; rebuild so the pass-downs
    // re-evaluate before the registration check runs post-frame.
    setState(() {});
    _syncTutorialRegistration();
    _maybeStartStartPageTutorials();
  }

  /// Registers this instance's launchers while it hosts, and withdraws them
  /// when focus moves — a non-hosting instance left registered would win the
  /// launcher slot and no-op forever.
  void _syncTutorialRegistration() {
    final shouldHost = _isFocused;
    if (shouldHost == _tutorialLaunchersRegistered) return;
    if (shouldHost) {
      _tutorials.registerLauncher(
        TutorialEnum.openSessions,
        _launchOpenSessionsTutorial,
      );
      _tutorials.registerLauncher(
        TutorialEnum.activityRoles,
        _launchActivityRolesTutorial,
      );
      _tutorials.registerLauncher(
        TutorialEnum.playLevels,
        _launchPlayLevelsTutorial,
      );
    } else {
      _unregisterTutorialLaunchers();
      return;
    }
    _tutorialLaunchersRegistered = true;
  }

  void _unregisterTutorialLaunchers() {
    _tutorials.unregisterLauncher(
      TutorialEnum.openSessions,
      _launchOpenSessionsTutorial,
    );
    _tutorials.unregisterLauncher(
      TutorialEnum.activityRoles,
      _launchActivityRolesTutorial,
    );
    _tutorials.unregisterLauncher(
      TutorialEnum.playLevels,
      _launchPlayLevelsTutorial,
    );
    _tutorialLaunchersRegistered = false;
  }

  void _subscribeTutorialRoomState() {
    _tutorialRoomStateSubscription?.cancel();
    _tutorialRoomStateSubscription = null;
    final roomId = widget.roomId;
    if (roomId == null) return;
    // Role and membership state gate [_sessionState]; each arrival is a re-ask.
    _tutorialRoomStateSubscription = Matrix.of(context)
        .client
        .onRoomState
        .stream
        .where((update) => update.roomId == roomId)
        .listen((_) => _maybeStartStartPageTutorials());
  }

  /// Coalesces re-asks from every signal into one post-frame check.
  void _maybeStartStartPageTutorials() {
    if (_tutorialCheckScheduled) return;
    _tutorialCheckScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _tutorialCheckScheduled = false;
      _checkStartPageTutorials();
    });
    // A post-frame callback only runs if a frame is coming; without asking for
    // one, a between-frames re-ask latches the flag and swallows all later ones.
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _checkStartPageTutorials() {
    if (!mounted || !_isFocused) return;
    // An unloaded profile reports every tutorial as already seen — not a "no".
    if (!MatrixState
        .pangeaController
        .userController
        .initCompleter
        .isCompleted) {
      return;
    }
    // The veteran backfill may be about to mark the roles tutorial seen —
    // wait for its one evaluation; resolution re-asks (initState).
    if (!TutorialSeenBackfill.instance.isResolved) return;

    // The target being on screen is the surface gate: the role grid only
    // renders during role selection, and the join list only on the Join
    // sub-page with sessions actually listed — a tutorial never fires onto an
    // empty or still-loading surface.
    final state = _sessionState;
    if (state == SessionState.selectRole &&
        !awaitingLinkedSession &&
        _tutorials.isPending(TutorialEnum.activityRoles) &&
        _targetOnScreen(TutorialTargetIds.activityRolesList)) {
      _requestOrResume(TutorialSequences.activityRolesSequence);
      return;
    }
    // The level choice, where all three levels are offered: the cards are
    // one per level, so a two-level choice waits for a two-seat activity.
    if (state == SessionState.notStarted &&
        _tutorials.isPending(TutorialEnum.playLevels) &&
        PlayLevel.values.every(
          (level) => _targetOnScreen(TutorialTargetIds.playLevel(level.name)),
        )) {
      _requestOrResume(TutorialSequences.playLevelsSequence);
      return;
    }
    if (state == SessionState.notStarted &&
        _tutorials.isPending(TutorialEnum.openSessions) &&
        _targetOnScreen(TutorialTargetIds.openSessionsList)) {
      _requestOrResume(TutorialSequences.openSessionsSequence);
    }
  }

  bool _targetOnScreen(String targetId) =>
      MatrixState.pAnyState.getRenderBox(targetId) != null;

  void _requestOrResume(TutorialSequence sequence) {
    if (_tutorials.hasActiveSequence) {
      _tutorials.resumeIfStranded();
    }
    // Queues when another sequence holds the overlay — the world tutorial that
    // just opened this page finishes first, then this runs.
    _tutorials.requestSequence(sequence);
  }

  // Stable tearoffs (the launcher registry unregisters by identity) over one
  // shared launch shape: a single ARMED step — a tap inside the spotlight
  // reaches the app (a role gets selected, a session gets joined), a tap
  // anywhere else only dismisses, and either completes the step. Unlike the
  // map's pin step, which opens its one chosen activity on a tap anywhere:
  // here the learner is choosing.
  Future<void> _launchOpenSessionsTutorial() => _launchStartPageTutorial(
    TutorialEnum.openSessions,
    TutorialTargetIds.openSessionsList,
    // Done when they are IN one: the tile's own join flow ends by navigating,
    // and the route change is the wake-up to check.
    arming: TutorialStepArming(
      signal: GoRouter.of(context).routeInformationProvider,
      isSatisfied: _hasJoinedSessionRoom,
    ),
  );

  Future<void> _launchActivityRolesTutorial() => _launchStartPageTutorial(
    TutorialEnum.activityRoles,
    TutorialTargetIds.activityRolesList,
    arming: TutorialStepArming(
      signal: pickedRoleNotifier,
      isSatisfied: () => pickedRoleNotifier.value != null,
    ),
  );

  /// One card lighting all three tiles, then one per level, lighting each in
  /// turn. The cards only show: tapping anywhere moves on, and the learner
  /// picks a level once they end.
  Future<void> _launchPlayLevelsTutorial() async {
    if (!mounted) return;
    final targets = [
      for (final level in PlayLevel.values)
        TutorialTargetIds.playLevel(level.name),
    ];
    await TutorialTarget.ensureVisible(targets.first);
    if (!mounted) return;
    _tutorials.launchTutorial(
      context: context,
      tutorial: TutorialModel(
        tutorialType: TutorialEnum.playLevels,
        stepsData: [
          TutorialStepData(targetKeys: targets, canShowNextStep: () => true),
          for (final target in targets)
            TutorialStepData.single(
              targetKey: target,
              canShowNextStep: () => true,
            ),
        ],
      ),
      isFocused: _isFocused,
    );
  }

  /// The joinable-sessions step's "done": the learner holds membership in a
  /// session room of this activity, which is what tapping a tile produces.
  bool _hasJoinedSessionRoom() {
    if (!mounted) return false;
    return Matrix.of(context).client.rooms.any(
      (room) =>
          room.membership == Membership.join &&
          room.activityId == widget.activityId,
    );
  }

  Future<void> _launchStartPageTutorial(
    TutorialEnum tutorial,
    String targetKey, {
    required TutorialStepArming arming,
  }) async {
    if (!mounted) return;
    // Both targets sit under the media hero in the page's scroll view, so on
    // a short viewport they start below the fold (#9029).
    await TutorialTarget.ensureVisible(targetKey);
    if (!mounted) return;
    _tutorials.launchTutorial(
      context: context,
      tutorial: TutorialModel(
        tutorialType: tutorial,
        stepsData: [
          TutorialStepData.single(
            targetKey: targetKey,
            arming: arming,
            canShowNextStep: () => true,
          ),
        ],
      ),
      isFocused: _isFocused,
    );
  }

  @override
  Widget build(BuildContext context) {
    final course = courseParent;
    switch (_sessionState) {
      case SessionState.selectRole:
        final roomId = widget.roomId;
        final summary = roomId != null
            ? _roomSummariesModel.getRoomSummary(roomId)
            : null;

        return SelectRoleSession(
          activity: activity,
          summary: summary,
          roomId: widget.roomId,
          course: course,
          controller: this,
        );
      case SessionState.confirmedRole:
        return ConfirmedRoleSession(
          room: activityRoom!,
          activityId: widget.activityId,
          activity: activity,
          controller: this,
        );
      case SessionState.selectedSessionFull:
        return FullSession(course: course, controller: this);
      case SessionState.notStarted:
        return NotStartedSession(
          course: course,
          activity: activity,
          activityId: widget.activityId,
          summaries: _roomSummariesModel,
          otherCompletedSessions: {
            // Less any the page's own list has since come to hold.
            for (final other in _otherCompletedSessions.entries)
              if (_roomSummariesModel.getRoomSummary(other.key) == null)
                other.key: other.value,
          },
          otherCompletedLoading: _otherCompletedBeingRead.isNotEmpty,
          summariesLoading: _summariesLoading,
          scrollController: scrollController,
          controller: this,
        );
      case SessionState.archived:
        return ArchivedSession(
          room: activityRoom,
          activity: activity,
          controller: this,
        );
    }
  }
}
