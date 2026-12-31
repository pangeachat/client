import 'dart:math';

import 'package:flutter/material.dart';

import 'package:uuid/uuid.dart';

import 'package:fluffychat/features/analytics/construct_identifier.dart';
import 'package:fluffychat/features/analytics/construct_type_enum.dart';
import 'package:fluffychat/features/analytics/construct_use_type_enum.dart';
import 'package:fluffychat/features/analytics/constructs_model.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/analytics_practice_constants.dart';
import 'package:fluffychat/routes/chat/events/models/pangea_token_model.dart';
import 'package:fluffychat/routes/chat/toolbar/practice_exercises/message_practice_exercise_request.dart';
import 'package:fluffychat/routes/chat/toolbar/practice_exercises/practice_exercise_type_enum.dart';
import 'package:fluffychat/routes/chat/toolbar/practice_exercises/practice_target.dart';

/// Where an example message came from: the chat, who sent it and when,
/// shown above the example so the learner can place the sentence.
class ExampleMessageSource {
  final String roomId;
  final String eventId;
  final String senderId;
  final DateTime timestamp;

  const ExampleMessageSource({
    required this.roomId,
    required this.eventId,
    required this.senderId,
    required this.timestamp,
  });

  Map<String, dynamic> toJson() => {
    'room_id': roomId,
    'event_id': eventId,
    'sender_id': senderId,
    'timestamp': timestamp.millisecondsSinceEpoch,
  };

  /// Null for a session stored before the source was recorded.
  static ExampleMessageSource? fromJson(Object? json) {
    if (json is! Map<String, dynamic>) return null;
    final roomId = json['room_id'];
    final eventId = json['event_id'];
    final senderId = json['sender_id'];
    final timestamp = json['timestamp'];
    if (roomId is! String ||
        eventId is! String ||
        senderId is! String ||
        timestamp is! int) {
      return null;
    }
    return ExampleMessageSource(
      roomId: roomId,
      eventId: eventId,
      senderId: senderId,
      timestamp: DateTime.fromMillisecondsSinceEpoch(timestamp),
    );
  }
}

class ExampleMessageInfo {
  final List<InlineSpan> exampleMessage;

  /// The message the example was cut from. Null for an example restored from
  /// a session stored before it was recorded.
  final ExampleMessageSource? source;

  /// The message offset of the first character of the spans' text (the
  /// ellipsis markers aside), so a token's offset maps to an index into that
  /// text as `offset - textOffset`. The slice starts at the message start
  /// when nothing was trimmed before the target, whatever the first token's
  /// offset is: a message may open with characters no token covers.
  final int textOffset;

  /// The message's tokens that fall inside the example, with their message
  /// offsets, so each word can open its word card. Empty for an example
  /// stored before they were recorded, which then shows as plain text.
  final List<PangeaToken> tokens;

  /// The message offset of the practised word, which is left without a word
  /// card so the example does not give the answer away. Null when the
  /// example has no single target.
  final int? targetOffset;

  const ExampleMessageInfo({
    required this.exampleMessage,
    this.textOffset = 0,
    this.source,
    this.tokens = const [],
    this.targetOffset,
  });

  Map<String, dynamic> toJson() {
    final segments = <Map<String, dynamic>>[];

    for (final span in exampleMessage) {
      if (span is TextSpan) {
        segments.add({
          'text': span.text ?? '',
          'isBold': span.style?.fontWeight == FontWeight.bold,
        });
      }
    }

    return {
      'segments': segments,
      'text_offset': textOffset,
      'source': source?.toJson(),
      'tokens': tokens.map((t) => t.toJson()).toList(),
      'target_offset': targetOffset,
    };
  }

