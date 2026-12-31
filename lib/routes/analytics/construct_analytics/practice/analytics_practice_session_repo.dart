import 'dart:math';

import 'package:flutter/foundation.dart';

import 'package:fluffychat/features/activity_sessions/activity_plan_model.dart';
import 'package:fluffychat/features/activity_sessions/activity_plan_repo.dart';
import 'package:fluffychat/features/activity_sessions/activity_room_extension.dart';
import 'package:fluffychat/features/analytics/construct_identifier.dart';
import 'package:fluffychat/features/analytics/construct_type_enum.dart';
import 'package:fluffychat/features/analytics/construct_use_model.dart';
import 'package:fluffychat/features/analytics/construct_use_type_enum.dart';
import 'package:fluffychat/features/connection_status/connection_status_controller.dart';
import 'package:fluffychat/features/languages/language_model.dart';
import 'package:fluffychat/features/quests/quests_client_extension.dart';
import 'package:fluffychat/features/quests/repo/quest_repo.dart';
import 'package:fluffychat/pangea/common/network/requests.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/pangea/lemmas/lemma_info_repo.dart';
import 'package:fluffychat/pangea/morphs/morph_features_enum.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/analytics_practice_constants.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/analytics_practice_session_model.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/grammar_error_target_generator.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/grammar_match_target_generator.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/practice_skills_store.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/practice_tier_enum.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/vocab_audio_target_generator.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/vocab_extra_target_generator.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/vocab_meaning_target_generator.dart';
import 'package:fluffychat/routes/chat/events/models/pangea_token_model.dart';
import 'package:fluffychat/routes/chat/toolbar/practice_exercises/practice_exercise_type_enum.dart';
import 'package:fluffychat/routes/chat/toolbar/word_card/lemma_emoji_setter_mixin.dart';
import 'package:fluffychat/widgets/matrix.dart';

class InsufficientDataException implements Exception {
  /// The session was to run offline, so what it lacks is data saved on this
  /// device. See practice-exercises.instructions.md, "Offline practice".
  final bool offline;

  /// The session practises a finished activity session, which no new message
  /// can add words to.
  final bool ofActivitySession;

  /// Words of that activity session were left out because the learner practised
  /// them in the last 24 hours.
  final bool pausedToday;

  const InsufficientDataException({
    this.offline = false,
    this.ofActivitySession = false,
    this.pausedToday = false,
  });
}

