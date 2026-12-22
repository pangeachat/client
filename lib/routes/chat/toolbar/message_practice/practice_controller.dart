import 'dart:async';

import 'package:flutter/foundation.dart';

import 'package:async/async.dart';
import 'package:collection/collection.dart';

import 'package:fluffychat/features/analytics/construct_identifier.dart';
import 'package:fluffychat/features/analytics/construct_type_enum.dart';
import 'package:fluffychat/features/analytics/constructs_model.dart';
import 'package:fluffychat/features/analytics/listening_exposure_declaration.dart';
import 'package:fluffychat/features/dosage/dosage_audio_category.dart';
import 'package:fluffychat/features/dosage/dosage_tts_listening_probe.dart';
import 'package:fluffychat/pangea/common/models/llm_feedback_model.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/pangea/lemmas/lemma_info_repo.dart';
import 'package:fluffychat/pangea/lemmas/lemma_info_response.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/analytics_practice_constants.dart';
import 'package:fluffychat/routes/chat/events/event_wrappers/pangea_message_event.dart';
import 'package:fluffychat/routes/chat/events/models/pangea_token_model.dart';
import 'package:fluffychat/routes/chat/events/text_to_speech/tts_controller.dart';
import 'package:fluffychat/routes/chat/events/text_to_speech/tts_use_case.dart';
import 'package:fluffychat/routes/chat/toolbar/message_practice/message_practice_mode_enum.dart';
import 'package:fluffychat/routes/chat/toolbar/message_practice/morph_selection.dart';
import 'package:fluffychat/routes/chat/toolbar/message_practice/practice_exercise_memo.dart';
import 'package:fluffychat/routes/chat/toolbar/message_practice/practice_record_controller.dart';
import 'package:fluffychat/routes/chat/toolbar/message_practice/practice_slot_order.dart';
import 'package:fluffychat/routes/chat/toolbar/practice_exercises/message_practice_exercise_request.dart';
import 'package:fluffychat/routes/chat/toolbar/practice_exercises/practice_exercise_choice.dart';
import 'package:fluffychat/routes/chat/toolbar/practice_exercises/practice_exercise_model.dart';
import 'package:fluffychat/routes/chat/toolbar/practice_exercises/practice_exercise_type_enum.dart';
import 'package:fluffychat/routes/chat/toolbar/practice_exercises/practice_generation_repo.dart';
import 'package:fluffychat/routes/chat/toolbar/practice_exercises/practice_selection.dart';
import 'package:fluffychat/routes/chat/toolbar/practice_exercises/practice_selection_repo.dart';
import 'package:fluffychat/routes/chat/toolbar/practice_exercises/practice_target.dart';
import 'package:fluffychat/widgets/future_loading_dialog.dart';
import 'package:fluffychat/widgets/matrix.dart';

class PracticeController with ChangeNotifier {
  final PangeaMessageEvent pangeaMessageEvent;

  /// Has the toolbar ask for the message's word data again. It calls
  /// [loadSelection] when that ends.
  final VoidCallback requestWordData;

  PracticeController(this.pangeaMessageEvent, {required this.requestWordData});

  PracticeExerciseModel? _activity;

  /// Exercises already generated for this message, so a learner who leaves a
  /// word and comes back to it sees the exercise they were looking at rather
  /// than a reshuffled one. Scoped to this controller: it is created with the
  /// message's practice and dies with it.
  final PracticeExerciseMemo _memo = PracticeExerciseMemo();

  /// Choice content the user flagged as wrong via practice feedback, by
  /// construct. Fed into exercise requests so regenerated exercises steer
  /// their picks away from the reported content — the regenerated row can
  /// legitimately still contain it, and re-displaying it makes a successful
  /// regen look like it did nothing.
  final Map<ConstructIdentifier, String> _flaggedChoices = {};

  MessagePracticeMode _practiceMode = MessagePracticeMode.noneSelected;

  MorphSelection? _selectedMorph;
  PracticeExerciseChoice? _selectedChoice;

  /// The blank the learner is filling. Every mode starts on the message: a
  /// token is chosen first, and only then does the tray offer its answers.
  /// Grammar keeps its own [_selectedMorph], which names a feature as well as
  /// a token.
  PangeaToken? _selectedSlotToken;

  /// Moves the learner on once a right answer has been held up. Cancelled by
  /// anything that changes the selection first, and on dispose.
  Timer? _advanceTimer;
  bool _disposed = false;

