import 'package:fluffychat/features/analytics/construct_use_model.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/analytics_practice_constants.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/analytics_practice_session_model.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/construct_practice_extension.dart';
import 'package:fluffychat/routes/chat/toolbar/practice_exercises/practice_exercise_type_enum.dart';
import 'package:fluffychat/routes/chat/toolbar/practice_exercises/practice_target.dart';

/// Words for the vocab types with no 24-hour pause, emoji choice and speaking,
/// so a session with only those on can still fill (Will, 2026-12-30).
class VocabExtraTargetGenerator {
  /// The best ranked words for [exerciseType] that have an example message and
  /// that [canTake] allows.
  static List<AnalyticsPracticeTarget> get(
    List<ConstructUses> constructs,
    PracticeExerciseTypeEnum exerciseType, {
    bool Function(ConstructUses construct)? canTake,
  }) {
    final seenLemmas = <String>{};
    final targets = <AnalyticsPracticeTarget>[];
    for (final construct in constructs.practiceSort(exerciseType)) {
      if (targets.length >= AnalyticsPracticeConstants.targetsPerType) {
        break;
      }
      if (seenLemmas.contains(construct.lemma)) continue;
      if (!construct.exampleUses.any(
        (u) => u.metadata.eventId != null && u.metadata.roomId != null,
      )) {
        continue;
      }
      if (canTake != null && !canTake(construct)) continue;
      seenLemmas.add(construct.lemma);
      targets.add(
        AnalyticsPracticeTarget(
          target: PracticeTarget(
            tokens: [construct.id.asToken],
            exerciseType: exerciseType,
          ),
        ),
      );
    }
    return targets;
  }
}