  factory ExampleMessageInfo.fromJson(Map<String, dynamic> json) {
    final segments = json['segments'] as List<dynamic>? ?? [];

    final spans = <InlineSpan>[];
    for (final segment in segments) {
      final text = segment['text'] as String? ?? '';
      final isBold = segment['isBold'] as bool? ?? false;

      spans.add(
        TextSpan(
          text: text,
          style: isBold ? const TextStyle(fontWeight: FontWeight.bold) : null,
        ),
      );
    }

    return ExampleMessageInfo(
      exampleMessage: spans,
      textOffset: json['text_offset'] as int? ?? 0,
      source: ExampleMessageSource.fromJson(json['source']),
      tokens: [
        for (final token in json['tokens'] as List? ?? const [])
          if (token is Map<String, dynamic>) PangeaToken.fromJson(token),
      ],
      targetOffset: json['target_offset'] as int?,
    );
  }
}

/// An extended example message that includes both formatted display spans and tokens to generate audio analytics practice exercises.
/// eventId/roomId are needed for audio playback.
class AudioExampleMessage {
  /// The words of the part of the message the example shows.
  final List<PangeaToken> tokens;

  /// The words of the whole message. The audio plays all of it, however much
  /// of it the example shows.
  final List<PangeaToken> spokenTokens;
  final String? eventId;
  final String? roomId;
  final ExampleMessageInfo exampleMessage;

  const AudioExampleMessage({
    required this.tokens,
    required this.spokenTokens,
    this.eventId,
    this.roomId,
    required this.exampleMessage,
  });

  Map<String, dynamic> toJson() {
    return {'eventId': eventId, 'roomId': roomId};
  }

  factory AudioExampleMessage.fromJson(Map<String, dynamic> json) {
    return AudioExampleMessage(
      tokens: const [],
      spokenTokens: const [],
      eventId: json['eventId'] as String?,
      roomId: json['roomId'] as String?,
      exampleMessage: const ExampleMessageInfo(exampleMessage: []),
    );
  }
}

class AnalyticsPracticeTarget {
  final PracticeTarget target;
  final GrammarErrorRequestInfo? grammarErrorInfo;
  final ExampleMessageInfo? exampleMessage;
  final AudioExampleMessage? audioExampleMessage;

  AnalyticsPracticeTarget({
    required this.target,
    this.grammarErrorInfo,
    this.exampleMessage,
    this.audioExampleMessage,
  });

  Map<String, dynamic> toJson() => {
    'target': target.toJson(),
    'grammarErrorInfo': grammarErrorInfo?.toJson(),
    'exampleMessage': exampleMessage?.toJson(),
    'audioExampleMessage': audioExampleMessage?.toJson(),
  };

  factory AnalyticsPracticeTarget.fromJson(Map<String, dynamic> json) =>
      AnalyticsPracticeTarget(
        target: PracticeTarget.fromJson(json['target']),
        grammarErrorInfo: json['grammarErrorInfo'] != null
            ? GrammarErrorRequestInfo.fromJson(json['grammarErrorInfo'])
            : null,
        exampleMessage: json['exampleMessage'] != null
            ? ExampleMessageInfo.fromJson(json['exampleMessage'])
            : null,
        audioExampleMessage: json['audioExampleMessage'] != null
            ? AudioExampleMessage.fromJson(json['audioExampleMessage'])
            : null,
      );
}

/// One word a vocab session practices, picked once when its start page opens,
/// with the exercise types that can be made for it. The start page's chips
/// only decide which of those it gets (practice-exercises.instructions.md,
/// "Start page").
class PracticeWord {
  final PangeaToken token;
  final Set<PracticeExerciseTypeEnum> types;

  /// Wrong answers for its meaning exercise, for a word from a Mission plan.
  final List<ConstructIdentifier> distractorCandidates;

  const PracticeWord({
    required this.token,
    required this.types,
    this.distractorCandidates = const [],
  });

  AnalyticsPracticeTarget targetFor(PracticeExerciseTypeEnum exerciseType) =>
      AnalyticsPracticeTarget(
        target: PracticeTarget(
          tokens: [token],
          exerciseType: exerciseType,
          distractorCandidates:
              exerciseType == PracticeExerciseTypeEnum.lemmaMeaning
              ? distractorCandidates
              : const [],
        ),
      );
}

class AnalyticsPracticeSessionModel {
  /// Wall-clock zero, stamped by [markStarted] when the first exercise is on
  /// screen — NOT when the session's targets were picked. Null until then, so
  /// a slow first generation never spends the learner's speed bonus before
  /// they can answer anything (#8966). See
  /// practice-exercises.instructions.md, "A session's life".
  DateTime? startedAt;

