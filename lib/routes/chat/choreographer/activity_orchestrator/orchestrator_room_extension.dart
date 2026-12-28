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

  /// The learner's progress toward [goal] when it takes several steps to
  /// earn; null when none is recorded.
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

  /// A record of each goal the learner has met here, dated [seenAt]. None in
  /// a session that saved no goal XP, one made before goals were recorded.
  List<GoalRecord> ownGoalRecords({required DateTime seenAt}) {
    if (!hasSavedGoalXp) return [];
    final key = ownAwardKey;
    if (key == null) return [];
    final awarded = orchestratorAwardedGoals;
    return [
      for (final goalId in {
        for (final goal in ownCompletedGoals)
          ?awarded.awardedIdForRole(key, goal.id, goalSlug: goal.goalSlug),
      })
        GoalRecord(
          roomId: id,
          goalId: goalId,
          seenAt: seenAt,
          xp: goalXp,
          activityId: activityId,
          versionId: pinnedActivityVersionId,
          playLevel: hasSavedPlayLevel ? playLevel : null,
          canDoId: savedCanDoId,
        ),
    ];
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
