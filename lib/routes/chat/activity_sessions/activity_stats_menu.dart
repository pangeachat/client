import 'dart:async';

import 'package:flutter/material.dart';

import 'package:matrix/matrix.dart';

import 'package:fluffychat/config/pangea_colors.dart';
import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/features/activity_sessions/activity_call_finisher.dart';
import 'package:fluffychat/features/activity_sessions/activity_mode.dart';
import 'package:fluffychat/features/activity_sessions/activity_plan_model.dart';
import 'package:fluffychat/features/activity_sessions/activity_roles_room_extension.dart';
import 'package:fluffychat/features/activity_sessions/activity_room_extension.dart';
import 'package:fluffychat/features/activity_sessions/activity_summary_room_extension.dart';
import 'package:fluffychat/features/activity_sessions/bot_activty_role_room_extension.dart';
import 'package:fluffychat/features/activity_sessions/play_level.dart';
import 'package:fluffychat/features/languages/language_model.dart';
import 'package:fluffychat/features/languages/p_language_store.dart';
import 'package:fluffychat/features/quests/lo_progression.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/config/environment.dart';
import 'package:fluffychat/pangea/extensions/pangea_room_extension.dart';
import 'package:fluffychat/routes/chat/activity_sessions/activity_dropdown_content.dart';
import 'package:fluffychat/routes/chat/activity_sessions/activity_dropdown_header.dart';
import 'package:fluffychat/routes/chat/activity_sessions/activity_goal_header_overlay.dart';
import 'package:fluffychat/routes/chat/activity_sessions/end_activity_dialog.dart';
import 'package:fluffychat/routes/chat/activity_sessions/goal_header_label.dart';
import 'package:fluffychat/routes/chat/activity_sessions/goal_header_session_xp.dart';
import 'package:fluffychat/routes/chat/activity_sessions/goal_progress_mixin.dart';
import 'package:fluffychat/routes/chat/activity_sessions/hard_session_call_bar.dart';
import 'package:fluffychat/routes/chat/calls/call_session.dart' as call_ui;
import 'package:fluffychat/routes/chat/calls/chat_call_host.dart';
import 'package:fluffychat/routes/chat/choreographer/activity_orchestrator/goal_claim_repo.dart';
import 'package:fluffychat/routes/chat/choreographer/activity_orchestrator/goal_report_dialog.dart';
import 'package:fluffychat/routes/chat/choreographer/activity_orchestrator/goal_report_repo.dart';
import 'package:fluffychat/routes/chat/choreographer/activity_orchestrator/orchestrator_room_extension.dart';
import 'package:fluffychat/widgets/future_loading_dialog.dart';
import 'package:fluffychat/widgets/matrix.dart';

/// Sends a learner's end-of-activity claim that they finished [goalIds].
typedef ClaimGoals =
    Future<void> Function({
      required String roomId,
      required String roleId,
      required List<String> goalIds,
    });

/// The live session's goal header. Holds no vocab list: ActivityVocabWidget
/// was taken out of this menu on purpose (#7283), so do not add it back.
class ActivityStatsMenu extends StatelessWidget with GoalProgressMixin {
  final ValueNotifier<bool> visibilityNotifier;
  final void Function(bool) setShowDropdown;
  final ValueNotifier<ActivityRoleGoal?> activeGoalNotifier;
  final Room room;

  /// Sends the claim behind "I finished all my goals". Defaults to
  /// [GoalClaimRepo]; tests pass their own.
  final ClaimGoals? claimGoals;

  const ActivityStatsMenu({
    required this.visibilityNotifier,
    required this.setShowDropdown,
    required this.room,
    required this.activeGoalNotifier,
    this.claimGoals,
    super.key,
  });
  LanguageModel? get _sessionLanguage {
    final targetLanguage = room.activityPlan?.req.targetLanguage;
    return targetLanguage == null
        ? null
        : PLanguageStore.byLangCode(targetLanguage);
  }

  bool get _activityComplete => room.isActivityFinished;

  /// A session played by call (Hard): its seats are finished by the bot on the
  /// learner's finish request, so "I'm done" asks for that, and the two
  /// actions that would write seats from here are not offered.
  bool get _playedByCall => room.playLevel == PlayLevel.hard;

  bool get _showWaitNotDone =>
      !_playedByCall &&
      !_activityComplete &&
      room.hasPickedRole &&
      room.hasCompletedRole;

  bool get _showEndForMe =>
      !_activityComplete && room.hasPickedRole && !room.hasCompletedRole;

