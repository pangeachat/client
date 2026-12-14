import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/features/activity_sessions/activity_plan_model.dart';
import 'package:fluffychat/routes/chat/activity_sessions/goal_earning_message.dart';
import 'package:fluffychat/routes/chat/choreographer/activity_orchestrator/orchestrator_awarded_goals.dart';
import 'package:fluffychat/routes/chat/choreographer/activity_orchestrator/orchestrator_output.dart';
import 'package:fluffychat/routes/chat/choreographer/activity_orchestrator/orchestrator_role_goal_completion.dart';

void main() {
  const order = ActivityRoleGoal(
    id: 'g1',
    goalSlug: 'order_dish',
    description: 'Order a dish',
  );

  OrchestratorOutput output(String basedOn, Map<String, List<String>> done) =>
      OrchestratorOutput(
        basedOnEventId: basedOn,
        goalCompletion: done.entries
            .map(
              (e) => OrchestratorRoleGoalCompletion(
                roleId: e.key,
                goalIds: e.value,
              ),
            )
            .toList(),
        suggestions: const [],
      );

  group('goalEarningEventId', () {
    test('the award\'s cited message wins over the latest output', () {
      final awarded = OrchestratorAwardedGoals.fromJson({
        'awards': {
          'guest': ['order_dish'],
        },
        'earners': {
          'guest': {
            'order_dish': {'mxid': '@me:x', 'event_id': r'$earned'},
          },
        },
      });
      expect(
        goalEarningEventId(
          goals: [order],
          awardKey: 'guest',
          awarded: awarded,
          latestOutput: output(r'$later', {
            'guest': ['order_dish'],
          }),
        ),
        r'$earned',
      );
    });

    test('an unresolved citation still names the message', () {
      final awarded = OrchestratorAwardedGoals.fromJson({
        'earners_unresolved': {
          'guest': {
            'g1': {'event_id': r'$earned'},
          },
        },
      });
      expect(
        goalEarningEventId(
          goals: [order],
          awardKey: 'guest',
          awarded: awarded,
          latestOutput: null,
        ),
        r'$earned',
      );
    });

    test('without a citation, the latest output counts only if it names '
        'the goal for the learner\'s role', () {
      const awarded = OrchestratorAwardedGoals();
      expect(
        goalEarningEventId(
          goals: [order],
          awardKey: 'guest',
          awarded: awarded,
          latestOutput: output(r'$judged', {
            'guest': ['order_dish'],
          }),
        ),
        r'$judged',
      );
      // Another role's goal, or no goal, names nothing.
      expect(
        goalEarningEventId(
          goals: [order],
          awardKey: 'guest',
          awarded: awarded,
          latestOutput: output(r'$judged', {
            'host': ['order_dish'],
          }),
        ),
        isNull,
      );
      expect(
        goalEarningEventId(
          goals: [order],
          awardKey: 'guest',
          awarded: awarded,
          latestOutput: output(r'$judged', {}),
        ),
        isNull,
      );
    });

    test('a goal awarded with no citation and no output names nothing', () {
      expect(
        goalEarningEventId(
          goals: [order],
          awardKey: 'guest',
          awarded: const OrchestratorAwardedGoals(),
          latestOutput: null,
        ),
        isNull,
      );
    });
  });
}
