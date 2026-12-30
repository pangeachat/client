import 'dart:async';

import 'package:flutter/material.dart';

import 'package:collection/collection.dart';
import 'package:go_router/go_router.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/activity_sessions/activity_plan_model.dart';
import 'package:fluffychat/features/activity_sessions/activity_roles_room_extension.dart';
import 'package:fluffychat/features/activity_sessions/activity_room_extension.dart';
import 'package:fluffychat/features/activity_sessions/play_choice_intent.dart';
import 'package:fluffychat/features/activity_sessions/play_level.dart';
import 'package:fluffychat/features/activity_sessions/play_with_bot_intent.dart';
import 'package:fluffychat/features/bot/utils/bot_name.dart';
import 'package:fluffychat/features/navigation/route_facts.dart';
import 'package:fluffychat/features/navigation/workspace_nav.dart';
import 'package:fluffychat/features/room_summaries/room_summary_extension.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/pangea/common/utils/firebase_analytics.dart';
import 'package:fluffychat/pangea/extensions/pangea_room_extension.dart';
import 'package:fluffychat/routes/chat/activity_sessions/activity_session_start_page.dart';
import 'package:fluffychat/routes/chat/activity_sessions/activity_session_state_controller.dart';
import 'package:fluffychat/routes/chat/activity_sessions/activity_sessions_start_view.dart';
import 'package:fluffychat/routes/chat/activity_sessions/bot_join_error_dialog.dart';
import 'package:fluffychat/routes/chat/activity_sessions/launch_activity_session.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';
import 'package:fluffychat/utils/navigation_util.dart';
import 'package:fluffychat/widgets/future_loading_dialog.dart';
import 'package:fluffychat/widgets/matrix.dart';

class SelectRoleSession extends StatefulWidget {
  final String? roomId;
  final Room? course;
  final ActivityPlanModel? activity;
  final RoomSummaryResponse? summary;
  final ActivitySessionStartState controller;

  const SelectRoleSession({
    required this.roomId,
    required this.course,
    required this.activity,
    required this.summary,
    required this.controller,
    super.key,
  });

  @override
  SelectRoleSessionController createState() => SelectRoleSessionController();
}