  /// Never in a discussion, where each student ends their own seat.
  bool get _showEndForAll =>
      !_playedByCall &&
      !_activityComplete &&
      room.isRoomAdmin &&
      !room.isTwoPersonBotActivity &&
      !(room.activityMode?.endsPerSeat ?? false);

  bool get _showDoneButtonHint => _showEndForMe && room.hasCompletedOwnGoals;

  List<ActivityRoleGoal> get _goals => room.ownRole?.allGoals ?? [];

  bool _isGoalCompleted(ActivityRoleGoal goal) =>
      room.isOwnGoalCompleted(goal.id, goalSlug: goal.goalSlug);

  void _toggleShowDropdown() => setShowDropdown(!visibilityNotifier.value);

  /// Finishes only this learner's own role, early if they like. With goals
  /// not yet marked done it asks first: they finished them all (end, and send
  /// the team a claim for the unmarked ones), just end, or cancel
  /// (activity-session.instructions.md, "The goal header"; #9881).
  Future<void> _finishActivityForMe(BuildContext context) async {
    final unmarked = _goals.where((g) => !_isGoalCompleted(g)).toList();
    EndActivityChoice? choice;
    if (unmarked.isNotEmpty) {
      choice = await showEndActivityDialog(context);
      if (choice == null || !context.mounted) return;
    }

    // Captured before the role ends: the summary replaces this header, so
    // [context] may be gone by the time the claim answers, and the role
    // state it reads is rewritten by the ending.
    final roleId = room.ownAwardKey;
    final messenger = ScaffoldMessenger.maybeOf(context);
    final failedText = L10n.of(context).endActivityClaimFailed;
    final liveCall = _playedByCall ? Matrix.of(context).activeCall.value : null;

    final resp = await showFutureLoadingDialog(
      context: context,
      future: _playedByCall
          ? () => _requestFinishByCall(liveCall)
          : room.finishActivity,
    );
    if (resp.isError) return;
    setShowDropdown(false);

    if (choice != EndActivityChoice.finishedAllGoals || roleId == null) return;
    final goalIds = [for (final g in unmarked) g.goalSlug ?? g.id];
    final claim = claimGoals;
    if (claim != null) {
      await claim(roomId: room.id, roleId: roleId, goalIds: goalIds);
      return;
    }
    final result = await GoalClaimRepo.submit(
      roomId: room.id,
      roleId: roleId,
      goalIds: goalIds,
    );
    // The repo has already reported it; a lost claim is a lost complaint, so
    // the learner is told rather than left thinking it was sent.
    if (result.isError) {
      messenger?.showSnackBar(SnackBar(content: Text(failedText)));
    }
  }

  /// "I'm done" in a session played by call: during a live call for it, hangs
  /// up as the Hang up button does; otherwise records the intent and the
  /// finisher sends the finish request once this learner's call copies are in.
  Future<void> _requestFinishByCall(call_ui.CallSession? liveCall) =>
      ActivityCallFinisher.requestDone(room, liveCall: liveCall);

  /// "Wait, I'm not done": reopens this learner's own role. In a discussion
  /// it is a server call, so it waits and shows a failure like ending does.
  Future<void> _continueActivity(BuildContext context) async {
    final resp = await showFutureLoadingDialog(
      context: context,
      future: room.continueActivity,
    );

    if (!resp.isError) {
      setShowDropdown(false);
    }
  }

  /// The report prompt behind a goal star (staging only, for the team).
  ///
  /// Null on any other build, and null when the learner holds no role: the
  /// report names the role whose star it is, and a role-less admin has none to
  /// name — nor any stars, since the list is their own goals.
  void Function(ActivityRoleGoal)? _onReportStar(BuildContext context) {
    // The key the orchestrator awarded under: a discussion's seat key.
    final roleId = room.ownAwardKey;
    if (!Environment.isStagingEnvironment || roleId == null) return null;
    return (goal) => showGoalReportDialog(
      context: context,
      room: room,
      roleId: roleId,
      goal: goal,
      direction: _isGoalCompleted(goal)
          ? GoalReportDirection.overAward
          : GoalReportDirection.underAward,
    );
  }

  Future<void> _finishActivityForAll(BuildContext context) async {
    final resp = await showFutureLoadingDialog(
      context: context,
      future: room.finishActivityForAll,
    );

    if (!resp.isError) {
      setShowDropdown(false);
    }
  }

