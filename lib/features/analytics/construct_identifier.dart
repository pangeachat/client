import 'dart:developer';

import 'package:flutter/foundation.dart';

import 'package:async/async.dart';
import 'package:collection/collection.dart';
import 'package:matrix/matrix.dart' hide Result;
import 'package:sentry_flutter/sentry_flutter.dart';

import 'package:fluffychat/features/analytics/analytics_constants.dart';
import 'package:fluffychat/features/analytics/client_analytics_extension.dart';
import 'package:fluffychat/features/analytics/construct_type_enum.dart';
import 'package:fluffychat/features/languages/language_constants.dart';
import 'package:fluffychat/features/navigation/token_fields.dart';
import 'package:fluffychat/pangea/common/models/llm_feedback_model.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/pangea/common/utils/report_data.dart';
import 'package:fluffychat/pangea/lemmas/lemma.dart';
import 'package:fluffychat/pangea/lemmas/lemma_info_repo.dart';
import 'package:fluffychat/pangea/lemmas/lemma_info_request.dart';
import 'package:fluffychat/pangea/lemmas/lemma_info_response.dart';
import 'package:fluffychat/pangea/lemmas/user_lemma_info_extension.dart';
import 'package:fluffychat/pangea/lemmas/user_set_lemma_info.dart';
import 'package:fluffychat/pangea/morphs/morph_features_enum.dart';
import 'package:fluffychat/pangea/morphs/parts_of_speech_enum.dart';
import 'package:fluffychat/routes/chat/events/models/pangea_token_model.dart';
import 'package:fluffychat/routes/chat/events/models/pangea_token_text_model.dart';
import 'package:fluffychat/widgets/matrix.dart';

class ConstructIdentifier {
  final String lemma;
  final ConstructTypeEnum type;
  final String _category;

  ConstructIdentifier({
    required this.lemma,
    required this.type,
    required String category,
  }) : _category = category;

  factory ConstructIdentifier.fromJson(Map<String, dynamic> json) {
    final categoryEntry = json['cat'] ?? json['categories'];
    String? category;
    if (categoryEntry != null) {
      if (categoryEntry is String) {
        category = categoryEntry;
      } else if (categoryEntry is List) {
        category = categoryEntry.first;
      }
    }

    final type = ConstructTypeEnum.values.firstWhereOrNull(
      (e) => e.string == json['type'],
    );

    if (type == null) {
      Sentry.addBreadcrumb(Breadcrumb(message: "type is: ${json['type']}"));
      Sentry.addBreadcrumb(Breadcrumb(data: ReportData.scrub(json)));
      throw Exception("Matching construct type not found");
    }

    try {
      return ConstructIdentifier(
        lemma: json['lemma'] as String,
        type: type,
        category: category ?? "",
      );
    } catch (e, s) {
      debugger(when: kDebugMode);
      ErrorHandler.logError(e: e, s: s, data: json);
      rethrow;
    }
  }

  String get category {
    if (_category.isEmpty) return "other";
    return _category.toLowerCase();
  }

  Map<String, dynamic> toJson() {
    return {'lemma': lemma, 'type': type.string, 'cat': category};
  }

  /// This construct as a `vocab:`/`grammar:` panel-token param —
  /// `<lemma>.<category>`, each field [TokenFields]-encoded. The construct
  /// TYPE is the token type itself, never repeated inside the param. Replaces
  /// the legacy JSON param (still parsed by [fromTokenParam]). See
  /// routing.instructions.md.
  String toTokenParam() => TokenFields.join([
    TokenFields.encode(lemma),
    TokenFields.encode(category),
  ]);

