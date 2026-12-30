import 'dart:async';

import 'package:flutter/foundation.dart';

import 'package:matrix/matrix_api_lite/utils/logs.dart';

import 'package:fluffychat/features/connection_status/connection_status_controller.dart';
import 'package:fluffychat/features/languages/language_constants.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/pangea/morphs/grammar_constructs_repo.dart';
import 'package:fluffychat/pangea/morphs/grammar_constructs_request.dart';
import 'package:fluffychat/pangea/morphs/grammar_constructs_response.dart';
import 'package:fluffychat/pangea/morphs/grammar_meaning_feedback_repo.dart';
import 'package:fluffychat/pangea/morphs/morph_features_and_tags.dart';
import 'package:fluffychat/widgets/future_loading_dialog.dart';
import 'package:fluffychat/widgets/matrix.dart';

class GrammarConstructsProvider {
  static GrammarConstructsRequest get _request => GrammarConstructsRequest(
    targetLanguage: _targetLanguage,
    userL1: _userL1,
  );

  static String get _targetLanguage =>
      MatrixState.pangeaController.userController.userL2Code ??
      LanguageKeys.defaultLanguage;

  static String get _userL1 =>
      MatrixState.pangeaController.userController.userL1Code ??
      LanguageKeys.defaultLanguage;

  static MorphFeaturesAndTags get defaultFeaturesAndTags =>
      MorphFeaturesAndTags.defaultFeaturesAndTags(
        targetLanguage: _targetLanguage,
        userL1: _userL1,
      );

  static String? getTagTitle({required String feature, required String tag}) =>
      getTag(feature: feature, tag: tag)?.title;

  static GrammarTag? getTag({required String feature, required String tag}) {
    final morphs = getFeaturesAndTags();
    return morphs.getTag(feature, tag);
  }

  static Future<GrammarTag?> fetchTag({
    required String feature,
    required String tag,
  }) async {
    final morphs = await fetchFeaturesAndTags();
    return morphs.getTag(feature, tag);
  }

  static List<GrammarTag> getTags({required String feature}) =>
      getFeaturesAndTags().getTags(feature);

  /// Eligible distractor tag values for a morph practice question on
  /// [feature] with correct answer [answerTag]. Single source of truth for
  /// both practice generators — display-filtered, answer-excluded, and with
  /// non-lemma POS categories removed. See
  /// [MorphFeaturesAndTags.distractorTagValues].
  static List<String> distractorTagValues({
    required String feature,
    required String answerTag,
  }) => getFeaturesAndTags().distractorTagValues(feature, answerTag);

  static Future<List<String>> fetchDistractorTagValues({
    required String feature,
    required String answerTag,
  }) async =>
      (await fetchFeaturesAndTags()).distractorTagValues(feature, answerTag);

  static GrammarFeature? getFeature({required String feature}) {
    final morphs = getFeaturesAndTags();
    return morphs.getFeature(feature);
  }

  /// The last labels fetched for the learner's language pair, whatever their
  /// age, else the built-in English ones. Reads no network. See
  /// grammar-analytics.instructions.md, "Morph feature inventory".
  static MorphFeaturesAndTags getFeaturesAndTags() =>
      _savedFeaturesAndTags() ?? defaultFeaturesAndTags;

  /// The labels saved on this device for the learner's language pair, whatever
  /// their age, or null when this device has never fetched any. Reads no
  /// network.
  static Future<MorphFeaturesAndTags?> savedFeaturesAndTags() async {
    await GrammarConstructsRepo.instance.cacheReady;
    return _savedFeaturesAndTags();
  }

  /// Whether [getFeaturesAndTags] answers with this device's saved labels
  /// right now, so a page that reads them as it builds has nothing to wait
  /// for.
  static bool get savedLabelsReadable =>
      GrammarConstructsRepo.instance.isCacheReady &&
      _savedFeaturesAndTags() != null;

  static MorphFeaturesAndTags? _savedFeaturesAndTags() {
    final response = GrammarConstructsRepo.instance.getSaved(_request);
    if (response == null) return null;
    return MorphFeaturesAndTags.fromGrammarConstructsResponse(
      response: response,
    );
  }