class AnalyticsPracticeSessionRepo {
  /// Select a session's targets. With [missionId], a vocab session is scoped
  /// to that Mission's target vocabulary (#9438): the learner's own
  /// constructs for those words first, then a meaning exercise built straight
  /// from the plan for each word they have never used, so a Mission's words
  /// can be practised before they have come up in a conversation. With
  /// [activityRoomId], it is scoped to that finished activity session (#10060):
  /// the words the learner used or looked up there first, then the activity's
  /// other target words the same way, and nothing from elsewhere. Grammar
  /// practice has no vocabulary to scope by and ignores both.
  ///
  /// A vocab session's words are picked here once, enough for any [vocabTypes]
  /// and [size] the learner chooses at the start page; those only decide which
  /// of them it uses and which exercise each gets (see [AnalyticsPracticeSessionModel.vocab]). A grammar
  /// session's targets are likewise picked once, and [grammarTypes] only
  /// shares the session among them (see
  /// [AnalyticsPracticeSessionModel.grammar]).
  static Future<AnalyticsPracticeSessionModel> get(
    ConstructTypeEnum type,
    LanguageModel userL1,
    LanguageModel userL2, {
    String? missionId,
    String? activityRoomId,
    Set<PracticeExerciseTypeEnum> vocabTypes = PracticeSkillsStore.vocabTypes,
    Set<PracticeExerciseTypeEnum> grammarTypes =
        PracticeSkillsStore.grammarTypes,
    int size = AnalyticsPracticeConstants.practiceGroupSize,
  }) async {
    if (!MatrixState
        .pangeaController
        .subscriptionController
        .showSubscriptionGatedContent) {
      throw UnsubscribedException();
    }

    final analytics =
        MatrixState.pangeaController.matrixState.analyticsDataService;

    var vocabConstructs = await analytics
        .getAggregatedConstructs(ConstructTypeEnum.vocab, userL2.langCodeShort)
        .then((map) => map.values.toList());

    // Decided once, at the start: the session keeps this mode if the
    // connection comes or goes while it runs.
    final offline = ConnectionStatusController.instance.cannotReachPangea;

    QuestObjectiveGroup? scope;
    ActivityPlanModel? activity;
    var targetWords = const <Vocab>[];
    var pausedToday = false;
    // The plan's words not to offer as never used: those the learner removed
    // from their vocabulary, and for an activity session, those paused.
    final withheld = {
      if (missionId != null || activityRoomId != null)
        for (final id in analytics.blockedConstructs)
          if (id.type == ConstructTypeEnum.vocab)
            QuestObjectiveGroup.lemmaKey(id.lemma),
    };
    if (missionId != null && type == ConstructTypeEnum.vocab) {
      scope = await MatrixState.pangeaController.matrixState.client
          .joinedMissionGroup(missionId);
      // silent-ok: a Mission no joined course carries (a stale link, a course
      // since left) falls back to the learner's usual session rather than an
      // empty panel; nothing is lost but the scope.
      if (scope != null) {
        final lemmas = scope.lemmas;
        vocabConstructs = vocabConstructs
            .where(
              (c) => lemmas.contains(QuestObjectiveGroup.lemmaKey(c.lemma)),
            )
            .toList();
      }
    } else if (activityRoomId != null && type == ConstructTypeEnum.vocab) {
      activity = await _activityPractised(activityRoomId, offline: offline);
      // Another language's words are not the learner's to practise now.
      if (activity != null &&
          activity.req.targetLanguage.split('-').first ==
              userL2.langCodeShort) {
        targetWords = activity.vocab;
      }
      final paused = {
        for (final construct in vocabConstructs)
          if (construct.shouldSkipForRecentPractice(
            PracticeExerciseTypeEnum.lemmaMeaning,
          ))
            QuestObjectiveGroup.lemmaKey(construct.lemma),
      };
      withheld.addAll(paused);
      vocabConstructs = vocabConstructs
          .where((c) => usedInSession(c, activityRoomId))
          .toList();
      pausedToday = [
        for (final construct in vocabConstructs) construct.lemma,
        for (final word in targetWords) word.lemma,
      ].any((lemma) => paused.contains(QuestObjectiveGroup.lemmaKey(lemma)));
    }

    final userL1Code =
        MatrixState.pangeaController.userController.userL1!.langCode;
    final userL2Code =
        MatrixState.pangeaController.userController.userL2!.langCode;

    if (type == ConstructTypeEnum.vocab) {
      final words = <PracticeWord>[];
      if (offline) {
        await LemmaInfoRepo.instance.cacheReady;
        // Offline a session has meaning exercises only
        // (practice-exercises.instructions.md, "Offline practice").
        final ranked = await VocabMeaningTargetGenerator.get(
          vocabConstructs,
          offline: true,
        );
        words.addAll(
          pickVocabWords([
            for (final target in ranked)
              PracticeWord(
                token: target.target.tokens.first,
                types: {PracticeExerciseTypeEnum.lemmaMeaning},
              ),
          ], vocabConstructs),
        );
      } else {
        final accountId =
            MatrixState.pangeaController.matrixState.client.userID ?? '';
        bool hasEmoji(ConstructIdentifier word) =>
            LemmaEmojiSetter.hasChosenEmoji(
              word,
              accountId: accountId,
              language: userL2.langCodeShort,
            );
        final constructsById = {for (final c in vocabConstructs) c.id: c};
        // Every word here has an example message, so every word can be read
        // aloud; each type's 24-hour pause decides the others. Emoji choice
        // has none: a word takes it until the learner has given it an emoji.
        Set<PracticeExerciseTypeEnum> typesOf(PangeaToken token) {
          final construct = constructsById[token.vocabConstructID];
          bool paused(PracticeExerciseTypeEnum type) =>
              construct?.shouldSkipForRecentPractice(type) == true;
          return {
            if (!paused(PracticeExerciseTypeEnum.lemmaMeaning))
              PracticeExerciseTypeEnum.lemmaMeaning,
            if (!hasEmoji(token.vocabConstructID))
              PracticeExerciseTypeEnum.lemmaEmoji,
            if (!paused(PracticeExerciseTypeEnum.lemmaAudio))
              PracticeExerciseTypeEnum.lemmaAudio,
            PracticeExerciseTypeEnum.readAloud,
          };
        }

        final meaning = await VocabMeaningTargetGenerator.get(vocabConstructs);
        final listening = await VocabAudioTargetGenerator.get(vocabConstructs);
        final best = rankVocabWords(
          [meaning, listening],
          typesOf: typesOf,
          total: AnalyticsPracticeConstants.targetsToGenerate,
        );
        // Behind them, enough words to fill a longer session, or one with only
        // some of the types on (Will, 2026-12-30).
        final others = rankVocabWords(
          [
            meaning,
            listening,
            VocabExtraTargetGenerator.get(
              vocabConstructs,
              PracticeExerciseTypeEnum.lemmaEmoji,
              canTake: (construct) => !hasEmoji(construct.id),
            ),
            VocabExtraTargetGenerator.get(
              vocabConstructs,
              PracticeExerciseTypeEnum.readAloud,
            ),
          ],
          typesOf: typesOf,
          except: {for (final word in best) word.token.vocabConstructID},
        );
        // Picked once, and the order is then fixed: the start page takes the
        // first words that suit the types on.
        words.addAll(pickVocabWords([...best, ...others], vocabConstructs));
        // The words not used yet come behind the learner's own, in a new order
        // each time so that sessions vary.
        addPlanWords(
          words,
          [...?scope?.vocab, ...targetWords]..shuffle(),
          except: withheld,
        );
      }

      if (words.isEmpty) {
        throw InsufficientDataException(
          offline: offline,
          ofActivitySession: activityRoomId != null,
          pausedToday: pausedToday,
        );
      }

      // startedAt is deliberately left unset here — selection is not the
      // start of practice. The clock is stamped when the first exercise
      // paints.
      return AnalyticsPracticeSessionModel.vocab(
        words: words,
        vocabTypes: vocabTypes,
        size: size,
        userL1: userL1Code,
        userL2: userL2Code,
        missionId: scope?.objective.id,
        activityRoomId: activityRoomId,
        scopeLabel: scope?.objective.objective ?? activity?.title,
        offline: offline,
      );
    }

    // Both kinds of grammar target are picked every time, so the start page
    // can offer either and share the session between them; the tiles decide
    // the share (practice-exercises.instructions.md, "Start page").
    final morphConstructs = await analytics
        .getAggregatedConstructs(ConstructTypeEnum.morph, userL2.langCodeShort)
        .then((map) => map.values.toList());
    final picked = await Future.wait([
      GrammarErrorTargetGenerator.get(vocabConstructs, offline: offline),
      GrammarMatchTargetGenerator.get(morphConstructs, offline: offline),
    ]);
    final pools = {
      // Corrections come unranked, so any of them may come first.
      PracticeExerciseTypeEnum.grammarError: picked[0]..shuffle(),
      PracticeExerciseTypeEnum.grammarCategory: pickGrammar(
        picked[1],
        morphConstructs,
      ),
    };
    if (pools.values.every((pool) => pool.isEmpty)) {
      throw InsufficientDataException(offline: offline);
    }

    return AnalyticsPracticeSessionModel.grammar(
      pools: pools,
      types: grammarTypes,
      size: size,
      userL1: userL1Code,
      userL2: userL2Code,
      offline: offline,
    );
  }