  /// Parse a construct panel-token param (`<lemma>.<category>`). [tokenType]
  /// is the panel type (`vocab` / `grammar`) and supplies the construct type.
  /// Returns null on any parse failure (an empty or hand-edited/malformed
  /// param), so a tampered token can never crash the panel builder.
  static ConstructIdentifier? fromTokenParam(
    ConstructTypeEnum type,
    String param,
  ) {
    try {
      final fields = TokenFields.split(param);
      if (fields.isEmpty || fields.first.isEmpty) return null;
      return ConstructIdentifier(
        lemma: TokenFields.decode(fields.first),
        type: type,
        category: fields.length > 1 ? TokenFields.decode(fields[1]) : '',
      );
    } catch (_) {
      return null;
    }
  }

  /// Strict identity: lemma (case-sensitive), type and normalised category.
  ///
  /// `'other'` is NOT a wildcard here. It used to be — an `'other'` id was
  /// `==` to the same lemma/type with any category — while [hashCode] kept
  /// including [category], which broke the equals/hashCode contract: hashed
  /// collections never reached `==` for differing categories and so already
  /// behaved strictly; only direct comparisons saw the wildcard. Strict `==`
  /// makes both agree (#8441). `'other'` means "unclassifiable" and is
  /// filtered out of every aggregation and display by [isInvalid].
  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;

