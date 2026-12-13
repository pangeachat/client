import 'package:flutter/material.dart';

import 'package:fluffychat/pangea/morphs/morph_features_enum.dart';
import 'package:fluffychat/pangea/morphs/morph_icon.dart';
import 'package:fluffychat/routes/chat/toolbar/practice_exercises/practice_exercise_type_enum.dart';
import 'package:fluffychat/routes/chat/toolbar/practice_exercises/practice_target.dart';

/// The grammar start page's icon row, where vocab shows its words' emojis:
/// the icon the grammar pages use for each grammar value the session names,
/// once each (practice-exercises.instructions.md, "Start page"). A
/// correction has no single grammar value, so it counts on the page but
/// shows no icon. Offline or while an icon loads, its built-in fallback
/// shows in its place, so the row never jumps.
class PracticeStartGrammarIcons extends StatelessWidget {
  final List<PracticeTarget> points;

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

  /// Each grammar-name point's feature and value, in order, once each.
  static List<(MorphFeaturesEnum, String)> valuesOf(
    List<PracticeTarget> points,
  ) {
    final seen = <(MorphFeaturesEnum, String)>{};
    return [
      for (final point in points)
        if (point.exerciseType == PracticeExerciseTypeEnum.grammarCategory &&
            point.morphFeature != null)
          if (point.tokens.first.morph[point.morphFeature!] case final tag?)
            if (seen.add((point.morphFeature!, tag)))
              (point.morphFeature!, tag),
    ];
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
