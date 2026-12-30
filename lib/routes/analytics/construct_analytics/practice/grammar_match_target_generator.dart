import 'package:fluffychat/features/analytics/construct_form.dart';
import 'package:fluffychat/features/analytics/construct_use_model.dart';
import 'package:fluffychat/pangea/lemmas/lemma.dart';
import 'package:fluffychat/pangea/morphs/grammar_constructs_provider.dart';
import 'package:fluffychat/pangea/morphs/morph_features_enum.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/analytics_practice_constants.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/analytics_practice_session_model.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/construct_practice_extension.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/example_message_util.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/practice_target_lookup.dart';
import 'package:fluffychat/routes/chat/events/models/pangea_token_model.dart';
import 'package:fluffychat/routes/chat/events/models/pangea_token_text_model.dart';
import 'package:fluffychat/routes/chat/toolbar/practice_exercises/practice_exercise_type_enum.dart';
import 'package:fluffychat/routes/chat/toolbar/practice_exercises/practice_target.dart';

class GrammarMatchTargetGenerator {
  static PracticeExerciseTypeEnum exerciseType =
      PracticeExerciseTypeEnum.grammarCategory;

  /// [offline] picks for an offline session: only example messages saved on
  /// this device, and only with grammar labels saved on it. See
  /// practice-exercises.instructions.md, "Offline practice".
  static Future<List<AnalyticsPracticeTarget>> get(
    List<ConstructUses> constructs, {
    bool offline = false,
  }) async {
    // Score and sort by priority (highest first). Uses shared scorer for
    // consistent prioritization with message practice.
    final sortedConstructs = constructs.practiceSort(exerciseType);

    final Set<String> seenForms = {};

    final morphs = offline
        ? await GrammarConstructsProvider.savedFeaturesAndTags()
        : await GrammarConstructsProvider.fetchFeaturesAndTags();
    // Offline without saved labels: the built-in ones are in English, so the
    // session goes without grammar-category exercises.
    if (morphs == null) return [];

    // Build list of features with multiple tags (valid for practice)
    final List<String> validFeatures = morphs.features
        .where((f) => f.tags.length > 1)
        .map((f) => f.feature.value)
        .toList();

    Future<List<AnalyticsPracticeTarget>> targetsOf(
      ConstructUses construct,
    ) async {
      final feature = MorphFeaturesEnum.fromString(construct.category);
      final constructForms = construct.cappedUses
          .where((u) => u.form != null)
          .map((u) => ConstructForm(form: u.form!, cId: construct.id))
          .toSet();

      for (final form in constructForms) {
        // Claimed before the look-up, so two looked up at once never share a
        // form.
        if (!seenForms.add(form.form)) continue;

        final exampleMessage = await ExampleMessageUtil.getExampleMessage(
          construct,
          form: form.form,
          savedOnly: offline,
        );
        if (exampleMessage == null) continue;

        final token = PangeaToken(
          lemma: Lemma(text: form.form, saveVocab: true, form: form.form),
          text: PangeaTokenText.fromString(form.form),
          pos: 'other',
          morph: {feature: form.cId.lemma},
        );

        return [
          AnalyticsPracticeTarget(
            target: PracticeTarget(
              tokens: [token],
              exerciseType: exerciseType,
              morphFeature: feature,
            ),
            exampleMessage: exampleMessage,
          ),
        ];
      }
      return const [];
    }

    return lookUpPracticeTargets(
      sortedConstructs.where((construct) {
        // Only include features that are in the valid list (have multiple tags)
        final feature = MorphFeaturesEnum.fromString(construct.category);
        return feature != MorphFeaturesEnum.Unknown &&
            (validFeatures.isEmpty || validFeatures.contains(feature.name)) &&
            !construct.shouldSkipForRecentPractice(exerciseType);
      }).toList(),
      limit: AnalyticsPracticeConstants.targetsPerType,
      targetsOf: targetsOf,
    );
  }
}
