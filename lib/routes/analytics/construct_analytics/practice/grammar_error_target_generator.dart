import 'package:flutter/material.dart';

import 'package:fluffychat/features/analytics/client_analytics_extension.dart';
import 'package:fluffychat/features/analytics/construct_use_model.dart';
import 'package:fluffychat/features/analytics/construct_use_type_enum.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/analytics_practice_constants.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/analytics_practice_session_model.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/grammar_error_practice_generator.dart';
import 'package:fluffychat/routes/chat/events/event_wrappers/pangea_message_event.dart';
import 'package:fluffychat/routes/chat/toolbar/practice_exercises/message_practice_exercise_request.dart';
import 'package:fluffychat/routes/chat/toolbar/practice_exercises/practice_exercise_type_enum.dart';
import 'package:fluffychat/routes/chat/toolbar/practice_exercises/practice_target.dart';
import 'package:fluffychat/widgets/matrix.dart';

class GrammarErrorTargetGenerator {
  static PracticeExerciseTypeEnum exerciseType =
      PracticeExerciseTypeEnum.grammarError;

  /// [offline] picks for an offline session: only messages saved on this
  /// device, and no translation, so the exercise goes without its hint. See
  /// practice-exercises.instructions.md, "Offline practice".
  static Future<List<AnalyticsPracticeTarget>> get(
    List<ConstructUses> constructs, {
    bool offline = false,
  }) async {
    final client = MatrixState.pangeaController.matrixState.client;
    final Map<String, PangeaMessageEvent?> seenEventIDs = {};

    // Enforce the 24-hour rule at the sentence (event) level: any message
    // practiced within the cooldown is excluded (see [recentlyPracticedEventIDs]).
    final recentlyPracticedIDs = recentlyPracticedEventIDs(constructs);

    final targets = <AnalyticsPracticeTarget>[];
    for (final construct in constructs) {
      if (construct.shouldSkipForRecentPractice(exerciseType)) {
        continue;
      }

      // Not ignIGC: an exercise needs a correction the learner accepted, and
      // looking up the message of every flagged word would be wasted.
      final errorUses = construct.cappedUses.where(
        (u) =>
            // ignore: deprecated_member_use_from_same_package
            u.useType == ConstructUseTypeEnum.ga ||
            u.useType == ConstructUseTypeEnum.corIGC ||
            u.useType == ConstructUseTypeEnum.incIGC,
      );
      if (errorUses.isEmpty) continue;

      for (final use in errorUses) {
        final eventID = use.metadata.eventId;
        if (eventID == null) continue;
        if (recentlyPracticedIDs.contains(eventID)) {
          continue; // Practiced this sentence within the last 24 hours.
        }
        if (seenEventIDs.containsKey(eventID) &&
            seenEventIDs[eventID] == null) {
          continue; // Already checked this event and it had no valid grammar error match
        }

        final event =
            seenEventIDs[eventID] ??
            await client.getEventByConstructUse(use, savedOnly: offline);

        seenEventIDs[eventID] = event;
      }
    }

    final events = seenEventIDs.values.whereType<PangeaMessageEvent>();
    for (final event in events) {
      final eventTargets = await _getTargetFromEvent(event, offline: offline);
      targets.addAll(eventTargets);
      if (targets.length >= AnalyticsPracticeConstants.targetsToGenerate) {
        return targets;
      }
    }

    return targets;
  }

  /// The set of source-message eventIDs practiced within the last 24 hours,
  /// read off the eventID that [GrammarErrorPracticeExerciseModel] stamps onto
  /// each grammar-error practice use (correct or incorrect). Selection excludes
  /// these so a sentence the user just practiced is not shown again within the
  /// cooldown — a per-sentence dedup that per-construct skipping cannot provide,
  /// because ignored errors and messages with multiple grammar errors never
  /// clear their gating construct (#7360).
  @visibleForTesting
  static Set<String> recentlyPracticedEventIDs(
    List<ConstructUses> constructs, {
    DateTime? now,
  }) {
    final cutoff = (now ?? DateTime.now()).subtract(
      AnalyticsPracticeConstants.recentPracticeCooldown,
    );
    final eventIDs = <String>{};
    for (final construct in constructs) {
      for (final use in construct.uses) {
        if (!exerciseType.associatedUseTypes.contains(use.useType)) continue;
        if (!use.timeStamp.isAfter(cutoff)) continue;
        final practicedEventID = use.metadata.eventId;
        if (practicedEventID != null) {
          eventIDs.add(practicedEventID);
        }
      }
    }
    return eventIDs;
  }

