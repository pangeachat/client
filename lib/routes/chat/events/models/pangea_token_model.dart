import 'package:collection/collection.dart';

import 'package:fluffychat/features/analytics/construct_form.dart';
import 'package:fluffychat/features/analytics/construct_identifier.dart';
import 'package:fluffychat/features/analytics/construct_type_enum.dart';
import 'package:fluffychat/features/analytics/construct_use_type_enum.dart';
import 'package:fluffychat/features/analytics/constructs_model.dart';
import 'package:fluffychat/pangea/morphs/morph_features_enum.dart';
import 'package:fluffychat/routes/chat/events/models/pangea_token_text_model.dart';
import 'package:fluffychat/routes/chat/toolbar/practice_exercises/practice_exercise_type_enum.dart';
import '../../../../pangea/common/constants/model_keys.dart';
import '../../../../pangea/lemmas/lemma.dart';

class PangeaToken {
  PangeaTokenText text;

  //TODO - make this a string and move save_vocab to this class
  // clients have been able to handle null lemmas for 12 months so this is safe
  Lemma lemma;

  /// [pos] ex "VERB" - part of speech of the token
  /// https://universaldependencies.org/u/pos/
  String pos;

  /// [_morph] ex {} - morphological features of the token
  /// https://universaldependencies.org/u/feat/
  final Map<MorphFeaturesEnum, String> _morph;

  PangeaToken({
    required this.text,
    required this.lemma,
    required this.pos,
    required Map<MorphFeaturesEnum, String> morph,
  }) : _morph = morph;

  @override
  bool operator ==(Object other) {
    if (other is PangeaToken) {
      return other.text.content == text.content &&
          other.text.offset == text.offset;
    }
    return false;
  }

  @override
  int get hashCode => text.content.hashCode ^ text.offset.hashCode;

  /// [morph] - morphological features of the token
  /// includes the part of speech if it is not already included
  /// https://universaldependencies.org/u/feat/
  Map<MorphFeaturesEnum, String> get morph {
    if (_morph.keys.contains(MorphFeaturesEnum.Pos)) {
      return _morph;
    }
    final morphWithPos = Map<MorphFeaturesEnum, String>.from(_morph);
    morphWithPos[MorphFeaturesEnum.Pos] = pos;
    return morphWithPos;
  }

  static Lemma _getLemmas(String text, dynamic json) {
    if (json != null) {
      // July 24, 2024 - we're changing from a list to a single lemma and this is for backwards compatibility
      // previously sent tokens have lists of lemmas
      if (json is Iterable) {
        return json
                .map<Lemma>((e) => Lemma.fromJson(e as Map<String, dynamic>))
                .toList()
                .cast<Lemma>()
                .firstOrNull ??
            Lemma(text: text, saveVocab: false, form: text);
      } else {
        return Lemma.fromJson(json);
      }
    } else {
      // earlier still, we didn't have lemmas so this is for really old tokens
      return Lemma(text: text, saveVocab: false, form: text);
    }
  }

  factory PangeaToken.fromJson(Map<String, dynamic> json) {
    final PangeaTokenText text = PangeaTokenText.fromJson(
      json[_textKey] as Map<String, dynamic>,
    );
    final morph = json['morph'] != null
        ? (json['morph'] as Map<String, dynamic>).map(
            (key, value) =>
                MapEntry(MorphFeaturesEnum.fromString(key), value as String),
          )
        : <MorphFeaturesEnum, String>{};
    return PangeaToken(
      text: text,
      lemma: _getLemmas(text.content, json[_lemmaKey]),
      pos: morph[MorphFeaturesEnum.Pos] ?? '',
      morph: morph,
    );
  }

  static const String _textKey = "text";
  static const String _lemmaKey = ModelKey.lemma;

  Map<String, dynamic> toJson() => {
    _textKey: text.toJson(),
    _lemmaKey: [lemma.toJson()],
    'morph': morph.map((key, value) => MapEntry(key.name, value)),
  };

  /// alias for the offset
  int get start => text.offset;

  /// alias for the end of the token ie offset + length
  int get end => text.offset + text.length;