  final ConstructTypeEnum type;
  final List<AnalyticsPracticeTarget> practiceTargets;
  final String userL1;
  final String userL2;

  /// The Mission this session is scoped to (#9438), or the room of the finished
  /// activity session it is (#10060); at most one is set.
  final String? missionId;
  final String? activityRoomId;

  /// The scope's name for the panel's header: the Mission's can-do statement or
  /// the activity's title. Null for an unscoped session.
  final String? scopeLabel;

  /// Started while the app could not reach Pangea, so built only from what
  /// this device has. Kept for the whole session. See
  /// practice-exercises.instructions.md, "Offline practice".
  final bool offline;

  /// The exercise types this vocab session practices, and those this device
  /// had words for when it was picked, for the start page's chips; both
  /// empty for grammar. See practice-exercises.instructions.md, "Start page".
  final Set<PracticeExerciseTypeEnum> vocabTypes;
  final Set<PracticeExerciseTypeEnum> availableVocabTypes;

  /// A vocab session's words, in the order picked; empty for grammar.
  final List<PracticeWord> words;

  /// The exercise types this grammar session practices, and those this
  /// device had material for when it was picked, for the start page's
  /// tiles; both empty for vocab.
  final Set<PracticeExerciseTypeEnum> grammarTypes;
  final Set<PracticeExerciseTypeEnum> availableGrammarTypes;

  /// A grammar session's targets per exercise type, each picked once when
  /// its start page opens; empty for vocab. The tiles only decide how the
  /// session's exercises are shared among them.
  final Map<PracticeExerciseTypeEnum, List<AnalyticsPracticeTarget>>
  grammarPools;

  /// How many exercises the learner asked for on the start page, and how many
  /// the types on have words or grammar for, up to
  /// [AnalyticsPracticeConstants.maxGroupSize].
  final int size;
  final int maxSize;

  /// How many exercises the session plans to show: [size], or [maxSize] when
  /// that is fewer.
  int get plannedSize => min(size, maxSize);

  /// Written on every use this session records, so a teacher's view can
  /// group them without guessing from their times.
  final String id;

  AnalyticsPracticeSessionState state;

  AnalyticsPracticeSessionModel({
    String? id,
    this.startedAt,
    required this.type,
    required this.practiceTargets,
    required this.userL1,
    required this.userL2,
    this.missionId,
    this.activityRoomId,
    this.scopeLabel,
    this.offline = false,
    this.vocabTypes = const {},
    this.availableVocabTypes = const {},
    this.words = const [],
    this.grammarTypes = const {},
    this.availableGrammarTypes = const {},
    this.grammarPools = const {},
    this.size = AnalyticsPracticeConstants.practiceGroupSize,
    this.maxSize = AnalyticsPracticeConstants.maxGroupSize,
    AnalyticsPracticeSessionState? state,
  }) : id = id ?? const Uuid().v4(),
       state = state ?? const AnalyticsPracticeSessionState();

  /// A vocab session of [size] exercises over the first of [words] that the
  /// [vocabTypes] suit, with a few spares behind them. It practices the
  /// [vocabTypes] its words can take, or all of those when none of
  /// [vocabTypes] can be (Will, 2026-12-30: whatever is on, the session fills
  /// with words that suit it).
  factory AnalyticsPracticeSessionModel.vocab({
    required List<PracticeWord> words,
    required Set<PracticeExerciseTypeEnum> vocabTypes,
    required String userL1,
    required String userL2,
    int size = AnalyticsPracticeConstants.practiceGroupSize,
    String? missionId,
    String? activityRoomId,
    String? scopeLabel,
    bool offline = false,
  }) {
    final available = {for (final word in words) ...word.types};
    var practiced = vocabTypes.intersection(available);
    if (practiced.isEmpty) practiced = available;
    final suited = [
      for (final word in words)
        if (word.types.any(practiced.contains)) word,
    ];
    return AnalyticsPracticeSessionModel(
      type: ConstructTypeEnum.vocab,
      practiceTargets: dealVocabTypes(
        suited.take(AnalyticsPracticeConstants.maxAttempts(size)).toList(),
        practiced,
      ),
      userL1: userL1,
      userL2: userL2,
      missionId: missionId,
      activityRoomId: activityRoomId,
      scopeLabel: scopeLabel,
      offline: offline,
      vocabTypes: practiced,
      availableVocabTypes: available,
      words: words,
      size: size,
      maxSize: min(AnalyticsPracticeConstants.maxGroupSize, suited.length),
    );
  }