  /// What there is to practise in the message. Null until [loadSelection] ends,
  /// and after it when the message has no word data to practise.
  PracticeSelection? practiceSelection;

  /// Whether [loadSelection] has still to end.
  bool get isSelectionLoading => _isSelectionLoading;
  bool _isSelectionLoading = true;

  /// Why the message has no word data, when the toolbar's request for it failed.
  Object? get selectionError => _selectionError;
  Object? _selectionError;

  MessagePracticeMode get practiceMode => _practiceMode;
  MorphSelection? get selectedMorph => _selectedMorph;
  PracticeExerciseChoice? get selectedChoice => _selectedChoice;
  PangeaToken? get selectedSlotToken => _selectedSlotToken;

  PracticeTarget? get currentTarget {
    final activityType = _practiceMode.associatedActivityType;
    if (activityType == null) return null;
    if (activityType == PracticeExerciseTypeEnum.morphId) {
      if (_selectedMorph == null) return null;
      return practiceSelection?.getMorphTarget(
        _selectedMorph!.token,
        _selectedMorph!.morph,
      );
    }
    return practiceSelection?.getTarget(activityType);
  }

  bool get showChoiceShimmer {
    if (_activity == null) return false;
    if (_activity is MorphMatchPracticeExerciseModel) {
      return _selectedMorph != null &&
          !PracticeRecordController.hasAnyResponse(_activity!.practiceTarget);
    }

    return _selectedSlotToken != null &&
        !PracticeRecordController.hasAnyCorrectChoices(
          _activity!.practiceTarget,
        );
  }

  /// The blanks pull for attention until one is chosen, so the first move is
  /// always visible on the message. Grammar's puzzle pieces run their own
  /// shimmer off [selectedMorph].
  bool get showSlotShimmer {
    final target = currentTarget;
    if (target == null) return false;
    return _selectedSlotToken == null &&
        !PracticeRecordController.hasAnyCorrectChoices(target);
  }

  /// Steps answered in the current mode, and how many there are, for the
  /// practice header. A match target carries one step per token; grammar
  /// carries one target per step.
  int get completedSteps {
    final activityType = _practiceMode.associatedActivityType;
    if (activityType == null) return 0;
    if (activityType == PracticeExerciseTypeEnum.morphId) {
      return practiceSelection
              ?.activities(activityType)
              .where(PracticeRecordController.isCompleteByTarget)
              .length ??
          0;
    }

    final target = practiceSelection?.getTarget(activityType);
    if (target == null) return 0;
    return target.tokens
        .where(
          (token) => PracticeRecordController.isCompleteByToken(target, token),
        )
        .length;
  }

  int get totalSteps {
    final activityType = _practiceMode.associatedActivityType;
    if (activityType == null) return 0;
    if (activityType == PracticeExerciseTypeEnum.morphId) {
      return practiceSelection?.activities(activityType).length ?? 0;
    }
    return practiceSelection?.getTarget(activityType)?.tokens.length ?? 0;
  }

  bool get isTotallyDone =>
      isPracticeSessionDone(PracticeExerciseTypeEnum.emoji) &&
      isPracticeSessionDone(PracticeExerciseTypeEnum.wordMeaning) &&
      isPracticeSessionDone(PracticeExerciseTypeEnum.wordFocusListening) &&
      isPracticeSessionDone(PracticeExerciseTypeEnum.morphId);

  bool get isCurrentPracticeSessionDone {
    final activityType = _practiceMode.associatedActivityType;
    if (activityType == null) return false;
    return isPracticeSessionDone(activityType);
  }

  /// How [choice] fared on the blank the learner is filling. Null until it has
  /// been tried on that blank, so a choice carries no verdict from a word it
  /// was tried on earlier.
  bool? wasCorrectMatch(PracticeExerciseChoice choice) {
    final activity = _activity;
    final token = _selectedSlotToken;
    if (activity == null || token == null) return null;
    return PracticeRecordController.wasCorrectMatch(
      activity.practiceTarget,
      token,
      choice,
    );
  }

  /// Whether [choice] is offered in the tray for the selected blank.
  bool isChoiceShown(PracticeExerciseChoice choice) {
    final activity = _activity;
    final token = _selectedSlotToken;
    if (activity == null || token == null) return false;
    return PracticeRecordController.isChoiceShown(
      activity.practiceTarget,
      token,
      choice,
    );
  }

