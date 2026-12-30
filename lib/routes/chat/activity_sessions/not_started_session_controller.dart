import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'package:collection/collection.dart';
import 'package:go_router/go_router.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/activity_sessions/activity_mode.dart';
import 'package:fluffychat/features/activity_sessions/activity_plan_model.dart';
import 'package:fluffychat/features/activity_sessions/activity_roles_model.dart';
import 'package:fluffychat/features/activity_sessions/activity_roles_room_extension.dart';
import 'package:fluffychat/features/activity_sessions/activity_session_preview_repo.dart';
import 'package:fluffychat/features/activity_sessions/play_choice_intent.dart';
import 'package:fluffychat/features/activity_sessions/play_level.dart';
import 'package:fluffychat/features/activity_sessions/play_with_bot_intent.dart';
import 'package:fluffychat/features/course_plans/courses/course_plan_room_extension.dart';
import 'package:fluffychat/features/discussions/discussion_extensions.dart';
import 'package:fluffychat/features/discussions/discussion_standing.dart';
import 'package:fluffychat/features/navigation/token_params/room_subpage_token.dart';
import 'package:fluffychat/features/navigation/workspace_nav.dart';
import 'package:fluffychat/features/protected_courses/room_controls.dart';
import 'package:fluffychat/features/quests/quests_client_extension.dart';
import 'package:fluffychat/features/room_summaries/activity_sessions_status_model.dart';
import 'package:fluffychat/features/room_summaries/activity_summary_status_enum.dart';
import 'package:fluffychat/features/room_summaries/room_summaries_model.dart';
import 'package:fluffychat/features/room_summaries/room_summary_extension.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/utils/async_state.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/pangea/extensions/pangea_room_extension.dart';
import 'package:fluffychat/routes/chat/activity_sessions/activity_session_start_page.dart';
import 'package:fluffychat/routes/chat/activity_sessions/activity_session_state_controller.dart';
import 'package:fluffychat/routes/chat/activity_sessions/activity_sessions_start_view.dart';
import 'package:fluffychat/routes/chat/activity_sessions/available_participants_loader.dart';
import 'package:fluffychat/routes/chat/activity_sessions/course_ping_badge.dart';
import 'package:fluffychat/routes/chat/activity_sessions/session_presence_tracker.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';
import 'package:fluffychat/utils/navigation_util.dart';
import 'package:fluffychat/widgets/adaptive_dialogs/show_ok_cancel_alert_dialog.dart';
import 'package:fluffychat/widgets/future_loading_dialog.dart';
import 'package:fluffychat/widgets/matrix.dart';

enum NotStartedSubPage {
  /// The activity itself, listing any open sessions under it.
  main,

  /// The Completed list.
  view;

  List<ActivitySummaryStatus> get visibleStatuses {
    switch (this) {
      case NotStartedSubPage.view:
        return [ActivitySummaryStatus.completed];
      case NotStartedSubPage.main:
        return [ActivitySummaryStatus.notStarted];
    }
  }
}

class NotStartedSession extends StatefulWidget {
  /// The course the activity is launched from, when there is one. Null for a
  /// standalone activity (you no longer need to be in a course to play).
  final Room? course;
  final String activityId;
  final ActivityPlanModel? activity;
  final ActivitySessionSummariesModel summaries;

  /// The learner's saved sessions of this activity outside [course] — in
  /// another course or none — which the finished view lists under "Other
  /// courses" (#9559).
  final Map<String, RoomSummaryResponse> otherCompletedSessions;

  /// Some of [otherCompletedSessions] are still being read.
  final bool otherCompletedLoading;

  /// The open-session summaries are still being fetched (a cache miss), so the
  /// CTA should show a loading indicator rather than the join/start choice.
  final bool summariesLoading;
  final ScrollController scrollController;
  final ActivitySessionStartState controller;