  @override
  Widget build(BuildContext context) {
    // Once the summary is on screen it carries the goals itself, so the header
    // has nothing left to show and all completion lives in one place (#8289).
    if (!room.showActivityChatUI || room.hasGeneratedActivitySummary) {
      return const SizedBox.shrink();
    }

    // A call that has ended is being saved: the header no longer offers an
    // active "I'm done!" and says so, until the finish lands.
    return CallSavingGap(
      room: room,
      // Only a session played by call is ever saved this way: a record
      // anywhere else is not this session's call.
      builder: (context, callSaving) =>
          _build(context, callSaving && _playedByCall),
    );
  }

  Widget _build(BuildContext context, bool callSaving) {
    final showEndForMe = _showEndForMe && !callSaving;
    return ValueListenableBuilder(
      valueListenable: activeGoalNotifier,
      builder: (context, activeGoal, _) {
        final goals = _goals;
        final allComplete = goals.isNotEmpty && room.hasCompletedOwnGoals;
        final active = allComplete
            ? null
            : (activeGoal ?? firstIncompleteGoal(goals, _isGoalCompleted));
        final hasActions =
            showEndForMe || _showEndForAll || _showWaitNotDone || callSaving;

        // A role with no goals — a role-less admin, or a legacy/unresolved plan —
        // still needs the end-activity buttons; otherwise there's nothing to show.
        if (goals.isEmpty && !hasActions) return const SizedBox.shrink();

        return ValueListenableBuilder(
          valueListenable: visibilityNotifier,
          builder: (context, showDropdown, _) {
            final ownRoleDone = room.hasCompletedRole || _activityComplete;
            final Widget? subtitle = ownRoleDone
                ? null
                : callSaving
                ? GoalHeaderLabel(L10n.of(context).activityCallSaving)
                : _showDoneButtonHint
                ? _DoneButton(onPressed: () => _finishActivityForMe(context))
                : active != null
                ? GoalHeaderLabel(active.description, maxLines: 4)
                : null;

            final collapsed = goals.isEmpty
                ? ActivityDropdownHeader(
                    goals: goals,
                    isGoalCompleted: _isGoalCompleted,
                    onToggle: _toggleShowDropdown,
                    title: L10n.of(context).activityActions,
                    contentLanguage: _sessionLanguage,
                  )
                : ActivityDropdownHeader(
                    goals: goals,
                    isGoalCompleted: _isGoalCompleted,
                    onToggle: _toggleShowDropdown,
                    activeGoalId: ownRoleDone ? null : active?.id,
                    subtitle: subtitle,
                    contentLanguage: _sessionLanguage,
                    goalXp: GoalHeaderSessionXp.shows(room) ? kGoalXp : null,
                    sessionXp: GoalHeaderSessionXp(room: room),
                  );

            return ActivityGoalHeaderOverlay(
              showDropdown: showDropdown,
              isComplete: allComplete,
              onDismiss: () => setShowDropdown(false),
              // A minimized call of this session docks under the goals.
              below: room.docksCallUnderGoals
                  ? DockedCallTile(roomId: room.id)
                  : null,
              collapsed: collapsed,
              expanded: ActivityDropdownContent(
                goals: goals,
                isGoalCompleted: _isGoalCompleted,
                onToggle: _toggleShowDropdown,
                title: goals.isEmpty ? L10n.of(context).activityActions : null,
                activeGoalId: active?.id,
                showEndForAll: _showEndForAll,
                showEndForMe: showEndForMe,
                showWaitNotDone: _showWaitNotDone,
                hasCompletedOwnGoals: room.hasCompletedOwnGoals,
                haveAllRolesCompletedAllGoals:
                    room.haveAllRolesCompletedAllGoals,
                finishActivityForAll: () => _finishActivityForAll(context),
                finishActivityForMe: () => _finishActivityForMe(context),
                continueActivity: () => _continueActivity(context),
                onReportStar: _onReportStar(context),
                goalXp: GoalHeaderSessionXp.shows(room) ? kGoalXp : null,
                sessionXp: goals.isEmpty
                    ? null
                    : GoalHeaderSessionXp(room: room),
              ),
            );
          },
        );
      },
    );
  }
}

class _DoneButton extends StatelessWidget {
  final VoidCallback onPressed;

  const _DoneButton({required this.onPressed});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isColumnMode = FluffyThemes.isColumnMode(context);
    return ElevatedButton(
      onPressed: onPressed,
      style: ElevatedButton.styleFrom(
        backgroundColor: theme.pangea.goldFixedDim,
        foregroundColor: theme.pangea.onGoldFixed,
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(
            L10n.of(context).completeActivityButton,
            style: TextStyle(fontSize: isColumnMode ? 16.0 : 12.0),
          ),
        ],
      ),
    );
  }
}
