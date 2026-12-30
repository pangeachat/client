import 'dart:async';

import 'package:flutter/material.dart';

import 'package:matrix/matrix.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

import 'package:fluffychat/features/activity_sessions/activity_plan_model.dart';
import 'package:fluffychat/features/activity_sessions/activity_roles_room_extension.dart';
import 'package:fluffychat/features/activity_sessions/activity_room_extension.dart';
import 'package:fluffychat/features/activity_sessions/bot_activty_role_room_extension.dart';
import 'package:fluffychat/features/activity_sessions/play_choice_intent.dart';
import 'package:fluffychat/features/bot/utils/bot_name.dart';
import 'package:fluffychat/features/notifications/open_session_notice.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/pangea/extensions/pangea_room_extension.dart';
import 'package:fluffychat/routes/chat/activity_sessions/activity_session_start_page.dart';
import 'package:fluffychat/routes/chat/activity_sessions/activity_session_state_controller.dart';
import 'package:fluffychat/routes/chat/activity_sessions/activity_sessions_start_view.dart';
import 'package:fluffychat/routes/chat/activity_sessions/bot_join_error_dialog.dart';
import 'package:fluffychat/routes/chat/activity_sessions/course_ping_extension.dart';
import 'package:fluffychat/routes/chat/activity_sessions/session_presence_tracker.dart';
import 'package:fluffychat/utils/matrix_sdk_extensions/matrix_locals.dart';
import 'package:fluffychat/utils/navigation_util.dart';
import 'package:fluffychat/widgets/adaptive_dialogs/show_ok_cancel_alert_dialog.dart';
import 'package:fluffychat/widgets/future_loading_dialog.dart';
import 'package:fluffychat/widgets/matrix.dart';

class ConfirmedRoleSession extends StatefulWidget {
  final Room room;
  final String activityId;
  final ActivityPlanModel? activity;
  final ActivitySessionStartState controller;

  const ConfirmedRoleSession({
    super.key,
    required this.room,
    required this.activityId,
    required this.controller,
    this.activity,
  });

  @override
  ConfirmedRoleSessionController createState() =>
      ConfirmedRoleSessionController();
}

