import 'package:collection/collection.dart';

import 'package:fluffychat/features/analytics/construct_identifier.dart';
import 'package:fluffychat/features/analytics/construct_type_enum.dart';
import 'package:fluffychat/pangea/morphs/default_grammar_constructs_response.dart';
import 'package:fluffychat/pangea/morphs/grammar_constructs_response.dart';
import 'package:fluffychat/pangea/morphs/parts_of_speech_enum.dart';

class MorphFeaturesAndTags {
  final String _targetLanguage;
  final String _userL1;
  final List<MorphFeatureTags> _features;

  /// The language every tag's example is written in: the language the labels
  /// were built for. The built-in labels are English whatever the learner's
  /// target language, so this is not always that language.
  final String exampleLangCode;

  static final Map<String, Map<String, GrammarFeature>> _featureLookup = {};

  static final Map<String, Map<String, Map<String, GrammarTag>>> _tagLookup =
      {};

  MorphFeaturesAndTags({
    required String targetLanguage,
    required String userL1,
    required List<MorphFeatureTags> features,
    required this.exampleLangCode,
  }) : _targetLanguage = targetLanguage,
       _userL1 = userL1,
       _features = features;

  factory MorphFeaturesAndTags.fromGrammarConstructsResponse({
    required GrammarConstructsResponse response,
    bool applyDisplayFilter = true,
    String? targetLanguage,
    String? userL1,
  }) {
    final List<MorphFeatureTags> sortedFeatures = [];
    for (final feature in response.features) {
      final tags = List<GrammarTag>.from(
        feature.tags,
      ).where((t) => !applyDisplayFilter || t.display).toList();

      tags.sort((a, b) => a.sequencePosition.compareTo(b.sequencePosition));
      sortedFeatures.add(MorphFeatureTags(feature: feature, tags: tags));
    }
    return MorphFeaturesAndTags(
      targetLanguage: targetLanguage ?? response.targetLanguage,
      userL1: userL1 ?? response.userL1,
      features: sortedFeatures,
      exampleLangCode: response.targetLanguage,
    );
  }

  /// Offline fallback. The default bundle is English-targeted, so its
  /// `display` flags only describe English — filtering by them for another L2
  /// hides real grammar (Russian `Case=Ins`). Non-English L2s get the
  /// unfiltered superset until the server bundle loads (#2931).
  factory MorphFeaturesAndTags.defaultFeaturesAndTags({
    required String targetLanguage,
    required String userL1,
  }) => MorphFeaturesAndTags.fromGrammarConstructsResponse(
    response: GrammarConstructsResponse.fromJson(
      defaultGrammarConstructsResponse,
    ),
    applyDisplayFilter: _isEnglish(targetLanguage),
    targetLanguage: targetLanguage,
    userL1: userL1,
  );

  static bool _isEnglish(String languageCode) =>
      languageCode.split(RegExp(r'[-_]')).first.toLowerCase() == 'en';

  String get _langKey => "$_targetLanguage-$_userL1";

  List<MorphFeatureTags> get features => _features;

  static void clearLookupCache() {
    _tagLookup.clear();
    _featureLookup.clear();
  }

  MorphFeatureTags? _getFeature(String feature) => _features.firstWhereOrNull(
    (f) => f.feature.value.toLowerCase() == feature.toLowerCase(),
  );

  GrammarFeature? getFeature(String feature) {
    final lookup = _featureLookup[_langKey]?[feature];
    if (lookup != null) {
      return lookup;
    }

    final match = _getFeature(feature)?.feature;
    if (match == null) {
      return match;
    }

    _featureLookup[_langKey] ??= {};
    _featureLookup[_langKey]![feature] = match;
    return match;
  }

  GrammarTag? getTag(String feature, String tag) {
    final lookup = _tagLookup[_langKey]?[feature]?[tag];
    if (lookup != null) {
      return lookup;
    }

    final match = _getFeature(feature)?.getTag(tag);
    if (match == null) {
      return null;
    }

    _tagLookup[_langKey] ??= {};
    _tagLookup[_langKey]![feature] ??= {};
    _tagLookup[_langKey]![feature]![tag] = match;
    return match;
  }

  /// The display-eligible tags for [feature] — only those whose
  /// (feature, value) actually manifests in the target language
  /// (`display: true`), the same set surfaced in grammar analytics.
  ///
  /// Distinct from `getFeature(feature)?.tags`, which exposes the raw
  /// `GrammarFeature` carrying the full unfiltered UD inventory. Grammar
  /// practice must draw from this filtered set so typological labels that
  /// don't apply to the language (e.g. jussive mood in French) never
  /// surface as answer options.
  List<GrammarTag> getTags(String feature) => _getFeature(feature)?.tags ?? [];

  /// Candidate distractor tag *values* for a morph practice question on
  /// [feature] whose correct answer is [answerTag]. Drawn only from the
  /// display-eligible set ([getTags]), minus the answer (case-insensitive)
  /// and any non-lemma POS category (punctuation/symbol/space/affix/x —
  /// never a real word a learner could produce).
  List<String> distractorTagValues(String feature, String answerTag) =>
      getTags(feature)
          .map((t) => t.value)
          .where(
            (value) =>
                value.toLowerCase() != answerTag.toLowerCase() &&
                PartOfSpeechEnum.isEligibleLemmaTag(value),
          )
          .toList();

  String guessMorphCategory(String morphLemma) {
    final cached = _morphCategoriesCache[morphLemma];
    if (cached != null) return cached;

    final guess =
        _features
            .firstWhereOrNull((f) => f.tags.any((t) => t.value == morphLemma))
            ?.feature
            .value ??
        "Other";

    _morphCategoriesCache[morphLemma] = guess;
    return guess;
  }

  static final Map<String, String> _morphCategoriesCache = {};
}

class MorphFeatureTags {
  final GrammarFeature feature;
  final List<GrammarTag> tags;

  MorphFeatureTags({required this.feature, required this.tags});

  GrammarTag? getTag(String tag) =>
      tags.firstWhereOrNull((t) => t.value.toLowerCase() == tag.toLowerCase());

  /// This feature's tags as construct ids, in display order — the analytics
  /// row's chips, and the ids the row's roving focus group is keyed by.
  List<ConstructIdentifier> get constructIds => [
    for (final tag in tags)
      ConstructIdentifier(
        lemma: tag.value,
        type: ConstructTypeEnum.morph,
        category: feature.value,
      ),
  ];
}