class SelectRoleSessionController extends State<SelectRoleSession>
    implements ActivitySessionStateController {
  String? _selectedRoleId;
  bool _confirming = false;
  final _goalsHandler = GoalsSubscriptionHandler();

  /// Whether the role cards have had their one scroll into view.
  bool _revealedRoleCards = false;

  @override
  void initState() {
    super.initState();
    // A fresh role selection starts unpicked — a stale pick from an earlier
    // visit would satisfy the roles tutorial's armed step instantly.
    widget.controller.pickedRoleNotifier.value = null;
    _revealRoleCardsOnceLoaded();
    // The page's bar is mid-build here, so its notifiers wait a frame.
    WidgetsBinding.instance.addPostFrameCallback((_) => _showStartStep());
  }

  /// Whether Confirm brings the bot, read once when this step opens: the
  /// bot's intent expires, and the line must go on saying what Confirm does.
  late final bool _startWithBot =
      widget.roomId == null &&
      PlayWithBotIntent.isPending(widget.controller.widget.activityId);

  /// The bar says what was chosen so far (#10149). A start of the learner's
  /// own has no session yet (it launches on Confirm), so its back returns to
  /// the level step and loses nothing. A session being viewed keeps its own
  /// way back, which leaves that session.
  void _showStartStep() {
    if (!mounted) return;
    final page = widget.controller;
    final activityId = page.widget.activityId;
    final role = widget.activity?.roles[_selectedRoleId]?.name;
    final roomId = widget.roomId;
    if (roomId != null) {
      if (page.stepBack.value == _backToLevelStep) page.stepBack.value = null;
      // Said from the session itself, once it is known: its room's plan, or
      // else its preview. Until then the line says nothing.
      final room = Matrix.of(context).client.getRoomById(roomId);
      final known =
          room?.getState(PangeaEventTypes.activityPlan) != null ||
          widget.summary != null;
      if (!known) {
        page.clearStartChoices(this);
        return;
      }
      final withBot = page.assignedRoles.values.any(
        (seat) => seat.userId == BotName.byEnvironment,
      );
      page.showStartChoices(this, (
        choice: withBot ? PlayChoice.bot : PlayChoice.others,
        level: _joinedPlayLevel(room),
        role: role,
      ));
      return;
    }
    page.stepBack.value = _backToLevelStep;
    // Reached by a launch link or a page reload: no choice is remembered, so
    // there is nothing to say, and back lands on the play choice.
    if (PlayChoiceIntent.peek(activityId) == null) {
      page.clearStartChoices(this);
      return;
    }
    page.showStartChoices(this, (
      // What Confirm will do, not what was tapped.
      choice: _startWithBot ? PlayChoice.bot : PlayChoice.others,
      level: PlayLevelIntent.peek(activityId),
      role: role,
    ));
  }

  void _backToLevelStep() {
    // The bar can deliver a second tap after the first has left this step.
    if (!mounted) return;
    final activityId = widget.controller.widget.activityId;
    PlayChoiceIntent.resumeLevelStep(activityId);
    final current = GoRouterState.of(context).uri;
    final from = PlayChoiceIntent.takeLaunchedFrom(activityId, current);
    context.go(
      from?.toString() ?? WorkspaceNav.backFromActivityLaunch(current),
    );
  }

  /// On a short screen the role names sit below the picture, out of view. A
  /// launch opened from its link gets here before the plan, and so the cards,
  /// have loaded.
  void _revealRoleCardsOnceLoaded() {
    if (_revealedRoleCards || widget.controller.loading) return;
    _revealedRoleCards = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.controller.revealRoleCards();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _goalsHandler.init(widget.roomId, context, setState, () => mounted);
  }

  @override
  void dispose() {
    _goalsHandler.cancel();
    final page = widget.controller;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!page.mounted) return;
      if (page.stepBack.value == _backToLevelStep) page.stepBack.value = null;
      page.clearStartChoices(this);
    });
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant SelectRoleSession oldWidget) {
    super.didUpdateWidget(oldWidget);
    _revealRoleCardsOnceLoaded();
    if (oldWidget.roomId != widget.roomId) {
      setState(() {
        _selectedRoleId = null;
        _goalsHandler.clearCache();
      });
      widget.controller.pickedRoleNotifier.value = null;
    }
    // A session's preview can land after this step opens, and the session
    // shown can change; the line follows either.
    if (widget.roomId != null || oldWidget.roomId != widget.roomId) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _showStartStep());
    }
  }

  Room? get activityRoom => widget.roomId != null
      ? Matrix.of(context).client.getRoomById(widget.roomId!)
      : null;

  bool get canConfirmRole =>
      _selectedRoleId != null &&
      widget.activity?.roles[_selectedRoleId] != null;

  @override
  String? get descriptionText {
    if (_selectedRoleId == null) {
      return activityRoom?.isRoomAdmin ?? false
          ? L10n.of(context).chooseRole
          : L10n.of(context).chooseRoleToParticipate;
    }
    return null;
  }

  @override
  List<ActivityRoleGoal>? get selectedRoleGoals {
    if (_selectedRoleId == null) return null;
    return widget.activity?.roles[_selectedRoleId]?.allGoals;
  }

  @override
  Set<String> completedGoalIdsForRole(String id) => _goalsHandler.scan(
    id,
    Matrix.of(context).client,
    activityId: widget.activity?.activityId,
    activity: widget.activity,
  );

  @override
  Set<String> get selectedRoleCompletedGoalIds {
    final id = _selectedRoleId;
    if (id == null) return {};
    return completedGoalIdsForRole(id);
  }

  @override
  bool showStarsCard(String id) => false;

  /// Faded, as on the page before a session is chosen, until the taken seats
  /// are known: at full strength an unnamed card reads as an open seat.
  @override
  double get roleCardOpacity =>
      widget.controller.awaitingLinkedSession ? 0.7 : 1.0;

  @override
  bool get showRoleCards => true;

  @override
  bool get showDescriptionSection => true;

  @override
  bool isRoleShimmering(String id) =>
      _selectedRoleId != null ? false : canSelectRole(id);

  @override
  bool isRoleSelected(String id) => _selectedRoleId == id;

  @override
  bool canSelectRole(String id) {
    if (widget.activity == null || widget.controller.awaitingLinkedSession) {
      return false;
    }
    return !widget.controller.assignedRoles.containsKey(id);
  }

  @override
  void selectRole(String id) {
    if (mounted) {
      setState(() {
        _selectedRoleId = _selectedRoleId == id ? null : id;
      });
      // Published for the roles tutorial's armed step — picking a role is the
      // thing it is waiting for.
      widget.controller.pickedRoleNotifier.value = _selectedRoleId;
      _showStartStep();
    }
  }

  Future<void> confirmRoleSelection() async {
    // One confirm at a time: a fast double-tap (before the loading dialog
    // mounts) would otherwise create two session rooms with two independent
    // version pins. Whatever the outcome, Confirm works again afterwards, so a
    // failed launch or join can be retried.
    if (_confirming) return;
    _confirming = true;
    try {
      await _confirmRoleSelection();
    } finally {
      _confirming = false;
    }
  }

  Future<void> _confirmRoleSelection() async {
    final activity = widget.activity;
    if (activity == null) {
      ErrorHandler.logError(
        e: "Activity plan model is null in confirmRoleSelection",
        data: {},
      );
      return;
    }

    final selectedRoleId = _selectedRoleId;
    if (selectedRoleId == null) {
      ErrorHandler.logError(
        e: "Cannot confirm role selection without selectedRoleId",
        data: {},
      );
      return;
    }

    final activityRoom = this.activityRoom;
    String? roomId = widget.roomId;
    // A session joined here keeps the level its starter chose; one launched
    // here takes the level picked on the play screen.
    PlayLevel? launchedLevel;
    final sessionClient = Matrix.of(context).client;
    if (activityRoom != null && activityRoom.membership == Membership.join) {
      await showFutureLoadingDialog(
        context: context,
        future: () => activityRoom.joinActivity(
          activity.roles[selectedRoleId]!,
          plan: activity,
        ),
      );
    } else if (widget.roomId != null) {
      final resp = await showFutureLoadingDialog(
        context: context,
        future: _joinActivity,
      );
      // The session may have closed since the page read it: the next look
      // says so in place of another join that fails. Not awaited, so a slow
      // read does not hold Confirm.
      if (resp.isError && mounted) {
        unawaited(
          widget.controller.refreshSummaries().then<void>(
            (_) {},
            onError: (Object e, StackTrace s) => ErrorHandler.logError(
              e: e,
              s: s,
              data: {'roomId': widget.roomId},
            ),
          ),
        );
      }
    } else {
      final client = Matrix.of(context).client;
      final l10n = L10n.of(context);
      // Peeked, not taken: a failed launch leaves Confirm retryable with the
      // same choice.
      final level = PlayLevelIntent.peek(activity.activityId);
      // Read once, so the bot's seat below matches the launch even if the
      // intent expires during it.
      // The choice this step opened with still stands, however long the
      // learner took to pick a role.
      if (_startWithBot) {
        PlayWithBotIntent.set(activity.activityId, withBot: true);
      }
      final withBot = PlayWithBotIntent.isPending(activity.activityId);
      // The Can-Do on show in the course the activity was opened from.
      final openedFromCanDoId = selectedMissionIdFor(
        GoRouterState.of(context).uri,
      );
      final resp = await showFutureLoadingDialog(
        context: context,
        futureWithStatus: (setStatus) => client.launchActivitySession(
          activity,
          activity.roles[selectedRoleId],
          primarySpace: widget.course,
          playLevel: level,
          openedFromCanDoId: openedFromCanDoId,
          onStage: (stage) => setStatus(stage.label(l10n)),
        ),
      );
      if (resp.isError || resp.result == null) {
        // No session was made. Confirm stays retryable with the same choice,
        // bot included; the intent's own expiry keeps it out of a later
        // launch.
        PlayWithBotIntent.set(activity.activityId, withBot: withBot);
      }

      if (!resp.isError && resp.result != null) {
        PlayLevelIntent.consume(activity.activityId);
        PlayChoiceIntent.consume(activity.activityId);
        launchedLevel = PlayLevel.storedFor(
          level,
          seats: activity.req.numberOfParticipants,
        );
        roomId = resp.result;
        final room = client.getRoomById(roomId!);
        // The page can swap this picker for the waiting room before the launch
        // returns, so continue from the page, which outlives the swap.
        final page = widget.controller;
        PlayWithBotIntent.consume(activity.activityId);
        if (withBot && room != null && page.mounted) {
          await showDialog(
            context: page.context,
            builder: (_) => PlayWithBotLoadingDialog(room: room),
          );
        }
        if (!page.mounted) return;
        NavigationUtil.goToSpaceRoute(roomId, [], page.context);
      }
    }

    GoogleAnalytics.startActivity(
      activity.activityId,
      roomId ?? '',
      // A failed launch has no room yet, and a failed join may not have the
      // room's plan in the store; the event still says how the session is
      // played.
      playLevel:
          launchedLevel ??
          (roomId == null
              ? PlayLevelIntent.peek(activity.activityId)
              : _joinedPlayLevel(sessionClient.getRoomById(roomId))),
      versionPinHonored: !activity.usedFallbackVersion,
      fallbackCause: activity.fallbackCause,
    );
  }

  /// How the session being joined is played: its room's own plan reference
  /// when that has synced, else what its preview said, else easy (absent
  /// reads as easy).
  PlayLevel _joinedPlayLevel(Room? room) =>
      room?.getState(PangeaEventTypes.activityPlan) != null
      ? room!.playLevel
      : widget.summary?.playLevel ?? PlayLevel.easy;

  Future<void> _joinActivity() async {
    if (widget.roomId == null) {
      throw Exception(
        "Cannot join activity: room ID is required but not provided",
      );
    }

    // The start page swaps this picker for the confirmed-role view as soon as
    // the claimed role syncs, which can be before the claim returns. So past
    // the first await nothing reads this State's context (CLIENT-EZ3).
    final client = Matrix.of(context).client;
    final page = widget.controller;
    Room? room() => client.getRoomById(widget.roomId!);

    if (room()?.membership != Membership.join) {
      await client.joinRoom(
        widget.roomId!,
        serverName: widget.course?.spaceChildren
            .firstWhereOrNull((child) => child.roomId == widget.roomId)
            ?.via,
      );

      if (room()?.membership != Membership.join) {
        await client.waitForRoomInSync(widget.roomId!, join: true);
      }

      if (room()?.membership != Membership.join) {
        throw Exception(
          "Failed to join activity room. "
          "Room ID: ${widget.roomId}, "
          "Membership status: ${room()?.membership}",
        );
      }
    }

    final activity = widget.activity;
    if (activity == null) {
      throw StateError("Activity plan model is null in _joinActivity");
    }

    try {
      // Since the method that check for assigned roles needs to know each
      // participant's membership status (to exclude left users), we need
      // to pre-load the room's participants list.
      await room()!.requestParticipants(
        const [Membership.join, Membership.invite, Membership.knock],
        false,
        true,
      );

      await room()!.joinActivity(
        activity.roles[_selectedRoleId]!,
        plan: activity,
      );
    } catch (e) {
      if (e is! RoleException) {
        rethrow;
      }
    }

    // The start page outlives the swap; it is gone only if the learner left.
    if (page.mounted) {
      NavigationUtil.goToSpaceRoute(widget.roomId, [], page.context);
    }
  }

  @override
  Widget build(BuildContext context) =>
      ActivitySessionStartView(widget.controller, sessionController: this);
}
