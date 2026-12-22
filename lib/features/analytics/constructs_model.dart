import 'dart:developer';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'package:fluffychat/config/pangea_colors.dart';
import 'package:fluffychat/features/analytics/construct_identifier.dart';
import 'package:fluffychat/features/analytics/construct_use_type_enum.dart';
import 'package:fluffychat/features/analytics/goal_record.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/pangea/morphs/grammar_constructs_provider.dart';
import 'package:fluffychat/pangea/morphs/morph_features_enum.dart';
import 'construct_type_enum.dart';

class ConstructAnalyticsModel {
  List<OneConstructUse> uses;

  /// Apart from [uses], whose every reader counts words.
  final List<GoalRecord> goalRecords;

  ConstructAnalyticsModel({this.uses = const [], this.goalRecords = const []});

  static const _usesKey = "uses";

  factory ConstructAnalyticsModel.fromJson(Map<String, dynamic> json) {
    final List<OneConstructUse> uses = [];
    final List<GoalRecord> goalRecords = [];

    if (json[_usesKey] is List) {
      // This is the new format
      for (final useJson in json[_usesKey]) {
        final isGoalRecord = GoalRecord.isRecord(useJson);
        // grammar construct uses are deprecated so but some are saved
        // here we're filtering from data
        if (!isGoalRecord &&
            ["grammar", "g"].contains(useJson['constructType'])) {
          continue;
        } else {
          try {
            isGoalRecord
                ? goalRecords.add(GoalRecord.fromJson(useJson))
                : uses.add(OneConstructUse.fromJson(useJson));
          } catch (err, s) {
            ErrorHandler.logError(e: err, s: s, data: {"useJson": useJson});
            continue;
          }
        }
      }
    } else {
      debugger(when: kDebugMode);
      ErrorHandler.logError(
        e: Exception("Analytics room with non-list uses"),
        data: {"usesKey": _usesKey},
      );
    }

    return ConstructAnalyticsModel(uses: uses, goalRecords: goalRecords);
  }

  Map<String, dynamic> toJson() {
    return {
      _usesKey: [...uses, ...goalRecords].map((use) => use.toJson()).toList(),
    };
  }
}

class OneConstructUse {
  String lemma;

  // practice exercises do not currently include form in the target_construct info
  // for that, this is nullable
  String? form;

  /// For vocab constructs, this is the POS. For morph
  /// constructs, this is the morphological category.
  late String _category;

  ConstructTypeEnum constructType;
  ConstructUseTypeEnum useType;

  /// Used to unqiuely identify the construct use. Useful in the case
  /// that a users makes the same type of mistake multiple times in a
  /// message, and those uses need to be disinguished.
  String? id;
  ConstructUseMetaData metadata;

  int xp;

  /// How many occurrences this row stands for.
  ///
  /// One for every use type except [ConstructUseTypeEnum.hrd], which is
  /// bucketed: exposure fires far more often than anything else on this list
  /// and nothing prunes the store, so a window's worth of hearings is written
  /// as ONE row carrying its count. Read the count; never infer it from the
  /// number of rows.
  ///
  /// Defaults to 1 rather than being required, so the ~40 existing call sites
  /// that mint one use per event keep meaning exactly what they meant.
  final int count;

  /// How long the audio ran, on an [ConstructUseTypeEnum.aud] row only.
  final int? durMs;

  OneConstructUse({
    required this.useType,
    required this.lemma,
    required this.constructType,
    required this.metadata,
    required category,
    required this.form,
    required this.xp,
    this.id,
    this.count = 1,
    this.durMs,
  }) {
    if (category is MorphFeaturesEnum) {
      _category = category.name;
    } else {
      _category = category ?? "other";
    }
  }

  String? get chatId => metadata.roomId;
  String get msgId => metadata.eventId!;
  DateTime get timeStamp => metadata.timeStamp;

