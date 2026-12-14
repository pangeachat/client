import 'package:flutter/material.dart';

import 'package:fluffychat/pangea/morphs/morph_features_enum.dart';
import 'package:fluffychat/pangea/morphs/morph_icon.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/analytics_practice_session_model.dart';
import 'package:fluffychat/routes/chat/choreographer/igc/replacement_type_enum.dart';
import 'package:fluffychat/routes/chat/toolbar/practice_exercises/message_practice_exercise_request.dart';
import 'package:fluffychat/routes/chat/toolbar/practice_exercises/practice_exercise_type_enum.dart';

/// The grammar start page's icon row, where vocab shows its words' emojis:
/// the icon the grammar pages use for each grammar value the session names,
/// once each (practice-exercises.instructions.md, "Start page"). A
/// correction shows the icon of the grammar area its kind of fix is about,
/// unless a grammar value of that area already shows; a kind with no one
/// area, such as word order, shows none. Offline or while an icon loads, its built-in fallback
/// shows in its place, so the row never jumps.
class PracticeStartGrammarIcons extends StatelessWidget {
  final List<AnalyticsPracticeTarget> points;

  /// Offline, the built-in icons show and no image is requested: a request
  /// would only wait for its failure.
  final bool offline;

  const PracticeStartGrammarIcons({
    required this.points,
    required this.offline,
    super.key,
  });

  static const double _slotSize = 56.0;
  static const Size _iconSize = Size(40.0, 40.0);

  /// Each grammar-name point's feature and value, once each, then the area
  /// of each correction whose area no grammar value already shows.
  static List<(MorphFeaturesEnum, String?)> valuesOf(
    List<AnalyticsPracticeTarget> points,
  ) {
    final values = <(MorphFeaturesEnum, String?)>[];
    for (final point in points) {
      final target = point.target;
      if (target.exerciseType != PracticeExerciseTypeEnum.grammarCategory) {
        continue;
      }
      final feature = target.morphFeature;
      if (feature == null) continue;
      final tag = target.tokens.first.morph[feature];
      if (tag == null || values.contains((feature, tag))) continue;
      values.add((feature, tag));
    }
    final shownAreas = {for (final (feature, _) in values) feature};
    for (final point in points) {
      if (point.target.exerciseType != PracticeExerciseTypeEnum.grammarError) {
        continue;
      }
      final feature = correctionArea(point.grammarErrorInfo);
      if (feature != null && shownAreas.add(feature)) {
        values.add((feature, null));
      }
    }
    return values;
  }

  /// The grammar area of the fix a correction exercise is built on.
  static MorphFeaturesEnum? correctionArea(GrammarErrorRequestInfo? info) {
    if (info == null) return null;
    final steps = info.choreo.choreoSteps;
    if (info.stepIndex < 0 || info.stepIndex >= steps.length) return null;
    return steps[info.stepIndex]
        .acceptedOrIgnoredMatch
        ?.match
        .type
        .morphFeature;
  }

  @override
  Widget build(BuildContext context) {
    final values = valuesOf(points);
    if (values.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 20.0),
      child: ExcludeSemantics(
        child: Wrap(
          alignment: WrapAlignment.center,
          spacing: 12.0,
          runSpacing: 12.0,
          children: [
            for (final (feature, tag) in values)
              SizedBox.square(
                dimension: _slotSize,
                child: Center(
                  child: offline
                      ? Icon(feature.fallbackIcon, size: _iconSize.width)
                      : MorphIcon(
                          feature: feature,
                          tag: tag,
                          size: _iconSize,
                          fallbackWhileLoading: true,
                        ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