  /// The same words dealt for other start page chips or another size.
  AnalyticsPracticeSessionModel withVocabTypes(
    Set<PracticeExerciseTypeEnum> vocabTypes, {
    int? size,
  }) => AnalyticsPracticeSessionModel.vocab(
    words: words,
    vocabTypes: vocabTypes,
    userL1: userL1,
    userL2: userL2,
    size: size ?? this.size,
    missionId: missionId,
    activityRoomId: activityRoomId,
    scopeLabel: scopeLabel,
    offline: offline,
  );

  /// The same session with [size] exercises.
  AnalyticsPracticeSessionModel withSize(int size) =>
      type == ConstructTypeEnum.vocab
      ? withVocabTypes(vocabTypes, size: size)
      : withGrammarTypes(grammarTypes, size: size);

  /// Listening first on a tie, then speaking, so the two take turns; then
  /// emoji choice, which a word can only have once.
  static const List<PracticeExerciseTypeEnum> _dealOrder = [
    PracticeExerciseTypeEnum.lemmaAudio,
    PracticeExerciseTypeEnum.readAloud,
    PracticeExerciseTypeEnum.lemmaEmoji,
    PracticeExerciseTypeEnum.lemmaMeaning,
  ];

  /// One exercise per word: each gets the type among [vocabTypes] it can take
  /// that has been dealt least so far. An even share keeps speaking in every
  /// session that has it on without an item that needs a microphone and the
  /// network dominating it (practice-targets.instructions.md, "Which words come
  /// first").
  @visibleForTesting
  static List<AnalyticsPracticeTarget> dealVocabTypes(
    List<PracticeWord> words,
    Set<PracticeExerciseTypeEnum> vocabTypes,
  ) {
    final dealt = <PracticeExerciseTypeEnum, int>{};
    final targets = <AnalyticsPracticeTarget>[];
    for (final word in words) {
      PracticeExerciseTypeEnum? pick;
      for (final exerciseType in _dealOrder) {
        if (!vocabTypes.contains(exerciseType) ||
            !word.types.contains(exerciseType)) {
          continue;
        }
        if (pick == null || (dealt[exerciseType] ?? 0) < (dealt[pick] ?? 0)) {
          pick = exerciseType;
        }
      }
      if (pick == null) continue;
      dealt[pick] = (dealt[pick] ?? 0) + 1;
      targets.add(word.targetFor(pick));
    }
    return targets;
  }

  /// A grammar session over [pools], one list of targets per exercise type.
  /// It practices the [types] that have targets, or every type that has
  /// some when none of [types] does, sharing its exercises evenly among them
  /// (practice-exercises.instructions.md, "Start page").
  factory AnalyticsPracticeSessionModel.grammar({
    required Map<PracticeExerciseTypeEnum, List<AnalyticsPracticeTarget>> pools,
    required Set<PracticeExerciseTypeEnum> types,
    required String userL1,
    required String userL2,
    int size = AnalyticsPracticeConstants.practiceGroupSize,
    bool offline = false,
  }) {
    final available = {
      for (final entry in pools.entries)
        if (entry.value.isNotEmpty) entry.key,
    };
    var practiced = types.intersection(available);
    if (practiced.isEmpty) practiced = available;
    return AnalyticsPracticeSessionModel(
      type: ConstructTypeEnum.morph,
      practiceTargets: dealGrammar(
        pools,
        practiced,
        total: AnalyticsPracticeConstants.maxAttempts(size),
      ),
      userL1: userL1,
      userL2: userL2,
      offline: offline,
      grammarTypes: practiced,
      availableGrammarTypes: available,
      grammarPools: pools,
      size: size,
      maxSize: min(
        AnalyticsPracticeConstants.maxGroupSize,
        practiced.fold(0, (sum, type) => sum + pools[type]!.length),
      ),
    );
  }

