import 'package:flutter/material.dart';

import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/activity_sessions/activity_plan_model.dart';
import 'package:fluffychat/features/activity_sessions/activity_roles_room_extension.dart';
import 'package:fluffychat/routes/chat/activity_sessions/goal_header_session_xp.dart';
import 'package:fluffychat/routes/chat/choreographer/activity_orchestrator/goal_status_widget.dart';
import 'package:fluffychat/routes/chat/choreographer/activity_orchestrator/orchestrator_room_extension.dart';

/// The goals of the participant whose summary card is up, shown in place of
/// the goal header once the summary lands (#8289). On the viewer's own card
/// the session XP the header showed sits centred above the list (#9696); another player's
/// card shows none.
class ActivitySummaryGoals extends StatelessWidget {
  final Room room;

  /// The plan role of the participant whose card is up.
  final ActivityRole role;
  final String participantId;

  const ActivitySummaryGoals({
    required this.room,
    required this.role,
    required this.participantId,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    final awarded = room.orchestratorAwardedGoals;
    // A discussion's students share one role, so their awards are told apart
    // by seat, not by the role's id.
    final awardKey = room.awardKeyFor(participantId);
    return Column(
      spacing: 8.0,
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Centred like the heading and the picker above it.
        if (participantId == room.client.userID)
          Center(child: GoalHeaderSessionXp(room: room)),
        for (final goal in role.allGoals)
          GoalStatusWidget(
            // Per participant and goal, so picking another participant is
            // never read as this diamond's goal being earned.
            key: ValueKey('summary-goal-$participantId-${goal.id}'),
            goal: goal,
            complete:
                awardKey != null &&
                awarded.isGoalCompletedForRole(
                  awardKey,
                  goal.id,
                  goalSlug: goal.goalSlug,
                ),
            // A goal left part-earned keeps the fill the header showed.
            fill: awardKey == null
                ? 0.0
                : awarded.fillForRole(
                    awardKey,
                    goal.id,
                    goalSlug: goal.goalSlug,
                  ),
          ),
      ],
    );
  }
}