  /// [ranked], best first, in a random order that favours the top: each item is
  /// [AnalyticsPracticeConstants.rankWeight] times as likely to be picked next
  /// as the one above it. Those that [isSuppressed] come last. See
  /// practice-targets.instructions.md, "Which words come first".
  ///
  /// The weight goes by rank, not score: most scores tie, so in a long list
  /// the few weakest would be lost among the rest.
  @visibleForTesting
  static List<T> pickByRank<T>(
    List<T> ranked, {
    required bool Function(T item) isSuppressed,
    Random? random,
  }) {
    final source = random ?? Random();
    final step = -log(AnalyticsPracticeConstants.rankWeight);
    // Sorting by these keys is a weighted draw without replacement (the
    // Gumbel trick), and stays exact however long the list is.
    final keyed = [
      for (final (rank, item) in ranked.indexed)
        if (!isSuppressed(item))
          (key: rank * step + log(-log(source.nextDouble())), item: item),
    ]..sort((a, b) => a.key.compareTo(b.key));
    return [for (final k in keyed) k.item, ...ranked.where(isSuppressed)];
  }

  /// The learner's own words, [ranked] best first, in the order a session
  /// takes them. [constructs] are those they were ranked from.
  @visibleForTesting
  static List<PracticeWord> pickVocabWords(
    List<PracticeWord> ranked,
    List<ConstructUses> constructs,
  ) {
    final suppressed = {
      for (final construct in constructs)
        if (construct.practiceTier == PracticeTier.suppressed) construct.id,
    };
    return pickByRank(
      ranked,
      isSuppressed: (word) => suppressed.contains(word.token.vocabConstructID),
    );
  }