  /// The same grammar targets shared for other start page tiles or another
  /// size.
  AnalyticsPracticeSessionModel withGrammarTypes(
    Set<PracticeExerciseTypeEnum> types, {
    int? size,
  }) => AnalyticsPracticeSessionModel.grammar(
    pools: grammarPools,
    types: types,
    size: size ?? this.size,
    userL1: userL1,
    userL2: userL2,
    offline: offline,
  );

  /// Corrections first on a tie: they are the learner's own mistakes.
  static const List<PracticeExerciseTypeEnum> _grammarDealOrder = [
    PracticeExerciseTypeEnum.grammarError,
    PracticeExerciseTypeEnum.grammarCategory,
  ];

  /// The [types]' pools take turns, one target each, up to [total]; a pool
  /// that runs out leaves its turns to the others, so the planned exercises
  /// and the spares behind them are shared as evenly as the pools allow.
  @visibleForTesting
  static List<AnalyticsPracticeTarget> dealGrammar(
    Map<PracticeExerciseTypeEnum, List<AnalyticsPracticeTarget>> pools,
    Set<PracticeExerciseTypeEnum> types, {
    required int total,
  }) {
    final dealt = <AnalyticsPracticeTarget>[];
    final order = [
      for (final type in _grammarDealOrder)
        if (types.contains(type)) pools[type] ?? const [],
    ];
    for (var i = 0; dealt.length < total; i++) {
      if (order.every((pool) => i >= pool.length)) break;
      for (final pool in order) {
        if (i < pool.length && dealt.length < total) dealt.add(pool[i]);
      }
    }
    return dealt;
  }

  // Maximum activities to attempt (including skips)
  int get _maxAttempts =>
      min(AnalyticsPracticeConstants.maxAttempts(size), practiceTargets.length);

  int get _completionGoal => min(plannedSize, practiceTargets.length);

  /// How many exercises are still to be answered, the one on screen included.
  int get exercisesLeft => _completionGoal - state.currentIndex;

  // Total attempted so far (completed + skipped)
  int get _totalAttempted => state.currentIndex + state.skippedActivities;

  bool get isComplete {
    final complete =
        state.finished ||
        state.currentIndex >= _completionGoal ||
        _totalAttempted >= _maxAttempts;
    return complete;
  }

  /// No exercise has been done or even shown. One the learner was shown and
  /// skipped did load.
  bool get nothingShown => state.currentIndex == 0 && startedAt == null;

  /// Every exercise was used up and none was shown: nothing loaded, which is
  /// not a session the learner finished.
  bool get loadFailed => isComplete && nothingShown;

  /// The distinct words (vocab) or grammar points among the exercises the
  /// session plans to show, which the start page counts. A spare standing in
  /// for a failed or skipped exercise can change them a little.
  List<PracticeTarget> get plannedPoints => [
    for (final planned in plannedTargets) planned.target,
  ];

  /// The exercises behind [plannedPoints], one per point.
  List<AnalyticsPracticeTarget> get plannedTargets {
    final seen = <Object>{};
    return [
      for (final planned in practiceTargets.take(_completionGoal))
        if (seen.add(
          type == ConstructTypeEnum.vocab
              ? planned.target.tokens.first.vocabConstructID
              : planned.target,
        ))
          planned,
    ];
  }

  /// The most XP the planned exercises can pay: every answer right, and both
  /// finishing bonuses. A listening or speaking item pays per word of a
  /// sentence that is not known yet, so it counts the most words one can have.
  int get maxXp =>
      plannedTargets.fold(0, (sum, planned) => sum + _maxXpOf(planned.target));