  /// The labels to show now. Labels saved on this device are returned at once,
  /// whatever their age, and a refresh runs behind them when they are more
  /// than a day old, so a surface never waits on the server for labels it
  /// already has (#10363). Only a device with no saved labels for the pair
  /// waits for the fetch, so the built-in English labels do not flash before
  /// the learner's own. See grammar-analytics.instructions.md, "Morph feature
  /// inventory".
  static Future<MorphFeaturesAndTags> fetchFeaturesAndTags() async {
    final saved = await savedFeaturesAndTags();
    if (saved == null) return await _refreshed() ?? defaultFeaturesAndTags;

    unawaited(_refreshBehind());
    return saved;
  }

  /// Today's labels, fetched when the saved ones are more than a day old, or
  /// null when the fetch fails or the app cannot reach Pangea. No fetch is
  /// tried while the app cannot reach Pangea, because it would wait out the
  /// request timeout before failing the same way.
  static Future<MorphFeaturesAndTags?> _refreshed() async {
    if (ConnectionStatusController.instance.cannotReachPangea) return null;
    final result = await GrammarConstructsRepo.instance.get(_request);
    final response = result.asValue?.value;
    if (response == null) return null;
    return MorphFeaturesAndTags.fromGrammarConstructsResponse(
      response: response,
    );
  }

  /// [_refreshed] for a caller that does not wait for it. The repo reports a
  /// failed fetch itself; anything else that goes wrong here is reported, as
  /// no caller is left to hear it.
  static Future<void> _refreshBehind() async {
    try {
      await _refreshed();
    } catch (e, s) {
      ErrorHandler.logError(e: e, s: s, data: _request.toReportData());
    }
  }

  /// Flag a grammar meaning (#6839): send the user's feedback to the
  /// choreographer, whose actionability gate (choreo #2769) judges it
  /// before any regeneration. When edits were applied, the regenerated
  /// titles and descriptions are merged into the cached joined response
  /// by value (canonical-only fields — display, example, sequence — are
  /// untouched). Returns the response so the UI can show the gate's
  /// qualitative reply.
  static Future<GrammarMeaningFeedbackResponse> submitTagFeedback({
    required String feature,
    required String feedback,
  }) async {
    final request = _request;
    final regen = await GrammarMeaningFeedbackRepo.submitFeedback(
      feature: feature,
      targetLanguage: request.targetLanguage,
      userL1: request.userL1,
      feedback: feedback,
    );
    if (!regen.appliedEdits) return regen;

    final constructsResult = await GrammarConstructsRepo.instance.get(request);
    final constructs = constructsResult.result;
    if (constructs == null) {
      Logs().w("Failed to fetch grammar constructs in submitTagFeedback");
      return regen;
    }

    final updatedConstructs = mergeFeedbackIntoConstructs(
      constructs,
      feature,
      regen,
    );
    if (updatedConstructs == null) {
      Logs().w("Feature $feature not found in submitTagFeedback");
      return regen;
    }

    await GrammarConstructsRepo.instance.setCached(request, updatedConstructs);
    return regen;
  }

  /// Merge a regenerated meaning bundle [regen] into the cached joined
  /// [constructs], matching by feature and tag value. Matching is
  /// case-insensitive: the feedback [feature] is the analytics construct
  /// category (a lowercase UD key, e.g. "aspect"), while the cached feature
  /// and tag values are canonical-cased ("Aspect", "Perf"). A case-sensitive
  /// match silently no-ops the merge, leaving the card showing the old copy
  /// even though the reload fires — the bug behind #7676. Canonical-only
  /// fields (display, example, sequence) are untouched. Returns null when the
  /// feature isn't present, so the caller leaves the cache untouched.
  @visibleForTesting
  static GrammarConstructsResponse? mergeFeedbackIntoConstructs(
    GrammarConstructsResponse constructs,
    String feature,
    GrammarMeaningFeedbackResponse regen,
  ) {
    final features = constructs.features;
    final featureIndex = features.indexWhere(
      (f) => f.value.toLowerCase() == feature.toLowerCase(),
    );
    if (featureIndex == -1) return null;

    final currentFeature = features[featureIndex];
    final updatesByValue = {
      for (final v in regen.values) v.value.toLowerCase(): v,
    };
    final updatedTags = currentFeature.tags.map((tag) {
      final update = updatesByValue[tag.value.toLowerCase()];
      if (update == null) return tag;
      return tag.copyWith(title: update.title, description: update.description);
    }).toList();

    final updatedFeatures = List<GrammarFeature>.from(features);
    updatedFeatures[featureIndex] = currentFeature.copyWith(
      title: regen.featureTitle,
      tags: updatedTags,
    );
    return constructs.copyWith(features: updatedFeatures);
  }
}