  /// The grammar values picked from [constructs], [ranked] weakest first, in
  /// the order a session takes them.
  @visibleForTesting
  static List<AnalyticsPracticeTarget> pickGrammar(
    List<AnalyticsPracticeTarget> ranked,
    List<ConstructUses> constructs,
  ) {
    final suppressed = {
      for (final construct in constructs)
        if (construct.practiceTier == PracticeTier.suppressed)
          (MorphFeaturesEnum.fromString(construct.category), construct.lemma),
    };
    return pickByRank(
      ranked,
      isSuppressed: (target) {
        final feature = target.target.morphFeature;
        return suppressed.contains((
          feature,
          target.target.tokens.first.morph[feature],
        ));
      },
    );
  }

  /// Words ranked across exercise types: the [rankings] take turns, each word
  /// once, up to [total] when given. [except] are words already picked.
  @visibleForTesting
  static List<PracticeWord> rankVocabWords(
    List<List<AnalyticsPracticeTarget>> rankings, {
    required Set<PracticeExerciseTypeEnum> Function(PangeaToken token) typesOf,
    int? total,
    Set<ConstructIdentifier> except = const {},
  }) {
    final seen = {...except};
    final words = <PracticeWord>[];
    final longest = rankings.map((ranking) => ranking.length).fold(0, max);
    for (var i = 0; i < longest; i++) {
      for (final ranking in rankings) {
        if (total != null && words.length >= total) return words;
        if (i >= ranking.length) continue;
        final token = ranking[i].target.tokens.first;
        if (!seen.add(token.vocabConstructID)) continue;
        words.add(PracticeWord(token: token, types: typesOf(token)));
      }
    }
    return words;
  }

  /// The plan of the activity played in [roomId], for its target words and its
  /// title. Null once the learner has left the room, or when it can't be read
  /// (the repo reports that); the words used in the session are still practised.
  static Future<ActivityPlanModel?> _activityPractised(
    String roomId, {
    required bool offline,
  }) async {
    final room = MatrixState.pangeaController.matrixState.client.getRoomById(
      roomId,
    );
    final loaded = room?.activityPlan;
    final activityId = room?.activityId;
    if (loaded != null || activityId == null || offline) return loaded;
    return ActivityPlanRepo.instance.getPlan(
      activityId,
      version: room!.pinnedActivityVersionId,
    );
  }