class ConfirmedRoleSessionController extends State<ConfirmedRoleSession>
    implements ActivitySessionStateController {
  /// The once-a-minute limit on pinging the course, against spam. Held in
  /// memory on this page, so it limits this device only and resets if the
  /// learner leaves the page and comes back. See
  /// activity-start-page.instructions.md, "The waiting room".
  Timer? _pingCooldown;
  final _goalsHandler = GoalsSubscriptionHandler();

  /// Ticks every second, driving the waiting timer.
  /// Only the widgets that read it rebuild.
  final ValueNotifier<DateTime> clock = ValueNotifier(DateTime.now());
  Timer? _clockTimer;

  /// Live presence of the course's members, kept current by the SDK's
  /// presence stream — no polling.
  late final SessionPresenceTracker presence;

  /// The course's joined members other than you and the bot; null until
  /// loaded, or when the session has no source course.
  final ValueNotifier<List<String>?> coursemateIds = ValueNotifier(null);

  StreamSubscription? _roomStateSub;
  StreamSubscription? _memberChangeSub;
  bool _rereadingSession = false;
  bool _rereadSessionAgain = false;
  bool _openedChat = false;

  @override
  void initState() {
    super.initState();
    presence = SessionPresenceTracker(widget.room.client);
    _clockTimer = Timer.periodic(
      const Duration(seconds: 1),
      (_) => clock.value = DateTime.now(),
    );
    _loadCoursemates();
    _roomStateSub = widget.room.client.onRoomState.stream
        .where((update) => update.roomId == widget.room.id)
        .listen((_) {
          _openChatOnceStarted();
          _showStartChoices();
        });
    // From the sync, not [Client.onRoomState]: that stream also carries each
    // member [Room.requestParticipants] loads, which the ping button asks for
    // on every build, and it leaves out a member who left a room whose
    // members are not loaded yet.
    _memberChangeSub = widget.room.client.onSync.stream
        .where(_carriesMemberChange)
        .listen((_) => _rereadSessionOnMemberChange());
    _openChatOnceStarted();
    OpenSessionNotice.offerBotIn.addListener(_offerBotIfOpenedFromNotice);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _offerBotIfOpenedFromNotice();
      _showStartChoices();
    });
  }

  @override
  void didUpdateWidget(covariant ConfirmedRoleSession oldWidget) {
    super.didUpdateWidget(oldWidget);
    // The plan can load or be translated after the room opens; the role named
    // on the line follows it.
    WidgetsBinding.instance.addPostFrameCallback((_) => _showStartChoices());
  }

  /// The waiting room keeps the line under the title, read from the session
  /// itself, so a learner who comes back later still sees how it is played
  /// and which role is theirs (#10149).
  void _showStartChoices() {
    final page = widget.controller;
    if (!mounted || !page.mounted) return;
    final room = widget.room;
    page.showStartChoices(this, (
      // The live seat: the roles keep the entry of a bot that left (#8099).
      choice: room.botHasActivityRole ? PlayChoice.bot : PlayChoice.others,
      level: room.playLevel,
      // The seat's own record names the role when the plan cannot.
      role: room.ownRole?.name ?? room.ownRoleState?.role,
    ));
  }

  /// Opens the chat once every seat is filled, whether that happens while the
  /// learner waits or before they arrive.
  void _openChatOnceStarted() {
    if (_openedChat || !sessionStarted) return;
    _openedChat = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) continueToChat();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _goalsHandler.init(widget.room.id, context, setState, () => mounted);
  }

  @override
  void dispose() {
    _roomStateSub?.cancel();
    _memberChangeSub?.cancel();
    OpenSessionNotice.offerBotIn.removeListener(_offerBotIfOpenedFromNotice);
    _pingCooldown?.cancel();
    _clockTimer?.cancel();
    clock.dispose();
    presence.dispose();
    coursemateIds.dispose();
    _goalsHandler.cancel();
    final page = widget.controller;
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => page.clearStartChoices(this),
    );
    super.dispose();
  }

  /// When the session was created — what the waiting timer counts from, so
  /// it survives leaving and coming back.
  DateTime? get waitingSince {
    final create = widget.room.getState(EventTypes.RoomCreate);
    return create is Event ? create.originServerTs : null;
  }

  /// When Pangea Bot takes the open seat on its own, which the waiting timer
  /// then counts down to; null when it won't.
  DateTime? get botJoinsAt => widget.room.botFillsOpenSeatAt;

  /// Coursemates online right now — the avatar presence dot's rule.
  int get onlineCoursemateCount =>
      presence.onlineCount(coursemateIds.value ?? const []);

  Future<void> _loadCoursemates() async {
    final course = this.course;
    if (course == null) return;
    final client = widget.room.client;
    try {
      final members = await course.requestParticipants([Membership.join]);
      final ids = [
        for (final member in members)
          if (member.id != client.userID && member.id != BotName.byEnvironment)
            member.id,
      ];
      if (!mounted) return;
      // Cached only: sync already keeps coursemates' presence current, and a
      // big course shouldn't fire one request per member.
      presence.watch(ids, cachedOnly: true);
      coursemateIds.value = ids;
    } catch (e, s) {
      ErrorHandler.logError(
        e: e,
        s: s,
        data: {'roomId': widget.room.id},
        level: SentryLevel.warning,
      );
    }
  }

  /// The course whose roster the ping reaches and the active count reads:
  /// the one this session was launched from, never a course it was merely
  /// fanned out into ([Room.sourceCourse]). The page's borrowed course context
  /// can be any space parent, so it can't drive a write against the course
  /// (#8097). The waiting room names it, so a learner browsing another course
  /// can see which one this is.
  Room? get course => widget.room.sourceCourse;

  bool get showPingCourse =>
      course != null && !widget.controller.sessionClosedToNewMembers;

  bool get showInviteOptions => widget.room.isRoomAdmin;

  // Gate on the bot's live seat, not the sticky pangea.bot_participant
  // marker: the marker survives the bot leaving, and the button must come
  // back whenever the bot holds no role (#8099).
  bool get enablePlayWithBot =>
      showInviteOptions && !widget.room.botHasActivityRole;

  /// Every seat is filled. The chat opens on its own ([_openChatOnceStarted]);
  /// if this page shows anyway, it offers Continue instead of the waiting room
  /// (activity-start-page.instructions.md, "The CTA row").
  bool get sessionStarted => widget.room.isActivityStarted;

  void continueToChat() =>
      NavigationUtil.goToSpaceRoute(widget.room.id, [], context);

  @override
  String get descriptionText {
    if (sessionStarted) return L10n.of(context).inOngoingActivity;
    final roles = widget.room.numRemainingRoles;
    return roles > 1
        ? L10n.of(context).waitingToFillRole(roles)
        : L10n.of(context).waitingToFillOneRole;
  }

  @override
  List<ActivityRoleGoal>? get selectedRoleGoals {
    final roleId = widget.room.ownRoleState?.id;
    if (roleId == null) return null;
    return widget.activity?.roles[roleId]?.allGoals;
  }

  @override
  Set<String> get selectedRoleCompletedGoalIds {
    final roleId = widget.room.ownRoleState?.id;
    if (roleId == null) return {};
    return _goalsHandler.scan(
      roleId,
      Matrix.of(context).client,
      activityId: widget.activityId,
      activity: widget.activity,
    );
  }

  @override
  bool isRoleSelected(String id) => widget.room.ownRoleState?.id == id;

  @override
  bool isRoleShimmering(String id) => false;

  @override
  bool canSelectRole(String id) => false;

  @override
  void selectRole(String id) {}

  @override
  bool showStarsCard(String id) => false;

  @override
  double get roleCardOpacity => 1.0;

  @override
  bool get showRoleCards => true;

  @override
  bool get showDescriptionSection => true;

  @override
  Set<String> completedGoalIdsForRole(String id) => {};

  /// Whether a new member can still join depends on who is in the room, and
  /// only the server can say ([RoomSummaryResponse.closedToNewMembers]), so a
  /// member coming or going re-reads the page's sessions. The page's last
  /// read stands when this one fails.
  /// One read at a time; changes that land during it share one more read.
  Future<void> _rereadSessionOnMemberChange() async {
    if (_rereadingSession) {
      _rereadSessionAgain = true;
      return;
    }
    _rereadingSession = true;
    do {
      _rereadSessionAgain = false;
      try {
        await widget.controller.refreshSummaries();
      } catch (e, s) {
        ErrorHandler.logError(e: e, s: s, data: {'roomId': widget.room.id});
      }
    } while (_rereadSessionAgain && mounted);
    _rereadingSession = false;
    if (mounted) setState(() {});
  }

  bool _carriesMemberChange(SyncUpdate sync) {
    final update = sync.rooms?.join?[widget.room.id];
    if (update == null) return false;
    return [
      ...?update.state,
      ...?update.timeline?.events,
    ].any((event) => event.type == EventTypes.RoomMember);
  }

  Future<bool> get canPingParticipants async {
    final course = this.course;
    if (course == null) return false;
    // A ping would call coursemates to a join that can only fail.
    if (widget.controller.sessionClosedToNewMembers) return false;
    if (_pingCooldown != null && _pingCooldown!.isActive) return false;

    final courseParticipants = await course.requestParticipants(
      [Membership.join, Membership.invite, Membership.knock],
      false,
      true,
    );

    final roomParticipants = await widget.room.requestParticipants(
      [Membership.join, Membership.invite, Membership.knock],
      false,
      true,
    );

    for (final p in courseParticipants) {
      if (p.id == BotName.byEnvironment) continue;
      if (roomParticipants.any((rp) => rp.id == p.id)) continue;
      return true;
    }

    return false;
  }

  void inviteFriends() {
    NavigationUtil.goToSpaceRoute(widget.room.id, ['invite'], context);
  }

  Future<void> pingCourse() =>
      showFutureLoadingDialog(context: context, future: _pingCourse);

  Future<void> _pingCourse() async {
    final course = this.course;
    if (course == null) {
      throw Exception("Activity was not launched from a course");
    }

    if (!(await canPingParticipants)) {
      throw Exception("Ping is on cooldown");
    }

    _pingCooldown?.cancel();
    _pingCooldown = Timer(const Duration(minutes: 1), () {
      _pingCooldown = null;
      if (mounted) setState(() {});
    });

    await course.sendActivityPing(
      L10n.of(context).pingParticipantsNotification(
        widget.room.client.userID!.localpart ?? widget.room.client.userID!,
        widget.room.getLocalizedDisplayname(MatrixLocals(L10n.of(context))),
      ),
      activityId: widget.activityId,
      sessionRoomId: widget.room.id,
    );

    if (mounted) {
      setState(() {});
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(L10n.of(context).pingSent, textAlign: TextAlign.center),
          duration: const Duration(milliseconds: 2000),
        ),
      );
    }
  }

  /// Opened from the open-session notice: offer the bot once, while it can
  /// still be added.
  Future<void> _offerBotIfOpenedFromNotice() async {
    if (!mounted || OpenSessionNotice.offerBotIn.value != widget.room.id) {
      return;
    }
    OpenSessionNotice.offerBotIn.value = null;
    if (sessionStarted || !enablePlayWithBot) return;
    final l10n = L10n.of(context);
    final result = await showOkCancelAlertDialog(
      context: context,
      title: l10n.playWithBotNowTitle,
      message: l10n.playWithBotNowMessage,
      okLabel: l10n.playWithBot,
      cancelLabel: l10n.keepWaiting,
    );
    if (result == OkCancelResult.ok && mounted) await playWithBot();
  }

  Future<void> playWithBot() async {
    await showDialog(
      context: context,
      builder: (_) => PlayWithBotLoadingDialog(room: widget.room),
    );
  }

  @override
  Widget build(BuildContext context) =>
      ActivitySessionStartView(widget.controller, sessionController: this);
}
