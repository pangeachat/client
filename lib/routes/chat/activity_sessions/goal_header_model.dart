import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/activity_sessions/activity_mode.dart';
import 'package:fluffychat/features/activity_sessions/activity_plan_model.dart';
import 'package:fluffychat/features/activity_sessions/activity_roles_room_extension.dart';
import 'package:fluffychat/features/activity_sessions/activity_room_extension.dart';
import 'package:fluffychat/features/activity_sessions/activity_summary_room_extension.dart';
import 'package:fluffychat/features/activity_sessions/bot_activty_role_room_extension.dart';
import 'package:fluffychat/features/activity_sessions/play_level.dart';
import 'package:fluffychat/features/languages/language_model.dart';
import 'package:fluffychat/features/languages/p_language_store.dart';
import 'package:fluffychat/pangea/extensions/pangea_room_extension.dart';
import 'package:fluffychat/routes/chat/activity_sessions/goal_progress_mixin.dart';
import 'package:fluffychat/routes/chat/choreographer/activity_orchestrator/orchestrator_awarded_goals.dart';
import 'package:fluffychat/routes/chat/choreographer/activity_orchestrator/orchestrator_room_extension.dart';

/// What a live session's goal header shows, read once from the room so the
/// three places that draw it — the diamonds in the chat's title row, the
/// current goal under it, and the pull-down list — always agree (#9929).
class GoalHeaderModel with GoalProgressMixin {
  final Room room;

  /// The goal the orchestrator last named as current, when it has named one;
  /// otherwise the first unfinished goal is current.
  final ActivityRoleGoal? activeGoalOverride;

  /// Whether this learner's call for a session played by call has ended
  /// and is being saved ([CallSavingGap]): until the finish lands the header
  /// says so and offers no "I'm done!".
  final bool callSaving;

  GoalHeaderModel(this.room, {this.activeGoalOverride, bool callSaving = false})
    : callSaving = callSaving && room.playLevel == PlayLevel.hard;

  /// A session played by call (Hard): its seats are finished by the bot on
  /// the learner's finish request, so "I'm done" asks for that, and the two
  /// actions that would write seats from here are not offered.
  bool get playedByCall => room.playLevel == PlayLevel.hard;

  List<ActivityRoleGoal> get goals => room.ownRole?.allGoals ?? [];

  bool isGoalCompleted(ActivityRoleGoal goal) =>
      room.isOwnGoalCompleted(goal.id, goalSlug: goal.goalSlug);

  bool get activityComplete => room.isActivityFinished;

  bool get showWaitNotDone =>
      !playedByCall &&
      !activityComplete &&
      room.hasPickedRole &&
      room.hasCompletedRole;

  bool get showEndForMe =>
      !callSaving &&
      !activityComplete &&
      room.hasPickedRole &&
      !room.hasCompletedRole;

  /// Never in a discussion, where each student ends their own seat.
  bool get showEndForAll =>
      !playedByCall &&
      !activityComplete &&
      room.isRoomAdmin &&
      !room.isTwoPersonBotActivity &&
      !(room.activityMode?.endsPerSeat ?? false);

  bool get hasActions =>
      showEndForMe || showEndForAll || showWaitNotDone || callSaving;

  bool get showDoneButtonHint => showEndForMe && room.hasCompletedOwnGoals;

  bool get allComplete => goals.isNotEmpty && room.hasCompletedOwnGoals;

  bool get ownRoleDone => room.hasCompletedRole || activityComplete;

  ActivityRoleGoal? get activeGoal => allComplete
      ? null
      : (activeGoalOverride ?? firstIncompleteGoal(goals, isGoalCompleted));

  /// Progress toward the current goal, for the band's hint (#10084); null for
  /// a goal earned in one step, so its header looks as it always has.
  GoalProgress? get activeGoalProgress {
    final goal = activeGoal;
    if (goal == null) return null;
    final progress = room.ownGoalProgress(goal);
    return progress == null || progress.total <= 1 ? null : progress;
  }

  /// How much of [goal]'s diamond is gold while it is unearned, 0 to 1
  /// (#10084); nothing for a goal earned in one step.
  double fillFor(ActivityRoleGoal goal) {
    final progress = room.ownGoalProgress(goal);
    return progress == null || progress.total <= 1 ? 0.0 : progress.fraction;
  }

  /// Once the summary is on screen it carries the goals itself (#8289). A
  /// role with no goals — a role-less admin, or a legacy plan — still needs
  /// the end-activity buttons; otherwise there is nothing to show.
  bool get visible =>
      room.showActivityChatUI &&
      !room.hasGeneratedActivitySummary &&
      (goals.isNotEmpty || hasActions);

  LanguageModel? get sessionLanguage {
    final targetLanguage = room.activityPlan?.req.targetLanguage;
    return targetLanguage == null
        ? null
        : PLanguageStore.byLangCode(targetLanguage);
  }
}