  /// Whether the learner used or looked up [construct] in the session in
  /// [roomId]. Only hearing it there does not count, nor does anything a
  /// practice session recorded: its examples can come from other chats, and
  /// their words carry this room too.
  @visibleForTesting
  static bool usedInSession(ConstructUses construct, String roomId) =>
      construct.uses.any(
        (use) =>
            use.metadata.roomId == roomId &&
            use.metadata.sessionId == null &&
            use.useType != ConstructUseTypeEnum.hrd,
      );

  /// The words of [vocab], a plan's target vocabulary, that [words] lacks,
  /// added after the learner's own as meaning-only words from the plan's own
  /// lemma and part of speech: they may have no example message. Phrases are
  /// skipped: the meaning generator's distractors are per lemma, not per set
  /// phrase. [except] are lemma keys to leave out.
  @visibleForTesting
  static void addPlanWords(
    List<PracticeWord> words,
    List<Vocab> vocab, {
    Set<String> except = const {},
  }) {
    final covered = {
      ...except,
      for (final word in words)
        QuestObjectiveGroup.lemmaKey(word.token.lemma.text),
    };
    final planWords = [
      for (final word in vocab)
        if (word.pos != 'phrase') word,
    ];
    var meanings = words
        .where((w) => w.types.contains(PracticeExerciseTypeEnum.lemmaMeaning))
        .length;
    for (final word in planWords) {
      if (meanings >= AnalyticsPracticeConstants.targetsPerType) break;
      final lemma = QuestObjectiveGroup.lemmaKey(word.lemma);
      if (!covered.add(lemma)) continue;
      meanings++;
      words.add(
        PracticeWord(
          token: word.asToken(),
          types: {PracticeExerciseTypeEnum.lemmaMeaning},
          // The plan's other words as wrong answers, so a learner with
          // little vocabulary of their own still gets a real multiple choice.
          distractorCandidates: [
            for (final other in planWords)
              if (other.lemma.toLowerCase() != lemma)
                other.asToken().vocabConstructID,
          ],
        ),
      );
    }
  }

  /// Whether the connection banner may offer an offline vocab session: the app
  /// does not know the learner to be unsubscribed, and this device has a full
  /// session's worth of different words whose meanings are saved on it. Reads
  /// the learner's whole vocab, so the banner asks once per lost connection,
  /// not on every build. See connection-status.instructions.md, "What the
  /// user sees".
  static Future<bool> canStartOffline() async {
    final pangea = MatrixState.pangeaController;
    // The banner shows on the sign-in page too, where nobody has words saved.
    if (!pangea.matrixState.client.isLogged()) return false;
    if (!pangea.subscriptionController.showSubscriptionGatedContent) {
      return false;
    }
    final l2 = pangea.userController.userL2;
    if (l2 == null) return false;

    try {
      await LemmaInfoRepo.instance.cacheReady;
      final ids = await pangea.matrixState.analyticsDataService
          .getAggregatedConstructIds(ConstructTypeEnum.vocab, l2.langCodeShort);
      final lemmas = <String>{};
      for (final id in ids) {
        if (id.knownMeanings.isEmpty) continue;
        lemmas.add(id.lemma);
        if (lemmas.length >= AnalyticsPracticeConstants.practiceGroupSize) {
          return true;
        }
      }
      return false;
    } catch (e, s) {
      // Asked again on every lost connection, so one report a session.
      ErrorHandler.logErrorOnce(
        key: 'AnalyticsPracticeSessionRepo.canStartOffline',
        e: e,
        s: s,
        data: {'l2': l2.langCodeShort},
      );
      return false;
    }
  }
}