  static int _maxXpOf(PracticeTarget target) {
    final correct = target.exerciseType.correctUse.pointValue;
    final (answers, otherWordsXp, otherWords) = switch (target.exerciseType) {
      PracticeExerciseTypeEnum.lemmaAudio => (
        1 + AnalyticsPracticeConstants.listeningMaxOtherAnswers,
        0,
        0,
      ),
      PracticeExerciseTypeEnum.readAloud => (
        1,
        ConstructUseTypeEnum.pvm.pointValue,
        AnalyticsPracticeConstants.readAloudMaxWords - 1,
      ),
      _ => (target.tokens.length, 0, 0),
    };
    return answers * correct +
        otherWords * otherWordsXp +
        2 * (answers + otherWords) * ConstructUseTypeEnum.bonus.pointValue;
  }

  double get progress {
    final possibleCompletions =
        (state.currentIndex + _maxAttempts - _totalAttempted).clamp(
          0,
          _completionGoal,
        );
    return possibleCompletions > 0
        ? (state.currentIndex / possibleCompletions).clamp(0.0, 1.0)
        : 0.0;
  }

  List<MessagePracticeExerciseRequest> get exerciseRequests {
    return practiceTargets.map((target) {
      return MessagePracticeExerciseRequest(
        userL1: userL1,
        userL2: userL2,
        exerciseQualityFeedback: null,
        target: target.target,
        grammarErrorInfo: target.grammarErrorInfo,
        exampleMessage: target.exampleMessage,
        audioExampleMessage: target.audioExampleMessage,
        offline: offline,
      );
    }).toList();
  }

  /// Returns congratulations message based on performance
  String getCompletionMessage(BuildContext context) {
    final bool perfectAccuracy = state.accuracy == 100;
    final bool noHintsUsed = state.hintUses.isEmpty;
    // Speaking and emoji choice have no hint to go without.
    final bool hintsAvailable = plannedTargets.any(
      (planned) => switch (planned.target.exerciseType) {
        PracticeExerciseTypeEnum.readAloud ||
        PracticeExerciseTypeEnum.lemmaEmoji => false,
        _ => true,
      },
    );

    //check how many conditions for bonuses the user met and return message accordingly
    final conditionsMet = [
      perfectAccuracy,
      !hintsAvailable || noHintsUsed,
      earnsTimeBonus,
    ].where((c) => c).length;

    if (conditionsMet == 3) {
      return L10n.of(context).perfectPractice;
    }
    if (conditionsMet >= 2) {
      return L10n.of(context).greatPractice;
    }
    if (hintsAvailable && noHintsUsed) {
      return L10n.of(context).usedNoHints;
    }
    return L10n.of(context).youveCompletedPractice;
  }

  /// Start the clock, once. Idempotent because every exercise after the first
  /// arrives through the same path.
  void markStarted() => startedAt ??= DateTime.now();

  void setElapsedSeconds(int seconds) =>
      state = state.copyWith(elapsedSeconds: seconds);

  /// Time a read-aloud item was on screen. It stays on the displayed clock but
  /// is taken off the speed bonus, because rushing a read defeats the point
  /// (speaking-practice.instructions.md, "What counts").
  void addReadAloudSeconds(int seconds) => state = state.copyWith(
    readAloudSeconds: state.readAloudSeconds + seconds,
  );

  /// Ends the session and fixes its bonus uses, so the ones recorded are the
  /// ones the completion view measures.
  void finishSession() => state = state.copyWith(
    finished: true,
    bonusUses: state.earnedBonusUses(timeBonus: earnsTimeBonus),
  );

  /// The longest the session's clock can run and still earn the speed bonus.
  int get secondsForBonus =>
      plannedSize * AnalyticsPracticeConstants.bonusSecondsPerExercise;

  bool get earnsTimeBonus => state.bonusClockSeconds <= secondsForBonus;

  void completeExercise() =>
      state = state.copyWith(currentIndex: state.currentIndex + 1);

  void incrementSkippedActivities() =>
      state = state.copyWith(skippedActivities: state.skippedActivities + 1);

  void submitAnswer(List<OneConstructUse> uses) =>
      state = state.copyWith(completedUses: [...state.completedUses, ...uses]);

  bool get isScoped => missionId != null || activityRoomId != null;