    return other is ConstructIdentifier &&
        other.lemma == lemma &&
        other.type == type &&
        other.category == category;
  }

  @override
  int get hashCode => Object.hash(lemma, type, category);

  String get string {
    return "$lemma:${type.string}-$category".toLowerCase();
  }

  String get escapedString => "\\$string\\";

  static ConstructIdentifier? fromString(String s) {
    if (s.startsWith('\\') && s.endsWith('\\')) {
      s = s.substring(1, s.length - 1);
    }

    final parts = s.split(':');
    if (parts.length != 2) return null;
    final lemma = parts[0];
    final typeAndCategory = parts[1].split('-');
    if (typeAndCategory.length != 2) return null;
    final typeString = typeAndCategory[0];
    final category = typeAndCategory[1];

    final type = ConstructTypeEnum.values.firstWhereOrNull(
      (e) => e.string == typeString,
    );

    if (type == null) return null;

    return ConstructIdentifier(lemma: lemma, type: type, category: category);
  }

  bool get isContentWord => _partOfSpeech?.isContentWord ?? false;

  PartOfSpeechEnum? get _partOfSpeech {
    if (type != ConstructTypeEnum.vocab) return null;
    final pos = PartOfSpeechEnum.values.firstWhereOrNull(
      (pos) => pos.name.toLowerCase() == category.toLowerCase(),
    );

    if (pos == null && category.toLowerCase() != 'other') {
      ErrorHandler.logError(
        e: "Missing part of speech",
        s: StackTrace.current,
        data: {"construct": toJson()},
      );
    }

    return pos;
  }

  LemmaInfoRequest lemmaInfoRequest(
    Map<String, dynamic> messageInfo, {
    List<LLMFeedbackModel<LemmaInfoResponse>> feedback = const [],
  }) => LemmaInfoRequest(
    partOfSpeech: category,
    lemmaLang:
        MatrixState.pangeaController.userController.userL2?.langCodeShort ??
        LanguageKeys.defaultLanguage,
    userL1:
        MatrixState.pangeaController.userController.userL1?.langCodeShort ??
        LanguageKeys.defaultLanguage,
    lemma: lemma,
    messageInfo: messageInfo,
    feedback: feedback,
  );

  /// The request the word card sends for this word in [lemmaLang]. Unlike
  /// [lemmaInfoRequest] it keeps the full language codes, so a regional code
  /// caches the same meaning under a second key.
  LemmaInfoRequest wordCardLemmaInfoRequest(
    String lemmaLang,
    Map<String, dynamic> messageInfo,
  ) => LemmaInfoRequest(
    partOfSpeech: category,
    lemmaLang: lemmaLang,
    userL1:
        MatrixState.pangeaController.userController.userL1?.langCode ??
        LanguageKeys.defaultLanguage,
    lemma: lemma,
    messageInfo: messageInfo,
  );

  /// [lemmmaLang] if not set, assumed to be userL2
  Future<Result<LemmaInfoResponse>> getLemmaInfo(
    Map<String, dynamic> messageInfo,
  ) => LemmaInfoRepo.instance.get(lemmaInfoRequest(messageInfo));

  /// The meanings this learner already has for this word on this device, read
  /// without fetching: the one saved from meaning practice, and the cached
  /// dictionary meaning under either key it is stored by.
  Set<String> get knownMeanings => {
    ?_userLemmaInfo.meaning,
    for (final info in _cachedLemmaInfos) info.meaning,
  };

  /// The meaning practice shows for this word when it cannot fetch one: the
  /// cached dictionary meaning practice itself would fetch, else the one saved
  /// from meaning practice. Null when this device has neither.
  String? get savedMeaning =>
      _cachedLemmaInfos.firstOrNull?.meaning ?? _userLemmaInfo.meaning;

  /// The emoji shown beside [savedMeaning].
  String? get savedEmoji => dictionaryEmoji ?? userSetEmoji;

  /// The first emoji in this word's dictionary entry cached on this device,
  /// read without fetching; [getLemmaInfo] fetches and caches the entry.
  String? get dictionaryEmoji =>
      _cachedLemmaInfos.firstOrNull?.emoji.firstOrNull;

  /// The dictionary entries cached on this device for this word, read without
  /// fetching. The key practice fetches by comes first, then the word card's.
  Iterable<LemmaInfoResponse> get _cachedLemmaInfos {
    final l2Code = MatrixState.pangeaController.userController.userL2Code;
    return [
      lemmaInfoRequest(const {}),
      if (l2Code != null) wordCardLemmaInfoRequest(l2Code, const {}),
    ].map(LemmaInfoRepo.instance.getCached).nonNulls;
  }

  /// Whether this word's card can open with no network: the dictionary entry
  /// the word card reads is saved on this device.
  bool get wordCardSaved {
    final l2Code = MatrixState.pangeaController.userController.userL2Code;
    if (l2Code == null) return false;
    return LemmaInfoRepo.instance.getCached(
          wordCardLemmaInfoRequest(l2Code, const {}),
        ) !=
        null;
  }

  String? get userSetEmoji => _userLemmaInfo.emojis?.firstOrNull;

  UserSetLemmaInfo get _userLemmaInfo =>
      MatrixState.pangeaController.matrixState.client.ownAnalyticsRoomLocalByL2
          ?.getUserSetLemmaInfo(this) ??
      UserSetLemmaInfo();

  String get storageKey => TupleKey(lemma, type.name, category).toString();

  String get compositeKey => '$lemma|${type.name}'.toLowerCase();

  static ConstructIdentifier fromStorageKey(String key) {
    final parts = key.split('|');
    final lemma = parts[0];
    final typeName = parts[1];
    final category = parts[2];

    final type =
        ConstructTypeEnum.values.firstWhereOrNull((e) => e.name == typeName) ??
        ConstructTypeEnum.vocab;

    return ConstructIdentifier(lemma: lemma, type: type, category: category);
  }

  PangeaToken get asToken => PangeaToken(
    lemma: Lemma(text: lemma, saveVocab: true, form: lemma),
    pos: category,
    text: PangeaTokenText.fromString(lemma),
    morph: {},
  );

  /// Score for a construct that has never been seen (no use history).
  int get unseenPracticeScore =>
      AnalyticsConstants.defaultDaysSinceLastUsed *
      (isContentWord
          ? AnalyticsConstants.contentWordMultiplier
          : AnalyticsConstants.functionWordMultiplier);

  bool get isInvalid =>
      (type == ConstructTypeEnum.morph &&
          MorphFeaturesEnum.fromString(category) ==
              MorphFeaturesEnum.Unknown) ||
      category == 'other' ||
      lemma.isEmpty;
}
