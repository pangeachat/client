import 'package:flutter/material.dart';

import 'package:material_symbols_icons/symbols.dart';

import 'package:fluffychat/pangea/morphs/morph_features_enum.dart';
import 'package:fluffychat/pangea/morphs/morph_icon.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/analytics_practice_session_model.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/practice_start_icon_lines.dart';
import 'package:fluffychat/routes/chat/choreographer/igc/replacement_type_enum.dart';
import 'package:fluffychat/routes/chat/toolbar/practice_exercises/message_practice_exercise_request.dart';
import 'package:fluffychat/routes/chat/toolbar/practice_exercises/practice_exercise_type_enum.dart';

/// The grammar start page's icon row, where vocab shows its words' emojis:
/// one icon per exercise, so the row matches the count
/// (practice-exercises.instructions.md, "Start page"). A grammar name shows
/// the icon the grammar pages use for its value; a correction shows the icon
/// of the grammar area its fix is about, or, for a fix with no one area such
/// as word order, the Correction review tile's icon. Offline or
/// while an icon loads, its built-in fallback shows in its place, so the row
/// never jumps.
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

  static const Size _iconSize = Size(40.0, 40.0);

  /// The Correction review tile's icon, for a fix with no one grammar area.
  static const IconData correctionIcon = Symbols.spellcheck;

  /// One icon per point, in order: a grammar name's feature and value, a
  /// correction's area with no value, or a null feature for a correction
  /// with no one area.
  static List<(MorphFeaturesEnum?, String?)> valuesOf(
    List<AnalyticsPracticeTarget> points,
  ) => [
    for (final point in points)
      if (point.target.exerciseType == PracticeExerciseTypeEnum.grammarError)
        (correctionArea(point.grammarErrorInfo), null)
      else if (point.target.morphFeature case final feature?)
        (feature, point.target.tokens.first.morph[feature]),
  ];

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

  Widget _icon(MorphFeaturesEnum? feature, String? tag) => SizedBox.square(
    key: ValueKey((feature, tag)),
    dimension: PracticeStartIconLines.slotSize,
    child: Center(
      child: feature == null
          ? Icon(correctionIcon, size: _iconSize.width)
          : offline
          ? Icon(feature.fallbackIcon, size: _iconSize.width)
          : MorphIcon(
              feature: feature,
              tag: tag,
              size: _iconSize,
              fallbackWhileLoading: true,
            ),
    ),
  );

  @override
  Widget build(BuildContext context) => PracticeStartIconLines(
    slots: [for (final (feature, tag) in valuesOf(points)) _icon(feature, tag)],
  );
}