  /// Given a [type] and [metadata], returns a [OneConstructUse] for this lemma
  OneConstructUse toVocabUse(
    ConstructUseTypeEnum type,
    ConstructUseMetaData metadata,
    int xp,
  ) {
    return OneConstructUse(
      useType: type,
      lemma: lemma.text,
      form: text.content,
      constructType: ConstructTypeEnum.vocab,
      metadata: metadata,
      category: pos,
      xp: xp,
    );
  }

  /// Uses of this word and each grammar feature it shows: what a word the
  /// learner produced themselves earns. A word a tool supplied records
  /// [toVocabUse] alone.
  List<OneConstructUse> allUses(
    ConstructUseTypeEnum type,
    ConstructUseMetaData metadata,
    int xp,
  ) {
    final List<OneConstructUse> uses = [];
    if (!lemma.saveVocab) return uses;

    uses.add(toVocabUse(type, metadata, xp));
    for (final morphFeature in morph.keys) {
      uses.add(
        OneConstructUse(
          useType: type,
          lemma: morph[morphFeature]!,
          form: text.content,
          constructType: ConstructTypeEnum.morph,
          metadata: metadata,
          category: morphFeature,
          xp: xp,
        ),
      );
    }

    return uses;
  }

  OneConstructUse clickUse({String? roomId, String? eventId}) =>
      OneConstructUse(
        useType: ConstructUseTypeEnum.click,
        lemma: lemma.text,
        constructType: ConstructTypeEnum.vocab,
        metadata: ConstructUseMetaData(
          roomId: roomId,
          timeStamp: DateTime.now(),
          eventId: eventId,
        ),
        category: pos,
        form: text.content,
        xp: ConstructUseTypeEnum.click.pointValue,
      );

  /// Safely get morph tag for a given feature without regard for case
  String? getMorphTag(MorphFeaturesEnum feature) {
    // if the morph contains the feature, return it
    if (morph.containsKey(feature)) return morph[feature];

    return null;
  }

  ConstructIdentifier? morphIdByFeature(MorphFeaturesEnum feature) {
    final tag = getMorphTag(feature);
    if (tag == null) return null;
    return ConstructIdentifier(
      lemma: tag,
      type: ConstructTypeEnum.morph,
      category: feature.name,
    );
  }

  ConstructIdentifier get vocabConstructID => ConstructIdentifier(
    lemma: lemma.text,
    type: ConstructTypeEnum.vocab,
    category: pos,
  );

  ConstructForm get vocabForm =>
      ConstructForm(form: text.content, cId: vocabConstructID);

  List<ConstructIdentifier> get morphsBasicallyEligibleForPracticeByPriority =>
      MorphFeaturesEnum.values
          .where((f) => morph.containsKey(f) && f.isEligibleForPractice)
          .map(
            (f) => ConstructIdentifier(
              lemma: getMorphTag(f)!,
              type: ConstructTypeEnum.morph,
              category: f.name,
            ),
          )
          .toList();

  bool eligibleForPractice(PracticeExerciseTypeEnum exerciseType) {
    switch (exerciseType) {
      case PracticeExerciseTypeEnum.emoji:
        return lemma.saveVocab && vocabConstructID.isContentWord;
      default:
        return lemma.saveVocab;
    }
  }

  String get uniqueId => "${text.content}::${text.offset}";

  /// Target keys are namespaced PER RENDER CONTEXT, not just per token.
  ///
  /// [PangeaAnyState.layerLinkAndKey] hands out one `LayerLink` + one
  /// `GlobalKey` per id, process-wide, and every rendered token wraps itself in
  /// a `CompositedTransformTarget` + keyed `MouseRegion` with them. So two
  /// surfaces showing the SAME event at the same time must not share a
  /// namespace: one `LayerLink` on two targets throws
  /// "a RenderLeaderLayer was mutated…", and one `GlobalKey` in two places is a
  /// duplicate-key error.
  String baseTargetKey(String eventId) =>
      "message-token-${text.uniqueKey}-$eventId";

  String overlayTargetKey(String eventId) =>
      "message-token-${text.uniqueKey}-$eventId-overlay";

  String practiceModeTargetKey(String eventId) =>
      "message-token-${text.uniqueKey}-$eventId-practice";

  /// The example-message chips on a construct's analytics details page. These
  /// render real chat messages, so without their own namespace they collide
  /// with the same event in the open chat timeline (#6803).
  String analyticsExampleTargetKey(String eventId) =>
      "message-token-${text.uniqueKey}-$eventId-analytics-example";
}