  /// [uses] carrying this session's [id], and the room of the activity session
  /// it practises, which their XP and their bonuses' then count toward.
  List<OneConstructUse> ownUses(List<OneConstructUse> uses) => [
    for (final use in uses)
      use.copyWith(
        metadata: ConstructUseMetaData(
          eventId: use.metadata.eventId,
          roomId: activityRoomId ?? use.metadata.roomId,
          timeStamp: use.metadata.timeStamp,
          sessionId: id,
        ),
      ),
  ];

  void addHint(OneConstructUse use) =>
      state = state.copyWith(hintUses: [...state.hintUses, use]);

  void addMissed(Iterable<OneConstructUse> uses) =>
      state = state.copyWith(missedUses: [...state.missedUses, ...uses]);

  factory AnalyticsPracticeSessionModel.fromJson(Map<String, dynamic> json) {
    return AnalyticsPracticeSessionModel(
      id: json['id'] as String?,
      startedAt: json['startedAt'] != null
          ? DateTime.parse(json['startedAt'] as String)
          : null,
      type: ConstructTypeEnum.values.firstWhere(
        (e) => e.name == json['type'] as String,
        orElse: () => ConstructTypeEnum.vocab,
      ),
      practiceTargets: (json['practiceTargets'] as List<dynamic>)
          .map((e) => AnalyticsPracticeTarget.fromJson(e))
          .whereType<AnalyticsPracticeTarget>()
          .toList(),
      userL1: json['userL1'] as String,
      userL2: json['userL2'] as String,
      missionId: json['missionId'] as String?,
      activityRoomId: json['activityRoomId'] as String?,
      scopeLabel: json['scopeLabel'] as String?,
      offline: json['offline'] as bool? ?? false,
      size:
          json['size'] as int? ?? AnalyticsPracticeConstants.practiceGroupSize,
      maxSize:
          json['maxSize'] as int? ?? AnalyticsPracticeConstants.maxGroupSize,
      state: AnalyticsPracticeSessionState.fromJson(json),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'startedAt': startedAt?.toIso8601String(),
      'type': type.name,
      'practiceTargets': practiceTargets.map((e) => e.toJson()).toList(),
      'userL1': userL1,
      'userL2': userL2,
      if (missionId != null) 'missionId': missionId,
      if (activityRoomId != null) 'activityRoomId': activityRoomId,
      if (scopeLabel != null) 'scopeLabel': scopeLabel,
      'offline': offline,
      'size': size,
      'maxSize': maxSize,
      ...state.toJson(),
    };
  }
}

class AnalyticsPracticeSessionState {
  final List<OneConstructUse> completedUses;
  final int currentIndex;
  final bool finished;

  /// The hints taken, one use each. Kept apart from [completedUses], which are
  /// answers: a hint does not lower [accuracy] or the running tally.
  final List<OneConstructUse> hintUses;

  /// What a perfect read would have earned beyond what the session's reads
  /// did. Recorded nowhere; it only raises what the session could have paid.
  final List<OneConstructUse> missedUses;
  final int elapsedSeconds;
  final int skippedActivities;

  /// Seconds spent on read-aloud items, excluded from the speed bonus.
  final int readAloudSeconds;

  /// The bonus uses recorded when the session finished; empty until then.
  final List<OneConstructUse> bonusUses;

  const AnalyticsPracticeSessionState({
    this.completedUses = const [],
    this.currentIndex = 0,
    this.finished = false,
    this.hintUses = const [],
    this.missedUses = const [],
    this.elapsedSeconds = 0,
    this.skippedActivities = 0,
    this.readAloudSeconds = 0,
    this.bonusUses = const [],
  });

  /// The clock the speed bonus is judged on: elapsed time less the time
  /// read-aloud items were on screen.
  int get bonusClockSeconds => elapsedSeconds - readAloudSeconds;

  /// Every use the session recorded: its answers, its hints, then its bonuses.
  List<OneConstructUse> get recordedUses => [
    ...completedUses,
    ...hintUses,
    ...bonusUses,
  ];

