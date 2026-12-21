import 'package:fluffychat/features/activity_sessions/activity_media_enum.dart';
import 'package:fluffychat/features/activity_sessions/activity_plan_model.dart';
import 'package:fluffychat/features/activity_sessions/activity_plan_request.dart';
import 'package:fluffychat/features/quests/models/learning_objective_model.dart';
import 'package:fluffychat/features/quests/models/quest_plan_model.dart';
import 'package:fluffychat/features/quests/repo/quest_repo.dart';
import 'package:fluffychat/routes/settings/settings_learning/language_level_type_enum.dart';

/// The outline of quest `quest-1` with two Can-Dos: `lo-1` lists activity
/// `a1` and `lo-2` lists `b1`, each with three goals.
QuestOutline twoCanDoOutline() {
  ActivityPlanModel plan(String id) => ActivityPlanModel(
    req: ActivityPlanRequest(
      topic: '',
      mode: '',
      objective: '',
      media: MediaEnum.nan,
      cefrLevel: LanguageLevelTypeEnum.a1,
      languageOfInstructions: 'en',
      targetLanguage: 'es',
      numberOfParticipants: 1,
    ),
    title: id,
    learningObjective: '',
    instructions: '',
    vocab: const [],
    activityId: id,
    // A host outside AppConfig's image allowlist, so an activity card renders
    // its no-image fallback instead of reaching for the network.
    imageURL: 'https://images.test.invalid/$id.png',
    roles: {
      'r1': ActivityRole(
        id: 'r1',
        name: 'r1',
        goal: null,
        goals: [
          for (var i = 0; i < 3; i++)
            ActivityRoleGoal(id: '$id-g$i', description: 'g$i'),
        ],
      ),
    },
  );
  LearningObjective lo(String id) => LearningObjective(id: id, objective: id);
  return QuestOutline(
    quest: QuestPlan(
      id: 'quest-1',
      name: '',
      description: '',
      targetLanguage: 'es',
      sequence: [
        QuestObjectiveStep(objective: lo('lo-1'), wasMinted: false),
        QuestObjectiveStep(objective: lo('lo-2'), wasMinted: false),
      ],
    ),
    groups: [
      QuestObjectiveGroup(
        objective: lo('lo-1'),
        activities: [QuestActivity(activityId: 'a1', plan: plan('a1'))],
      ),
      QuestObjectiveGroup(
        objective: lo('lo-2'),
        activities: [QuestActivity(activityId: 'b1', plan: plan('b1'))],
      ),
    ],
  );
}