  /// Whether the selected blank has been answered correctly. The tray then
  /// holds the answer up and stops taking picks until practice moves on.
  ///
  /// Per word, not per target: a match target holds every word in the mode,
  /// so [isActivityCompleteByToken] would stay false until all were answered.
  bool get isSelectedSlotAnswered {
    final token = _selectedSlotToken;
    if (token == null) return false;
    final target = practiceTargetForToken(token);
    return target != null &&
        PracticeRecordController.isCompleteByToken(target, token);
  }

  bool? wasCorrectChoice(String choice) {
    if (_activity == null) return false;
    return PracticeRecordController.wasCorrectChoice(
      _activity!.practiceTarget,
      choice,
    );
  }

  bool isPracticeSessionDone(PracticeExerciseTypeEnum activityType) =>
      practiceSelection
          ?.activities(activityType)
          .every((a) => PracticeRecordController.isCompleteByTarget(a)) ==
      true;

  bool isActivityCompleteByToken(PangeaToken token) {
    final target = practiceTargetForToken(token);
    if (target == null) return false;
    return PracticeRecordController.isCompleteByTarget(target);
  }

  bool isPracticeButtonEmpty(PangeaToken token) {
    final target = practiceTargetForToken(token);
    switch (_practiceMode) {
      // Keep open when completed if emoji assigned
      case MessagePracticeMode.wordEmoji:
        if (token.vocabConstructID.userSetEmoji != null) return false;
        return target == null;
      // Keep open when completed to show morph icon
      case MessagePracticeMode.wordMorph:
        return target == null;
      default:
        return target == null ||
            PracticeRecordController.isCompleteByToken(target, token);
    }
  }

  PracticeTarget? practiceTargetForToken(PangeaToken token) {
    if (_practiceMode.associatedActivityType == null) return null;
    return practiceSelection
        ?.activities(_practiceMode.associatedActivityType!)
        .firstWhereOrNull((a) => a.tokens.contains(token));
  }

  void updateToolbarMode(MessagePracticeMode mode) {
    _advanceTimer?.cancel();
    _selectedChoice = null;
    _selectedSlotToken = null;
    _selectedMorph = null;
    _practiceMode = mode;
    _selectFirstOpenSlot();
    notifyListeners();
    // The toolbar's request failed, so try it again.
    if (practiceSelection == null && !_isSelectionLoading) {
      _isSelectionLoading = true;
      requestWordData();
    }
  }

  void updatePracticeMorph(MorphSelection newMorph) {
    _advanceTimer?.cancel();
    _practiceMode = MessagePracticeMode.wordMorph;
    _selectedMorph = newMorph;
    _selectedSlotToken = null;
    notifyListeners();
  }

  /// Opens a mode on its first unanswered blank, so the tray starts on a
  /// question rather than on "tap a blank".
  void _selectFirstOpenSlot() {
    if (_practiceMode == MessagePracticeMode.wordMorph) {
      _selectMorphTarget(_nextOpenMorphTarget());
    } else {
      _selectedSlotToken = _nextOpenSlotToken();
    }
  }

  PangeaToken? _nextOpenSlotToken({PangeaToken? after}) {
    final activityType = _practiceMode.associatedActivityType;
    if (activityType == null) return null;
    final target = practiceSelection?.getTarget(activityType);
    if (target == null) return null;
    return PracticeSlotOrder.nextOpen(
      PracticeSlotOrder.tokensInReadingOrder(target),
      (token) => PracticeRecordController.isCompleteByToken(target, token),
      after: after,
    );
  }

  PracticeTarget? _nextOpenMorphTarget({PracticeTarget? after}) {
    final targets = practiceSelection?.activities(
      PracticeExerciseTypeEnum.morphId,
    );
    if (targets == null) return null;
    return PracticeSlotOrder.nextOpen(
      PracticeSlotOrder.targetsInReadingOrder(targets),
      PracticeRecordController.isCompleteByTarget,
      after: after,
    );
  }

  /// A grammar target always names its feature — [PracticeTarget] refuses to
  /// build one without it — so a missing one is a broken target, not an empty
  /// selection.
  void _selectMorphTarget(PracticeTarget? target) {
    _selectedMorph = target == null
        ? null
        : MorphSelection(target.tokens.first, target.morphFeature!);
  }

