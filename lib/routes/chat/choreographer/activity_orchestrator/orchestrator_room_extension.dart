import 'package:collection/collection.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/activity_sessions/activity_plan_model.dart';
import 'package:fluffychat/features/activity_sessions/activity_roles_room_extension.dart';
import 'package:fluffychat/features/activity_sessions/activity_room_extension.dart';
import 'package:fluffychat/features/analytics/goal_record.dart';
import 'package:fluffychat/features/bot/utils/bot_name.dart';
import 'package:fluffychat/routes/chat/choreographer/activity_orchestrator/orchestrator_awarded_goals.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';

extension OrchestratorRoomExtension on Room {
  OrchestratorAwardedGoals get orchestratorAwardedGoals {
    final state = getState(PangeaEventTypes.orchestratorAwardedGoals);
    if (state == null) return const OrchestratorAwardedGoals();
    try {
      return OrchestratorAwardedGoals.fromJson(state.content);
    } catch (_) {
      return const OrchestratorAwardedGoals();
    }
  }

  /// When the orchestrator last awarded a goal here: the time of the awards'
  /// state event, which it rewrites with each award. Null with none.
  DateTime? get orchestratorAwardedGoalsAt =>
      switch (getState(PangeaEventTypes.orchestratorAwardedGoals)) {
        final Event awards => awards.originServerTs,
        _ => null,
      };

  /// Whether the orchestrator has awarded the learner [goalId] in this room.
  /// Read under [ActivityRolesRoomExtension.ownAwardKey], so a discussion's
  /// per-seat awards count like a roleplay's per-role ones.
  bool _isOwnGoalAwarded(
    OrchestratorAwardedGoals awarded,
    String goalId, {
    String? goalSlug,
  }) {
    final key = ownAwardKey;
    if (key == null) return false;
    return awarded.isGoalCompletedForRole(key, goalId, goalSlug: goalSlug);
  }

  ActivityRoleGoal? get currentGoal {
    final goals = ownRole?.allGoals;
    if (goals == null || goals.isEmpty) return null;

    final awarded = orchestratorAwardedGoals;
    return goals.firstWhereOrNull(
      (g) => !_isOwnGoalAwarded(awarded, g.id, goalSlug: g.goalSlug),
    );
  }

  /// The learner's progress toward [goal] while it is not yet earned; null
  /// when none is recorded.
  GoalProgress? ownGoalProgress(ActivityRoleGoal goal) {
    final key = ownAwardKey;
    if (key == null) return null;
    return orchestratorAwardedGoals.progressForRole(
      key,
      goal.id,
      goalSlug: goal.goalSlug,
    );
  }

  bool isOwnGoalCompleted(String id, {String? goalSlug}) {
    if (ownRole == null) return false;
    return _isOwnGoalAwarded(orchestratorAwardedGoals, id, goalSlug: goalSlug);
  }

  bool get hasCompletedOwnGoals {
    final goals = ownRole?.allGoals;
    if (goals == null) return false;
    final awarded = orchestratorAwardedGoals;
    return goals.every(
      (g) => _isOwnGoalAwarded(awarded, g.id, goalSlug: g.goalSlug),
    );
  }

  bool hasCompletedGoalsByRoleId(String roleId) {
    final role = activityPlan?.roles[roleId];
    if (role == null) return false;
    final goals = role.allGoals;
    final awarded = orchestratorAwardedGoals;
    return goals.every(
      (g) => awarded.isGoalCompletedForRole(roleId, g.id, goalSlug: g.goalSlug),
    );
  }

  List<ActivityRoleGoal> get ownCompletedGoals {
    final userId = client.userID;
    return userId == null ? [] : completedGoalsOf(userId);
  }

  /// The goals of [userId]'s role that the orchestrator has awarded them,
  /// read under [ActivityRolesRoomExtension.awardKeyFor] like their own.
  List<ActivityRoleGoal> completedGoalsOf(String userId) {
    final roleId = activityRoles?.role(userId)?.id;
    final goals = roleId == null ? null : activityPlan?.roles[roleId]?.allGoals;
    final key = awardKeyFor(userId);
    if (goals == null || key == null) return [];

    final awarded = orchestratorAwardedGoals;
    return goals
        .where(
          (g) =>
              awarded.isGoalCompletedForRole(key, g.id, goalSlug: g.goalSlug),
        )
        .toList();
  }