  static Future<List<AnalyticsPracticeTarget>> _getTargetFromEvent(
    PangeaMessageEvent event, {
    required bool offline,
  }) async {
    final List<AnalyticsPracticeTarget> targets = [];
    final l2Code =
        MatrixState.pangeaController.userController.userL2!.langCodeShort;
    // Deliberately originalSent, not correctedSent: these targets derive from
    // the send-time choreo record, and the tokens must stay aligned with it —
    // token-feedback corrections carry no choreo.
    final originalSent = event.originalSent;
    if (originalSent?.langCode.split("-").first != l2Code) {
      return targets;
    }

    final choreo = originalSent?.choreo;
    if (choreo == null ||
        !choreo.choreoSteps.any((step) => step.isGrammarErrorPracticeTarget)) {
      return targets;
    }

    final tokens = originalSent?.tokens;
    if (tokens == null || tokens.isEmpty) {
      return targets;
    }

    String? translation;
    for (int i = 0; i < choreo.choreoSteps.length; i++) {
      final step = choreo.choreoSteps[i];
      if (!step.isGrammarErrorPracticeTarget) {
        continue;
      }

      final igcMatch = step.acceptedOrIgnoredMatch;

      final stepText = choreo.stepText(stepIndex: i - 1);
      // The stored `length` is the *corrected* span's length —
      // `IgcController._applyReplacement` overwrites it on accept — so slicing
      // the pre-correction text with it drifts by the correction's length delta
      // and can hide an accent-only fix from the normalization check below.
      final errorSpan =
          GrammarErrorPracticeGenerator.originalErrorSpan(
            choreo: choreo,
            stepIndex: i,
            matchOffset: igcMatch!.match.offset,
            correctChoice: igcMatch.match.bestChoice!.value,
          ) ??
          stepText.characters
              .skip(igcMatch.match.offset)
              .take(igcMatch.match.length)
              .toString();

      if (igcMatch.match.isNormalizationError(errorSpanOverride: errorSpan)) {
        continue;
      }

      if (igcMatch.match.offset == 0 &&
          errorSpan.characters.length >= stepText.trim().characters.length) {
        continue;
      }

      final choices = igcMatch.match.choices!.map((c) => c.value).toList();
      final choiceTokens = tokens
          .where(
            (token) =>
                token.lemma.saveVocab &&
                choices.any((choice) => choice.contains(token.text.content)),
          )
          .toList();

      // Skip if no valid tokens found for this grammar error, or only one answer
      if (choiceTokens.isEmpty) {
        continue;
      }

      // The translation is the exercise's hint, and it comes from the network,
      // so an offline exercise goes without it.
      if (!offline) {
        try {
          final resp = await event.requestTranslationByL1();
          translation ??= resp.bestTranslation;
        } catch (e, s) {
          ErrorHandler.logError(
            e: e,
            s: s,
            data: {
              'context': 'AnalyticsPracticeSessionRepo._fetchErrors',
              'message': 'Failed to fetch translation for analytics practice',
              'event_id': event.eventId,
            },
          );
        }

        if (translation == null) {
          continue;
        }
      }

      targets.add(
        AnalyticsPracticeTarget(
          target: PracticeTarget(
            tokens: choiceTokens,
            exerciseType: exerciseType,
          ),
          grammarErrorInfo: GrammarErrorRequestInfo(
            choreo: choreo,
            stepIndex: i,
            eventID: event.eventId,
            translation: translation,
            // The example is shown off the sent message, which is gated to L2
            // above, so it reads as L2 with every correction applied (#8044).
            sentText: originalSent?.text ?? event.body,
            source: ExampleMessageSource(
              roomId: event.room.id,
              eventId: event.eventId,
              senderId: event.event.senderId,
              timestamp: event.event.originServerTs,
            ),
          ),
        ),
      );
    }

    return targets;
  }
}