  /// Holds a right answer on screen for the same beat as the practice
  /// sessions, then moves on to the next unanswered blank by itself.
  void _scheduleAdvance() {
    _advanceTimer?.cancel();
    _advanceTimer = Timer(AnalyticsPracticeConstants.correctAnswerHold, () {
      if (_disposed) return;
      _selectedChoice = null;
      if (_practiceMode == MessagePracticeMode.wordMorph) {
        _selectMorphTarget(_nextOpenMorphTarget(after: currentTarget));
      } else {
        _selectedSlotToken = _nextOpenSlotToken(after: _selectedSlotToken);
      }
      notifyListeners();
    });
  }

  /// Choosing the blank is the first half of every match exercise. Tapping the
  /// chosen one again clears it, so a learner can change their mind without
  /// answering.
  void onSlotSelect(PangeaToken token) {
    _advanceTimer?.cancel();
    _selectedSlotToken = _selectedSlotToken == token ? null : token;
    _selectedChoice = null;
    notifyListeners();
  }

  void onChoiceSelect(PracticeExerciseChoice? choice) {
    if (_activity == null) return;
    if (_selectedChoice == choice) {
      _selectedChoice = null;
    } else {
      _selectedChoice = choice;
    }
    notifyListeners();
  }

  void onMatch(PangeaToken token, PracticeExerciseChoice choice) {
    final activity = _activity;
    if (activity == null) return;

    final target = activity.practiceTarget;
    final isRepeatedResponse = PracticeRecordController.hasResponse(
      target,
      token,
      choice.choiceContent,
    );
    if (isRepeatedResponse) return;

    final isCorrect = PracticeRecordController.onSelectChoice(
      choice.choiceContent,
      token,
      activity,
    );

    final targetId = token.practiceModeTargetKey(pangeaMessageEvent.eventId);
    final updateService = MatrixState
        .pangeaController
        .matrixState
        .analyticsDataService
        .updateService;

    // we don't take off points for incorrect emoji matches
    if (activity is! EmojiPracticeExerciseModel || isCorrect) {
      final l2 =
          MatrixState.pangeaController.userController.userL2?.langCodeShort;
      if (l2 == null) {
        ErrorHandler.logError(
          e: "User L2 is null when trying to log construct use for token ${token.text.content} in practice exercise",
          data: {
            "eventId": pangeaMessageEvent.eventId,
            "token": token.text.content,
            "activityType": activity.exerciseType.toString(),
          },
        );
        return;
      }

      final constructUseType = PracticeRecordController.lastResponse(
        activity.practiceTarget,
      )!.useType(activity.exerciseType);

      final constructs = [
        OneConstructUse(
          useType: constructUseType,
          lemma: token.lemma.text,
          constructType: ConstructTypeEnum.vocab,
          metadata: ConstructUseMetaData(
            roomId: pangeaMessageEvent.room.id,
            timeStamp: DateTime.now(),
            eventId: pangeaMessageEvent.eventId,
          ),
          category: token.pos,
          // in the case of a wrong answer, the cId doesn't match the token
          form: token.text.content,
          xp: constructUseType.pointValue,
        ),
      ];

      updateService.addAnalytics(targetId, constructs, l2);
    }

    if (isCorrect) {
      if (activity is EmojiPracticeExerciseModel) {
        updateService.setLemmaInfo(
          choice.form.cId,
          emoji: choice.choiceContent,
        );
      }

      if (activity is LemmaMeaningPracticeExerciseModel) {
        updateService.setLemmaInfo(
          choice.form.cId,
          meaning: choice.choiceContent,
        );
      }
    }

    if (activity is LemmaMeaningPracticeExerciseModel ||
        activity is EmojiPracticeExerciseModel) {
      TtsController.tryToSpeak(
        token.text.content,
        langCode: MatrixState.pangeaController.userController.userL2!.langCode,
        useCase: TtsUseCase.choices,
        roomId: pangeaMessageEvent.room.id,
        pos: token.pos,
        morph: token.morph.map((k, v) => MapEntry(k.name, v)),
        // Listening category 6 (#104): audio a DRILL played — here, the token
        // spoken back once an answer has been given.
        //
        // Not a word tap: the learner asked for an exercise, not for this word.
        // A fresh probe per call: it holds a running measurement.
        listening: DosageTtsListeningProbe(
          category: DosageListeningCategory.practiceAudio,
          roomId: pangeaMessageEvent.room.id,
          userId: () => pangeaMessageEvent.room.client.userID,
          accessToken: () => pangeaMessageEvent.room.client.accessToken,
        ),
        exposure: ListeningExposureDeclaration.ofTokens(
          [token],
          langCode:
              MatrixState.pangeaController.userController.userL2!.langCode,
        ),
      );
    }

    // A right answer is held up in the tray for a beat, then practice moves on
    // by itself. A wrong one leaves the blank open, so the next pick lands on
    // the same word.
    _selectedChoice = null;
    if (isCorrect) _scheduleAdvance();

    notifyListeners();
  }