  /// The XP the session's answers have earned so far, a wrong answer's loss
  /// included, before its bonuses. Hints are left out: taking one shows no loss
  /// until the end (Will, 2026-12-31). The header's running tally; the
  /// completion view reads the counted figure back from analytics
  /// ([PracticeSessionXp]), which leaves out XP past a word's cap.
  int get answeredXp => completedUses.fold(0, (sum, use) => sum + use.xp);

  double get accuracy {
    if (completedUses.isEmpty) return 0.0;
    final correct = completedUses.where((use) => use.xp > 0).length;
    final result = correct / completedUses.length;
    return (result * 100).truncateToDouble();
  }

  bool get earnsAccuracyBonus => accuracy >= 100.0;

  List<OneConstructUse> get _bonusUses =>
      completedUses.where((use) => use.xp > 0).map(_bonusUse).toList();

  /// The bonus uses the answers so far earn, freshly stamped on each read;
  /// [AnalyticsPracticeSessionModel.finishSession] fixes them as [bonusUses].
  List<OneConstructUse> earnedBonusUses({required bool timeBonus}) => [
    if (earnsAccuracyBonus) ..._bonusUses,
    if (timeBonus) ..._bonusUses,
  ];

  OneConstructUse _bonusUse(OneConstructUse originalUse) => OneConstructUse(
    useType: ConstructUseTypeEnum.bonus,
    constructType: originalUse.constructType,
    metadata: ConstructUseMetaData(
      roomId: originalUse.metadata.roomId,
      timeStamp: DateTime.now(),
      sessionId: originalUse.metadata.sessionId,
    ),
    category: originalUse.category,
    lemma: originalUse.lemma,
    form: originalUse.form,
    xp: ConstructUseTypeEnum.bonus.pointValue,
  );

  AnalyticsPracticeSessionState copyWith({
    List<OneConstructUse>? completedUses,
    int? currentIndex,
    bool? finished,
    List<OneConstructUse>? hintUses,
    List<OneConstructUse>? missedUses,
    int? elapsedSeconds,
    int? skippedActivities,
    int? readAloudSeconds,
    List<OneConstructUse>? bonusUses,
  }) {
    return AnalyticsPracticeSessionState(
      completedUses: completedUses ?? this.completedUses,
      currentIndex: currentIndex ?? this.currentIndex,
      finished: finished ?? this.finished,
      hintUses: hintUses ?? this.hintUses,
      missedUses: missedUses ?? this.missedUses,
      elapsedSeconds: elapsedSeconds ?? this.elapsedSeconds,
      skippedActivities: skippedActivities ?? this.skippedActivities,
      readAloudSeconds: readAloudSeconds ?? this.readAloudSeconds,
      bonusUses: bonusUses ?? this.bonusUses,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'completedUses': completedUses.map((e) => e.toJson()).toList(),
      'currentIndex': currentIndex,
      'finished': finished,
      'hintUses': hintUses.map((e) => e.toJson()).toList(),
      'missedUses': missedUses.map((e) => e.toJson()).toList(),
      'elapsedSeconds': elapsedSeconds,
      'skippedActivities': skippedActivities,
      'readAloudSeconds': readAloudSeconds,
      'bonusUses': bonusUses.map((e) => e.toJson()).toList(),
    };
  }

  factory AnalyticsPracticeSessionState.fromJson(Map<String, dynamic> json) {
    return AnalyticsPracticeSessionState(
      completedUses: _usesFromJson(json['completedUses']),
      currentIndex: json['currentIndex'] as int? ?? 0,
      finished: json['finished'] as bool? ?? false,
      hintUses: _usesFromJson(json['hintUses']),
      missedUses: _usesFromJson(json['missedUses']),
      elapsedSeconds: json['elapsedSeconds'] as int? ?? 0,
      skippedActivities: json['skippedActivities'] as int? ?? 0,
      readAloudSeconds: json['readAloudSeconds'] as int? ?? 0,
      bonusUses: _usesFromJson(json['bonusUses']),
    );
  }

  static List<OneConstructUse> _usesFromJson(Object? json) =>
      (json as List<dynamic>?)
          ?.map((e) => OneConstructUse.fromJson(e))
          .whereType<OneConstructUse>()
          .toList() ??
      [];
}
