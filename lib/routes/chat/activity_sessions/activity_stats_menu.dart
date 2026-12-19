import 'dart:async';

import 'package:flutter/material.dart';

import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/activity_sessions/activity_call_finisher.dart';
import 'package:fluffychat/features/activity_sessions/activity_plan_model.dart';
import 'package:fluffychat/features/activity_sessions/activity_roles_room_extension.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/config/environment.dart';
import 'package:fluffychat/routes/chat/activity_sessions/activity_dropdown_content.dart';
import 'package:fluffychat/routes/chat/activity_sessions/activity_goal_pull_down.dart';
import 'package:fluffychat/routes/chat/activity_sessions/end_activity_dialog.dart';
import 'package:fluffychat/routes/chat/activity_sessions/goal_header_model.dart';
import 'package:fluffychat/routes/chat/activity_sessions/hard_session_call_bar.dart';
import 'package:fluffychat/routes/chat/calls/call_session.dart' as call_ui;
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
class ActivityStatsMenu extends StatelessWidget {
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
  GoalHeaderModel get _model => GoalHeaderModel(room);

  bool _isGoalCompleted(ActivityRoleGoal goal) => _model.isGoalCompleted(goal);

  /// Finishes only this learner's own role, early if they like. With goals
  /// not yet marked done it asks first: they finished them all (end, and send
  /// the team a claim for the unmarked ones), just end, or cancel
  /// (activity-session.instructions.md, "The goal header"; #9881).
  Future<void> _finishActivityForMe(BuildContext context) async {
    final model = GoalHeaderModel(room);
    final unmarked = model.goals
        .where((g) => !model.isGoalCompleted(g))
        .toList();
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
    final liveCall = model.playedByCall
        ? Matrix.of(context).activeCall.value
        : null;

    final resp = await showFutureLoadingDialog(
      context: context,
      future: model.playedByCall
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
    if (!_model.visible) return const SizedBox.shrink();

    // A call that has ended is being saved: the list no longer offers an
    // active "I'm done!" until the finish lands.
    return CallSavingGap(
      room: room,
      builder: (context, callSaving) => _build(context, callSaving),
    );
  }

  Widget _build(BuildContext context, bool callSaving) {
    return ValueListenableBuilder(
      valueListenable: activeGoalNotifier,
      builder: (context, activeGoal, _) {
        final model = GoalHeaderModel(
          room,
          activeGoalOverride: activeGoal,
          callSaving: callSaving,
        );
        final goals = model.goals;

        return ValueListenableBuilder(
          valueListenable: visibilityNotifier,
          builder: (context, showDropdown, _) => ActivityGoalPullDown(
            open: showDropdown,
            isComplete: model.allComplete,
            onDismiss: () => setShowDropdown(false),
            child: ActivityDropdownContent(
              goals: goals,
              isGoalCompleted: _isGoalCompleted,
              fillFor: model.fillFor,
              activeGoalId: model.activeGoal?.id,
              showEndForAll: model.showEndForAll,
              showEndForMe: model.showEndForMe,
              showWaitNotDone: model.showWaitNotDone,
              hasCompletedOwnGoals: room.hasCompletedOwnGoals,
              haveAllRolesCompletedAllGoals: room.haveAllRolesCompletedAllGoals,
              finishActivityForAll: () => _finishActivityForAll(context),
              finishActivityForMe: () => _finishActivityForMe(context),
              continueActivity: () => _continueActivity(context),
              onReportStar: _onReportStar(context),
            ),
          ),
        );
      },
    );
  }
}