  /// Works out what to practise from the message's word data. The toolbar calls
  /// this once that data is there: a message can be sent without any, and gets
  /// it only when the toolbar opens. [error] is why it is not there, if it
  /// could not be had.
  Future<void> loadSelection({Object? error}) async {
    _selectionError = error ?? _selectionError;
    _isSelectionLoading = true;
    try {
      final tokens = pangeaMessageEvent.messageDisplayRepresentation?.tokens;
      if (tokens != null) {
        practiceSelection = await PracticeSelectionRepo.get(
          pangeaMessageEvent.eventId,
          pangeaMessageEvent.messageDisplayLangCode,
          tokens,
        );
      }
    } finally {
      _isSelectionLoading = false;
      if (!_disposed) {
        // A mode picked while the selection was still loading had no blanks to
        // land on; put it on its first one now.
        if (_selectedSlotToken == null && _selectedMorph == null) {
          _selectFirstOpenSlot();
        }
        notifyListeners();
      }
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _advanceTimer?.cancel();
    super.dispose();
  }

  MessagePracticeExerciseRequest _buildExerciseRequest(PracticeTarget target) =>
      MessagePracticeExerciseRequest(
        userL1: MatrixState.pangeaController.userController.userL1!.langCode,
        userL2: MatrixState.pangeaController.userController.userL2!.langCode,
        exerciseQualityFeedback: null,
        target: target,
        avoidContent: _flaggedChoices,
      );

  Future<Result<PracticeExerciseModel>> fetchActivityModel(
    PracticeTarget target,
  ) async {
    final memoized = _memo.read(target);
    if (memoized != null) {
      _activity = memoized;
      return Result.value(memoized);
    }

    final result = await PracticeRepo.getPracticeExercise(
      _buildExerciseRequest(target),
      messageInfo: pangeaMessageEvent.event.content,
    );
    if (result.isValue) {
      _activity = result.result;
      _memo.write(target, result.result!);
    }

    return result;
  }

  /// Send user feedback on served lemma content (a wrong emoji or meaning)
  /// to the lemma dictionary endpoint, which regenerates the shared row and
  /// overwrites the lemma cache. On success, the exercise memoized for
  /// [target] is dropped so the next fetch rebuilds it from corrected content.
  ///
  /// [priorContent] is the content as displayed, used as feedback context if
  /// the lemma cache has expired. [flaggedChoice] is the exact choice content
  /// the user reported; regenerated exercises avoid re-picking it. Returns
  /// both the prior and regenerated content so callers can tell the user
  /// whether anything changed.
  Future<Result<({LemmaInfoResponse prior, LemmaInfoResponse updated})>>
  submitLemmaFeedback({
    required ConstructIdentifier cId,
    required LemmaInfoResponse priorContent,
    required String feedbackText,
    required String flaggedChoice,
    required PracticeTarget target,
  }) async {
    final prior =
        LemmaInfoRepo.instance.getCached(
          cId.lemmaInfoRequest(pangeaMessageEvent.event.content),
        ) ??
        priorContent;

    final req = cId.lemmaInfoRequest(
      pangeaMessageEvent.event.content,
      feedback: [
        LLMFeedbackModel(
          feedback: feedbackText,
          content: prior,
          contentToJson: (c) => c.toJson(),
        ),
      ],
    );

    final result = await LemmaInfoRepo.instance.get(req, forceRefresh: true);
    final updated = result.result;
    if (updated == null) {
      final error = result.asError!;
      return Result.error(error.error, error.stackTrace);
    }

    _flaggedChoices[cId] = flaggedChoice;
    _memo.remove(target);
    _activity = null;
    return Result.value((prior: prior, updated: updated));
  }
}