  factory OneConstructUse.fromJson(Map<String, dynamic> json) {
    debugger(when: kDebugMode && json['constructType'] == null);

    final useType = ConstructUseTypeEnum.fromString(json['useType']);

    // An audio row's type is a marker, not a type; see [toJson].
    final constructType =
        json['constructType'] != null && useType != ConstructUseTypeEnum.aud
        ? ConstructTypeEnum.fromString(json['constructType'])
        : ConstructTypeEnum.vocab;

    return OneConstructUse(
      useType: useType,
      lemma: json['lemma'],
      form: json['form'],
      category: getCategory(json, constructType),
      constructType: constructType,
      id: json['id'],
      metadata: ConstructUseMetaData(
        eventId: json['msgId'],
        roomId: json['chatId'],
        timeStamp: DateTime.parse(json['timeStamp']),
        sessionId: json['sessionId'] is String ? json['sessionId'] : null,
      ),
      xp: json['xp'] ?? useType.unrecordedXP,
      // Absent on every row written before bucketing existed, and on every row
      // an older client wrote, so a missing count is one occurrence.
      count: json['count'] as int? ?? 1,
      durMs: json['durMs'] is int ? json['durMs'] : null,
    );
  }

  Map<String, dynamic> toJson() => {
    'useType': useType.name,
    'chatId': metadata.roomId,
    // Serialize as an absolute UTC instant (…Z), NOT naive local. The server's
    // analytics ts_parsed treats a zoneless stamp as UTC, so a naive local
    // stamp shifted every non-UTC user's analytics by their offset and broke
    // engagement-span corroboration. Mirrors every dosage emitter's .toUtc().
    'timeStamp': metadata.timeStamp.toUtc().toIso8601String(),
    'form': form,
    'msgId': metadata.eventId,
    'lemma': lemma,
    // [ConstructAnalyticsModel.fromJson] drops the deprecated `g` before
    // parsing, in every app ever shipped, so an audio row reaches no figure on
    // any of them. A local batch is read past that drop, so it can still upload.
    'constructType': useType == ConstructUseTypeEnum.aud
        ? 'g'
        : constructType.string,
    'categories': category,
    'id': id,
    'xp': xp,
    // Omitted when it is 1, which is every use except a bucketed one. This key
    // would otherwise be dead weight on every row the app has ever written,
    // and these events are chunked against a hard Matrix size limit. Absent
    // reads back as 1.
    if (count != 1) 'count': count,
    // Only a practice session's uses carry one. Older apps ignore the key.
    if (metadata.sessionId != null) 'sessionId': metadata.sessionId,
    if (durMs != null) 'durMs': durMs,
  };

  OneConstructUse copyWith({
    String? lemma,
    String? form,
    String? category,
    ConstructTypeEnum? constructType,
    ConstructUseTypeEnum? useType,
    String? id,
    ConstructUseMetaData? metadata,
    int? xp,
    int? count,
    int? durMs,
  }) {
    return OneConstructUse(
      lemma: lemma ?? this.lemma,
      form: form ?? this.form,
      category: category ?? this.category,
      constructType: constructType ?? this.constructType,
      useType: useType ?? this.useType,
      id: id ?? this.id,
      metadata: metadata ?? this.metadata,
      xp: xp ?? this.xp,
      count: count ?? this.count,
      durMs: durMs ?? this.durMs,
    );
  }

  String get category {
    if (_category.isEmpty) return "other";
    return _category.toLowerCase();
  }

  static String getCategory(
    Map<String, dynamic> json,
    ConstructTypeEnum constructType,
  ) {
    final categoryEntry = json['cat'] ?? json['categories'];
    if (categoryEntry is String) {
      return categoryEntry;
    }

    if (constructType == ConstructTypeEnum.vocab) {
      final category = categoryEntry is List ? categoryEntry.firstOrNull : null;
      return category ?? "Other";
    }

    final lemma = json["lemma"];
    final morphs = GrammarConstructsProvider.getFeaturesAndTags();

    if (categoryEntry is List && categoryEntry.isNotEmpty) {
      return categoryEntry.first;
    }

    return morphs.guessMorphCategory(lemma);
  }

  Color pointValueColor(BuildContext context) {
    if (xp == 0) return Theme.of(context).colorScheme.primary;
    return xp > 0
        ? Theme.of(context).pangea.gold
        : Theme.of(context).colorScheme.error;
  }

  ConstructIdentifier get identifier => ConstructIdentifier(
    lemma: lemma,
    type: constructType,
    category: category,
  );
}

class ConstructUseMetaData {
  final String? eventId;
  final String? roomId;
  final DateTime timeStamp;

  /// The practice session this use came from; null outside practice and on
  /// every use an older app wrote.
  final String? sessionId;

  ConstructUseMetaData({
    required this.roomId,
    required this.timeStamp,
    this.eventId,
    this.sessionId,
  });
}