  /// What [userId]'s goals here have paid so far (.github#1098): a goal earned
  /// pays [goalXp], and one earned in part pays that part of it, rounded down,
  /// as its diamond shows it ([OrchestratorAwardedGoals.fillForRole]). So a
  /// goal's last tenth is paid only on earning it.
  int goalXpOf(String userId) {
    final roleId = activityRoles?.role(userId)?.id;
    final goals = roleId == null ? null : activityPlan?.roles[roleId]?.allGoals;
    final key = awardKeyFor(userId);
    if (goals == null || key == null) return 0;
    final awarded = orchestratorAwardedGoals;
    return goals.fold(0, (xp, goal) => xp + _goalXpOwed(awarded, key, goal).xp);
  }

  /// What each of the learner's own goals has paid in part, by goal id: only
  /// goals not yet earned, since an earned goal's progress leaves the state.
  /// Whoever celebrates an earned goal reads this beforehand to know what
  /// earning it adds ([goalXpOnEarning]).
  Map<String, int> get ownGoalXpPaidInPart {
    final key = ownAwardKey;
    final goals = ownRole?.allGoals;
    if (key == null || goals == null) return const {};
    final awarded = orchestratorAwardedGoals;
    return {
      for (final goal in goals)
        if (awarded.awardedIdForRole(key, goal.id, goalSlug: goal.goalSlug) ==
            null)
          goal.id: _goalXpOwed(awarded, key, goal).xp,
    };
  }

  /// What earning a goal adds to the session's XP when [paidInPart] of it was
  /// already paid as it filled: the rest of [goalXp].
  int goalXpOnEarning(int paidInPart) =>
      (goalXp - paidInPart).clamp(0, goalXp).toInt();

  /// What [goal] has paid [key] so far, the id its records go under, and how
  /// far along it is when not yet earned.
  ({int xp, String goalId, int? part}) _goalXpOwed(
    OrchestratorAwardedGoals awarded,
    String key,
    ActivityRoleGoal goal,
  ) {
    final slug = goal.goalSlug;
    final awardedId = awarded.awardedIdForRole(key, goal.id, goalSlug: slug);
    if (awardedId != null) return (xp: goalXp, goalId: awardedId, part: null);
    final fill = awarded.fillForRole(key, goal.id, goalSlug: slug);
    return (
      // A fraction like 0.82 is not exact in binary: 150 * 0.82 comes out
      // a hair under 123, and would pay 122.
      xp: (goalXp * fill + 1e-9).floor(),
      goalId:
          slug != null && (awarded.progress[key]?.containsKey(slug) ?? false)
          ? slug
          : goal.id,
      part: awarded.progressForRole(key, goal.id, goalSlug: slug) == null
          ? null
          : GoalRecord.partOf(fill),
    );
  }

  /// A record of what each of the learner's goals here has paid beyond
  /// [paid], what their records already hold by goal id
  /// ([GoalRecord.paidByGoal]), dated [seenAt]: a part payment as a goal fills,
  /// and the rest when it is earned. None in a session that saved no goal XP,
  /// one made before goals were recorded.
  List<GoalRecord> ownGoalRecords({
    required DateTime seenAt,
    Map<String, int> paid = const {},
  }) {
    if (!hasSavedGoalXp) return [];
    final key = ownAwardKey;
    final goals = ownRole?.allGoals;
    if (key == null || goals == null) return [];
    final awarded = orchestratorAwardedGoals;
    final records = <String?, GoalRecord>{};
    for (final goal in goals) {
      final owed = _goalXpOwed(awarded, key, goal);
      final held = {
        goal.id,
        ?goal.goalSlug,
        owed.goalId,
      }.fold(0, (sum, goalId) => sum + (paid[goalId] ?? 0));
      if (owed.xp <= held) continue;
      final record = GoalRecord(
        roomId: id,
        goalId: owed.goalId,
        part: owed.part,
        seenAt: seenAt,
        xp: owed.xp - held,
        activityId: activityId,
        versionId: pinnedActivityVersionId,
        playLevel: hasSavedPlayLevel ? playLevel : null,
        canDoId: savedCanDoId,
      );
      records[record.id] = record;
    }
    return records.values.toList();
  }

  bool get haveAllRolesCompletedAllGoals {
    final roles = activityPlan?.roles;
    final assignedRoles = activityRoles?.roles;
    if (roles == null || assignedRoles == null) return false;

    return roles.values.every((r) {
      final assigned = assignedRoles[r.id];
      if (assigned?.userId == BotName.byEnvironment) return true;
      return hasCompletedGoalsByRoleId(r.id);
    });
  }
}