  const NotStartedSession({
    super.key,
    required this.course,
    required this.activityId,
    required this.activity,
    required this.summaries,
    this.otherCompletedSessions = const {},
    this.otherCompletedLoading = false,
    required this.summariesLoading,
    required this.scrollController,
    required this.controller,
  });

  @override
  NotStartedSessionController createState() => NotStartedSessionController();
}

class NotStartedSessionController extends State<NotStartedSession>
    implements ActivitySessionStateController {
  NotStartedSubPage _subPage = NotStartedSubPage.main;
  final _participants = AvailableParticipantsLoader();
  bool _openedJoinedSession = false;

  @override
  void initState() {
    super.initState();
    _participants.watch(_courseToCount);
    // The client is read through context, which isn't available yet.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _openJoinedSessionIfFull();
      _resumeLevelStep();
    });
  }

  /// Back from the role step lands here on the level step of the same play
  /// choice, not on the play choice (#10149).
  void _resumeLevelStep() {
    if (!mounted) return;
    switch (PlayChoiceIntent.takeResume(widget.activityId)) {
      case PlayChoice.bot:
        playWithBot();
      case PlayChoice.others:
        playWithHuman();
      case PlayChoice.own:
        startOwnSession();
      case null:
        break;
    }
  }

  @override
  void didUpdateWidget(NotStartedSession oldWidget) {
    super.didUpdateWidget(oldWidget);
    // A question asked about another activity is withdrawn, never answered
    // for this one.
    if (oldWidget.activityId != widget.activityId) choosePlayLevel(null);
    _participants.watch(_courseToCount);
    _openJoinedSessionIfFull();
  }

  /// Opening an activity whose session the learner is in and is full goes
  /// straight into its chat (activity-start-page.instructions.md, "The CTA
  /// row").
  void _openJoinedSessionIfFull() {
    if (_openedJoinedSession || !mounted) return;
    final roomId = joinedActivityRoomId;
    if (roomId == null) return;
    final room = Matrix.of(context).client.getRoomById(roomId);
    if (room == null || !room.isActivityStarted) return;
    _openedJoinedSession = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) goToJoinedActivity();
    });
  }

  @override
  void dispose() {
    _participants.dispose();
    _playLevelAnswer?.complete(null);
    // The page's bar is already built by now, and can't rebuild until after.
    final page = widget.controller;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _clearStepBack(page);
      page.clearStartChoices(this);
    });
    playLevelChoices.dispose();
    pickedPlayLevel.dispose();
    super.dispose();
  }

  NotStartedSubPage get subPage => _subPage;

  // The sub-page change is reported to the start state because the open
  // sessions mounting is a tutorial trigger it can't otherwise see
  // (ActivitySessionStartState.onTutorialSurfaceChanged).
  void goToViewPage() => _setSubPage(NotStartedSubPage.view);
  void goToMainPage() => _setSubPage(NotStartedSubPage.main);

  void goBackFromSubPage() => goToMainPage();

  void _setSubPage(NotStartedSubPage subPage) {
    setState(() => _subPage = subPage);
    widget.controller.onTutorialSurfaceChanged();
  }

  /// The learner's room for this activity: their discussion seat, ended or
  /// not, in the course (in any course, with none), else a live roleplay.
  /// None while the course is being looked up, since it decides which room.
  String? get joinedActivityRoomId {
    if (awaitingCourse) return null;
    final course = widget.course;
    final client = Matrix.of(context).client;
    final standing = course == null
        ? client.discussionStandingInAnyCourse(widget.activityId)
        : client.discussionStandingFor(widget.activityId, courseId: course.id);
    return standing.room?.id ?? course?.activeActivityRoomId(widget.activityId);
  }

  Room? get course => widget.course;

  /// The course is still being looked up. A new session belongs to it, and it
  /// says who there is to play with, so the ways to start wait. A session on
  /// the list already has its own course and can be opened meanwhile.
  bool get awaitingCourse => widget.controller.widget.parentPending;

  /// Whether Continue, back into the learner's own room, takes the play
  /// choice's place. Not while a start is under way: the room it has just
  /// joined is about to open by itself.
  bool get offersContinue =>
      pickedPlayLevel.value == null && joinedActivityRoomId != null;

  @override
  String? get descriptionText =>
      offersContinue ? L10n.of(context).inOngoingActivity : null;

  @override
  bool isRoleSelected(String id) => false;

  @override
  bool isRoleShimmering(String id) => false;

  @override
  bool canSelectRole(String id) => false;

  @override
  void selectRole(String id) {}

  @override
  bool showStarsCard(String id) => false;

  @override
  double get roleCardOpacity => 0.7;

  @override
  Set<String> completedGoalIdsForRole(String id) => {};

  @override
  bool get showRoleCards =>
      _subPage == NotStartedSubPage.main &&
      (widget.activity?.activityMode.showsRoleCards ?? true);

  @override
  bool get showDescriptionSection => _subPage == NotStartedSubPage.main;

  /// A discussion has no role to pick, so its questions fill the goal header
  /// from the start.
  @override
  List<ActivityRoleGoal>? get selectedRoleGoals =>
      (widget.activity?.activityMode.listsQuestions ?? false)
      ? widget.activity!.discussionGoals
      : null;

  @override
  Set<String> get selectedRoleCompletedGoalIds => {};

  int get openSessionCount => widget.summaries.openSessions.length;

  bool get summariesLoading => widget.summariesLoading;

  ActivitySessionsStatusModel get activityStatuses =>
      widget.summaries.activitySessionStatuses;

  bool get isCourseAdmin => widget.course?.isRoomAdmin == true;

  String? get _ownUserId => Matrix.of(context).client.userID;

  Map<String, RoomSummaryResponse> get _completedSessions =>
      activityStatuses.getSessionsByStatus(ActivitySummaryStatus.completed);

  /// The completed sessions the Completed subpage lists for this viewer. A course admin oversees
  /// the whole course, so they see every finished session with their own floated
  /// to the top; everyone else — including anyone on a standalone activity,
  /// which has no course to administer — sees only the sessions they personally
  /// finished (their role archived, [RoomSummaryResponse.isCompleteByUserId], so
  /// one others wrapped up after they left doesn't read as theirs).
  Map<String, RoomSummaryResponse> get visibleCompletedSessions {
    final userId = _ownUserId;
    if (!isCourseAdmin) {
      if (userId == null) return {};
      return Map.fromEntries(
        _completedSessions.entries.where(
          (e) => e.value.isCompleteByUserId(userId),
        ),
      );
    }
    final entries = _completedSessions.entries.toList();
    if (userId != null) {
      entries.sort((a, b) {
        final aOwn = a.value.isCompleteByUserId(userId) ? 0 : 1;
        final bOwn = b.value.isCompleteByUserId(userId) ? 0 : 1;
        return aOwn.compareTo(bOwn);
      });
    }
    return Map.fromEntries(entries);
  }

  /// The learner's saved sessions of this activity outside the course in
  /// context, listed after this course's under "Other courses" (#9559).
  Map<String, RoomSummaryResponse> get otherCompletedSessions =>
      widget.otherCompletedSessions;

  bool get otherCompletedLoading => widget.otherCompletedLoading;

  /// Whether [visibleCompletedSessions] or [otherCompletedSessions] has anything — tested cheaply (no build
  /// or sort of the collection) since it gates several CTAs on every rebuild.
  /// Sessions still being read count, so Completed doesn't arrive after the
  /// other buttons and move them. It goes again if that read finds none.
  bool get hasCompletedSessions {
    if (otherCompletedLoading || otherCompletedSessions.isNotEmpty) return true;
    if (isCourseAdmin) return _completedSessions.isNotEmpty;
    final userId = _ownUserId;
    return userId != null &&
        _completedSessions.values.any((s) => s.isCompleteByUserId(userId));
  }

  /// Whether Completed is likely to be among the buttons once the sessions are
  /// read: the learner has saved one of this activity.
  bool get expectsCompletedSessions =>
      hasCompletedSessions ||
      (Matrix.of(
            context,
          ).client.savedSessionsByActivity[widget.activityId]?.isNotEmpty ??
          false);

  /// The course whose members [neededCourseParticipants] counts: none until
  /// the activity is known, and none for a discussion, which has no
  /// too-few-members notice.
  Room? get _courseToCount {
    final activity = widget.activity;
    if (activity == null || activity.activityMode.opensSharedRoom) return null;
    return widget.course;
  }

  /// How many course members can fill the activity's roles: read once for
  /// the page and again when the course's members change, never on a build.
  ValueListenable<AsyncState<int>> get availableParticipants =>
      _participants.state;

  /// How many more members the course needs before the activity can start.
  /// A session with no course needs none: it launches standalone and the
  /// bot fills in.
  int get neededCourseParticipants {
    final available = _participants.state.value;
    // A count that wasn't read counts as enough, as on the map and the course
    // plan (#9707): without it the notice can't say how many members are
    // missing, and the learner can still start and invite from the waiting
    // room.
    // silent-ok: a failed read shows the choice; the loader reported it.
    if (available is! AsyncLoaded<int>) return 0;
    final needed =
        (widget.activity?.req.numberOfParticipants ?? 0) - available.value;
    return needed > 0 ? needed : 0;
  }

  /// The coursemates Play with others shows, from the course members read
  /// for [availableParticipants].
  List<User> get coursemates => widget.course?.loadedCoursemates ?? const [];

  void goToJoinedActivity() {
    if (joinedActivityRoomId == null) return;
    NavigationUtil.goToSpaceRoute(joinedActivityRoomId!, [], context);
  }

  /// A two-seat activity offers "Play with others" beside "Play with Pangea
  /// Bot"; larger ones need people, so they offer a single Start.
  bool get offersBot => (widget.activity?.req.numberOfParticipants ?? 0) == 2;

  /// The levels offered while the learner is being asked how to play, shown
  /// in place of the play tiles on this screen; null when not asking.
  final ValueNotifier<List<PlayLevel>?> playLevelChoices = ValueNotifier(null);

  /// The level picked, while what it starts is on its way; else null. Its
  /// tiles stay up until the next screen, so the play tiles never show in
  /// between (#10120).
  final ValueNotifier<PlayLevel?> pickedPlayLevel = ValueNotifier(null);
  Completer<PlayLevel?>? _playLevelAnswer;

  /// The line under the page's title: who the learner plays with, and
  /// [level] once picked (#10149).
  void _showChoices(PlayLevel? level) {
    final choice = PlayChoiceIntent.peek(widget.activityId);
    widget.controller.showStartChoices(
      this,
      choice == null ? null : (choice: choice, level: level, role: null),
    );
  }

  /// How the learner wants to play, asked before anything is matched, joined
  /// or picked. Null when they go back. Every roleplay asks, offering Easy and
  /// Medium (and Hard only to a two-seat one, while it is available). A discussion has no starter, so it never gets here and plays
  /// at [PlayLevel.easy].
  Future<PlayLevel?> _askPlayLevel() async {
    final activity = widget.activity;
    if (activity == null || activity.activityMode.opensSharedRoom) {
      return PlayLevel.easy;
    }
    // One start at a time.
    if (pickedPlayLevel.value != null) return null;
    // A question still open is answered "back" before a new one is asked.
    choosePlayLevel(null);
    final answer = _playLevelAnswer = Completer<PlayLevel?>();
    playLevelChoices.value = PlayLevel.offeredFor(
      activity.req.numberOfParticipants,
    );
    // The page's top-left back now goes back to the play choice.
    widget.controller.stepBack.value = _backToPlayChoice;
    _showChoices(null);
    final askedFor = widget.activityId;
    final level = await answer.future;
    // An answer about another activity than the one now shown starts nothing.
    return mounted && widget.activityId == askedFor ? level : null;
  }

  /// The learner's answer to [_askPlayLevel]: a level, or null to put the play
  /// tiles back. A level with nothing being asked is a second tap: ignored.
  void choosePlayLevel(PlayLevel? level) {
    final answer = _playLevelAnswer;
    if (level != null && answer == null) return;
    _playLevelAnswer = null;
    pickedPlayLevel.value = level;
    if (level == null) playLevelChoices.value = null;
    if (answer != null && widget.controller.mounted) {
      if (level == null) {
        widget.controller.showStartChoices(this, null);
      } else {
        _showChoices(level);
      }
    }
    _clearStepBack(widget.controller);
    answer?.complete(level);
  }

  void _clearStepBack(ActivitySessionStartState page) {
    if (page.mounted && page.stepBack.value == _backToPlayChoice) {
      page.stepBack.value = null;
    }
  }

  void _backToPlayChoice() => choosePlayLevel(null);

  /// Asks how to play, then runs [start] at the level picked. [start] answers
  /// whether it left this screen: if not, or if it throws, the play tiles come
  /// back.
  Future<void> _startAtLevel(
    FutureOr<bool> Function(PlayLevel level) start,
  ) async {
    final level = await _askPlayLevel();
    if (level == null) return;
    final activityId = widget.activityId;
    var left = false;
    try {
      left = await start(level);
    } finally {
      if (!left && mounted && widget.activityId == activityId) {
        choosePlayLevel(null);
        // The play tiles are back, so nothing is chosen any more.
        widget.controller.clearStartChoices(this);
      }
    }
  }

  /// Ask how to play, then pick a role; the session launches with the bot
  /// already added.
  Future<void> playWithBot() async {
    // A course the account's controls keep it out of refuses this too: the
    // session would be in no course (#612).
    if (_refusedInCourse(withBot: true)) return;
    PlayChoiceIntent.set(widget.activityId, PlayChoice.bot);
    await _startAtLevel(
      (level) => startNewActivity(withBot: true, playLevel: level),
    );
  }

  /// "Start my own": a course's refusal is said first, then ask how to play,
  /// then pick a role.
  Future<void> startOwnSession() async {
    if (_refusedInCourse()) return;
    PlayChoiceIntent.set(widget.activityId, PlayChoice.own);
    await _startAtLevel((level) => startNewActivity(playLevel: level));
  }

  /// Whether this account's Protected course controls refuse a session in
  /// this course (managed-accounts.instructions.md): then the refusal is said
  /// and nothing starts, rather than a session the server will not let into
  /// the course. A session with other people asks [Room.sessionRefusal]; one
  /// [withBot] asks only whether the course can list it
  /// ([Room.courseLinkRefusal]), so the managing course's own bot practice stays.
  bool _refusedInCourse({bool withBot = false}) {
    final course = widget.course;
    final refusal = withBot
        ? course?.courseLinkRefusal
        : course?.sessionRefusal;
    if (refusal == null) return false;
    showOkAlertDialog(
      context: context,
      title: refusal.message(
        L10n.of(context),
        viewer: Matrix.of(context).client.userID,
      ),
    );
    return true;
  }

  /// Open sessions "Play with others" tries before opening a new one.
  static const int _maxJoinAttempts = 3;

  static const _refusalCodes = {'M_FORBIDDEN', 'M_NOT_FOUND', 'M_UNKNOWN'};

  /// Joins an open session, read fresh at the tap, trying the next one when a
  /// seat is gone on arrival. It gives up after [_maxJoinAttempts] tries, or
  /// when none is left, and starts a new session even if more are open.
  /// A failed read shows its error and joins nothing. See
  /// activity-start-page.instructions.md, "Open sessions".
  ///
  /// The learner is asked how to play first, and only a session played the
  /// same way is joined: a session started as Medium or Hard is not the one
  /// an Easy learner asked for.
  Future<void> playWithHuman() async {
    // A Protected course's refusal first: no level is asked for a play the
    // course keeps out.
    if (_refusedInCourse()) return;
    PlayChoiceIntent.set(widget.activityId, PlayChoice.others);
    await _startAtLevel(_joinOrStart);
  }

  /// [playWithHuman] once the level is picked. Answers whether it left this
  /// screen.
  Future<bool> _joinOrStart(PlayLevel playLevel) async {
    final resp = await showFutureLoadingDialog<({String roomId, bool seated})?>(
      context: context,
      future: () async {
        final tried = <String>{};
        for (var attempt = 0; attempt < _maxJoinAttempts; attempt++) {
          final fresh = await widget.controller.refreshSummaries();
          if (!mounted) return null;
          final roomId = await bestOpenSessionId(
            fresh,
            playLevel: playLevel,
            exclude: tried,
          );
          if (roomId == null) return null;
          final _SeatOutcome outcome;
          try {
            outcome = await _joinAndClaimSeat(roomId);
          } on _JoinRefused catch (refusal, s) {
            // The session closed or changed since the read. The next one is
            // still worth trying; logged.
            ErrorHandler.logError(
              e: refusal.cause,
              s: s,
              data: {'roomId': roomId},
            );
            tried.add(roomId);
            continue;
          } catch (_) {
            // The join worked and a later step did not: the learner is not
            // left a member of a session they hold no seat in.
            await _leaveWithoutSeat(roomId);
            rethrow;
          }
          switch (outcome) {
            case _SeatOutcome.seated:
              return (roomId: roomId, seated: true);
            case _SeatOutcome.picksRole:
              return (roomId: roomId, seated: false);
            case _SeatOutcome.noSeat:
              tried.add(roomId);
              await _leaveWithoutSeat(roomId);
          }
        }
        return null;
      },
    );
    if (resp.isError || !mounted) return false;
    final joined = resp.result;
    if (joined == null) return startNewActivity(playLevel: playLevel);
    await ActivitySessionPreviewRepo.set(joined.roomId);
    if (!mounted) return false;
    if (joined.seated) {
      NavigationUtil.goToSpaceRoute(joined.roomId, [], context);
    } else {
      _viewSession(joined.roomId);
    }
    return true;
  }

  /// The open sessions in [summaries] that are played at [playLevel], less
  /// [exclude]: the only ones "Play with others" will join for a learner who
  /// chose that level. A session whose level the preview did not carry reads
  /// as easy.
  @visibleForTesting
  static Map<String, RoomSummaryResponse> openSessionsPlayedAt(
    ActivitySessionSummariesModel summaries,
    PlayLevel playLevel, {
    Set<String> exclude = const {},
  }) => {
    for (final entry
        in summaries.activitySessionStatuses
            .getSessionsByStatus(ActivitySummaryStatus.notStarted)
            .entries)
      if (!exclude.contains(entry.key) && entry.value.playLevel == playLevel)
        entry.key: entry.value,
  };

  /// The open session in [summaries] to join, skipping [exclude] and any
  /// session not played at [playLevel]: a course ping's, else the most
  /// recently active (the list's top). Uses only presence the client already
  /// holds, so the tap doesn't wait on a request.
  Future<String?> bestOpenSessionId(
    ActivitySessionSummariesModel summaries, {
    required PlayLevel playLevel,
    Set<String> exclude = const {},
  }) async {
    final open = openSessionsPlayedAt(summaries, playLevel, exclude: exclude);
    if (open.isEmpty) return null;
    final ping = CoursePingBadgeCache.instance.value;
    if (ping != null &&
        ping.courseId == widget.course?.id &&
        ping.activityId == widget.activityId &&
        open.containsKey(ping.sessionRoomId)) {
      return ping.sessionRoomId;
    }
    final presence = SessionPresenceTracker(Matrix.of(context).client);
    try {
      await presence.watch([
        for (final summary in open.values) ...summary.joinedMemberIds,
      ], cachedOnly: true);
      final now = DateTime.now();
      final entries = open.entries.toList()
        ..sort((a, b) {
          final byRecent = SessionPresenceTracker.compareRecentFirst(
            presence.lastActiveOf(a.value.joinedMemberIds, now: now),
            presence.lastActiveOf(b.value.joinedMemberIds, now: now),
          );
          return byRecent != 0 ? byRecent : a.key.compareTo(b.key);
        });
      return entries.first.key;
    } finally {
      presence.dispose();
    }
  }

  /// Every start says whether the bot comes along, so an earlier "Play with
  /// Pangea Bot" that was backed out of can't carry into a later start, and
  /// how the session is played, which the session stores when it launches.
  ///
  /// A start the course's controls refuse is refused here for every caller. The entry
  /// points that ask a level ([playWithHuman], [startOwnSession], [playWithBot]) also refuse
  /// before asking it, and return without reaching this when they do, so one
  /// tap says the refusal once. Answers whether it started.
  bool startNewActivity({
    bool withBot = false,
    PlayLevel playLevel = PlayLevel.easy,
  }) {
    if (_refusedInCourse(withBot: withBot)) return false;
    PlayWithBotIntent.set(widget.activityId, withBot: withBot);
    PlayLevelIntent.set(widget.activityId, playLevel);
    //Nothing to jump to if container is minimized, so skip
    if (widget.scrollController.hasClients) widget.scrollController.jumpTo(0);
    final course = widget.course;
    final uri = GoRouterState.of(context).uri;
    // With a course, launch scoped to it, keeping where the plan was opened
    // from and its Mission; otherwise launch the activity as a standalone
    // immersive panel over the map (no course context to clear — this session
    // already has none). See routing.instructions.md.
    final launch = course != null
        ? WorkspaceNav.launchCourseActivity(uri, course.id, widget.activityId)
        : WorkspaceNav.openActivity(uri, widget.activityId, launch: true);
    PlayChoiceIntent.launched(widget.activityId, from: uri, to: launch);
    context.go(launch);
    return true;
  }

  void goToCourse() {
    final course = widget.course;
    if (course == null) return;
    // world_v2: token nav to the course card (no stacked route push). No
    // section param — it would scroll the page on open (#8357); the course
    // plan already leads the page. See routing.instructions.md.
    context.go(
      WorkspaceNav.openCourse(GoRouterState.of(context).uri, course.id),
    );
  }

  /// Inviting to the course is power-gated. A learner without invite rights can
  /// only fail on the invite page, so the CTA isn't offered to them (#7875).
  bool get canInviteToCourse => widget.course?.canInvite == true;

  void inviteToCourse() {
    final course = widget.course;
    if (course == null || !course.canInvite) return;
    // world_v2: token nav to the course's invite page (no stacked route push).
    context.go(
      WorkspaceNav.openCoursePageFor(
        GoRouterState.of(context).uri,
        course.id,
        RoomSubpageEnum.invite,
      ),
    );
  }

  /// Show a session from the join list inside this activity's panel, so its
  /// close is a back arrow to the list.
  void _viewSession(String roomId) => context.go(
    WorkspaceNav.openActivitySession(
      GoRouterState.of(context).uri,
      widget.activityId,
      roomId,
    ),
  );

  /// Joins [roomId], tapped in the open sessions list: into the chat when its
  /// one open seat is claimed, else to the session's page. The learner chose
  /// this session, so a lost seat doesn't move them to another.
  Future<void> joinActivityByRoomId(String roomId) async {
    final resp = await showFutureLoadingDialog(
      context: context,
      future: () => _joinAndClaimSeat(roomId),
    );
    if (resp.isError) return;
    await ActivitySessionPreviewRepo.set(roomId);
    if (!mounted) return;
    if (resp.result == _SeatOutcome.seated) {
      NavigationUtil.goToSpaceRoute(roomId, [], context);
    } else {
      _viewSession(roomId);
    }
  }

  /// Joins [roomId] if the learner isn't in it yet, then claims its seat when
  /// exactly one is open.
  Future<_SeatOutcome> _joinAndClaimSeat(String roomId) async {
    final client = Matrix.of(context).client;
    final existing = client.getRoomById(roomId);
    if (existing == null || existing.membership != Membership.join) {
      try {
        await client.joinRoom(
          roomId,
          via: widget.course?.spaceChildren
              .firstWhereOrNull((child) => child.roomId == roomId)
              ?.via,
        );
      } on MatrixException catch (e) {
        // A join refused for this room: not allowed in, or nobody in it may
        // let a member in (a 404 `M_UNKNOWN`, "No known servers"). Any other
        // answer, a rate limit or an expired sign-in, is not about the room.
        if (_refusalCodes.contains(e.errcode)) throw _JoinRefused(e);
        rethrow;
      }
      final joined = client.getRoomById(roomId);
      if (joined == null || joined.membership != Membership.join) {
        await client.waitForRoomInSync(roomId, join: true);
      }
    }
    return _claimOnlyOpenRole(client.getRoomById(roomId));
  }

  /// Leaves a session whose seat was gone, so the learner isn't left a member.
  Future<void> _leaveWithoutSeat(String roomId) async {
    final room = Matrix.of(context).client.getRoomById(roomId);
    if (room == null || room.membership != Membership.join) return;
    try {
      await room.leave();
    } catch (e, s) {
      // silent-ok: the next session is still worth trying; logged.
      ErrorHandler.logError(e: e, s: s, data: {'roomId': roomId});
    }
  }

  /// Claims [room]'s seat when exactly one is open.
  Future<_SeatOutcome> _claimOnlyOpenRole(Room? room) async {
    final activity = widget.activity;
    if (room == null || activity == null) return _SeatOutcome.noSeat;
    if (room.hasPickedRole) return _SeatOutcome.seated;
    // Seat math needs each holder's membership (left holders free a seat).
    await room.requestParticipants(
      const [Membership.join, Membership.invite, Membership.knock],
      false,
      true,
    );
    final taken = room.assignedRoles?.keys.toSet() ?? const <String>{};
    final open = [
      for (final role in activity.roles.values)
        if (!taken.contains(role.id)) role,
    ];
    if (open.isEmpty) return _SeatOutcome.noSeat;
    if (open.length > 1) return _SeatOutcome.picksRole;
    try {
      await room.joinActivity(open.single, plan: activity);
    } on RoleException {
      // silent-ok: someone took the seat first; the caller decides what next.
      return _SeatOutcome.noSeat;
    }
    // The claim rewrites the whole roles state, so a simultaneous claim can
    // silently overwrite it; reading it back catches that.
    return await _stillHoldsSeat(room, open.single.id)
        ? _SeatOutcome.seated
        : _SeatOutcome.noSeat;
  }

  Future<bool> _stillHoldsSeat(Room room, String roleId) async {
    try {
      final content = await room.client.getRoomStateWithKey(
        room.id,
        PangeaEventTypes.activityRole,
        '',
      );
      final holder = ActivityRolesModel.fromJson(content).roles[roleId];
      return holder?.userId == room.client.userID;
    } catch (e, s) {
      // silent-ok: the claim succeeded; an unreadable check keeps the seat.
      ErrorHandler.logError(e: e, s: s, data: {'roomId': room.id});
      return true;
    }
  }

  @override
  Widget build(BuildContext context) =>
      ActivitySessionStartView(widget.controller, sessionController: this);
}

/// The server refused a join to a session: it is not this learner's to join.
class _JoinRefused implements Exception {
  final MatrixException cause;
  const _JoinRefused(this.cause);

  @override
  String toString() => cause.toString();
}

/// Where a learner stands in a session after trying for its seat.
enum _SeatOutcome {
  /// They hold a role and can go into the session.
  seated,

  /// Several roles are open, so they choose one from the session's page.
  picksRole,

  /// No seat was left for them.
  noSeat,
}
