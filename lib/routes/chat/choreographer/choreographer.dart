import 'dart:async';

import 'package:flutter/material.dart';

import 'package:async/async.dart';
import 'package:matrix/matrix.dart' hide Result;

import 'package:fluffychat/features/activity_sessions/activity_room_extension.dart';
import 'package:fluffychat/features/journey_checklist/journey_moments.dart';
import 'package:fluffychat/features/subscription/enums/subscription_paywall_status_enum.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/routes/chat/choreographer/activity_orchestrator/active_suggestion_model.dart';
import 'package:fluffychat/routes/chat/choreographer/activity_orchestrator/orchestrator_controller.dart';
import 'package:fluffychat/routes/chat/choreographer/assistance_state_enum.dart';
import 'package:fluffychat/routes/chat/choreographer/choreo_constants.dart';
import 'package:fluffychat/routes/chat/choreographer/choreo_record_model.dart';
import 'package:fluffychat/routes/chat/choreographer/choreographer_state_extension.dart';
import 'package:fluffychat/routes/chat/choreographer/igc/igc_controller.dart';
import 'package:fluffychat/routes/chat/choreographer/igc/igc_request_model.dart';
import 'package:fluffychat/routes/chat/choreographer/igc/igc_response_model.dart';
import 'package:fluffychat/routes/chat/choreographer/igc/pangea_match_model.dart';
import 'package:fluffychat/routes/chat/choreographer/igc/pangea_match_state_model.dart';
import 'package:fluffychat/routes/chat/choreographer/igc/pangea_match_status_enum.dart';
import 'package:fluffychat/routes/chat/choreographer/pangea_message_content_model.dart';
import 'package:fluffychat/routes/chat/choreographer/text_editing/edit_type_enum.dart';
import 'package:fluffychat/routes/chat/choreographer/text_editing/pangea_text_controller.dart';
import 'package:fluffychat/routes/chat/choreographer/writing_assistance_room_extension.dart';
import 'package:fluffychat/routes/chat/events/models/tokens_event_content_model.dart';
import 'package:fluffychat/routes/chat/events/repo/token_api_models.dart';
import 'package:fluffychat/routes/chat/events/repo/tokens_repo.dart';
import 'package:fluffychat/routes/chat/events/text_to_speech/tts_controller.dart';
import 'package:fluffychat/routes/settings/settings_learning/tool_settings_enum.dart';
import 'package:fluffychat/widgets/future_loading_dialog.dart';
import '../../../widgets/matrix.dart';
import 'choreographer_error_controller.dart';

class Choreographer extends ChangeNotifier {
  final FocusNode inputFocus;
  final Room room;

  late final PangeaTextController textController;
  late final IgcController igcController;
  late final OrchestratorController orchestratorController;
  late final ChoreographerErrorController errorService;

  ChoreoRecordModel? _choreoRecord;

  /// The step each applied correction was recorded as, by the match's
  /// original. Undoing a correction changes its match, so the step cannot be
  /// found by comparing matches.
  final Map<PangeaMatch, ChoreoRecordStepModel> _correctionSteps =
      Map.identity();

  final ValueNotifier<bool> _isFetching = ValueNotifier(false);

  Timer? _debounceTimer;
  String? _lastChecked;

  DateTime? _lastIgcError;
  DateTime? _lastTokensError;
  int _igcErrorBackoff = ChoreoConstants.defaultErrorBackoffSeconds;
  int _tokenErrorBackoff = ChoreoConstants.defaultErrorBackoffSeconds;

  StreamSubscription? _languageSub;
  StreamSubscription? _settingsUpdateSub;
  StreamSubscription? _updatedMatchSub;
  StreamSubscription? _suggestionSub;

  /// [igcFetch] stands in for the network in tests; the app leaves it unset.
  Choreographer({
    required this.inputFocus,
    required this.room,
    @visibleForTesting
    Future<Result<IGCResponseModel>> Function(IGCRequestModel)? igcFetch,
  }) {
    _initialize(igcFetch);
  }

  ValueNotifier<bool> get isFetching => _isFetching;
  String get currentText => textController.text;

  ChoreoRecordModel get _record => _choreoRecord ??= ChoreoRecordModel(
    originalText: textController.text,
    choreoSteps: [],
    openMatches: [],
  );

  bool _backoffRequest(DateTime? error, int backoffSeconds) {
    if (error == null) return false;
    final secondsSinceError = DateTime.now().difference(error).inSeconds;
    return secondsSinceError <= backoffSeconds;
  }

  void _initialize(
    Future<Result<IGCResponseModel>> Function(IGCRequestModel)? igcFetch,
  ) {
    textController = PangeaTextController(choreographer: this);
    textController.addListener(_onChange);

    errorService = ChoreographerErrorController();
    errorService.addListener(notifyListeners);

    igcController = IgcController(
      (e) {
        errorService.setError(ChoreoError(e));
        _lastIgcError = DateTime.now();
        _igcErrorBackoff *= 2;
      },
      () {
        _igcErrorBackoff = ChoreoConstants.defaultErrorBackoffSeconds;
      },
      composerText: () => textController.text,
      fetch: igcFetch,
    );

    orchestratorController = OrchestratorController(room: room);

    _languageSub ??= MatrixState
        .pangeaController
        .userController
        .languageStream
        .stream
        .listen((update) {
          clearWritingAssistance();
        });

    _settingsUpdateSub ??= MatrixState
        .pangeaController
        .userController
        .settingsUpdateStream
        .stream
        .listen((_) {
          notifyListeners();
        });

    _updatedMatchSub ??= igcController.matchUpdateStream.stream.listen(
      _onUpdateMatch,
    );

    _suggestionSub ??= orchestratorController.suggestionStream.stream.listen(
      _onUpdateSuggestion,
    );
    // The lightbulb follows the hint.
    orchestratorController.hint.addListener(notifyListeners);
  }

  void clearWritingAssistance() {
    _lastChecked = null;
    _isFetching.value = false;
    _choreoRecord = null;
    _correctionSteps.clear();
    igcController.clear();
    _resetDebounceTimer();
    errorService.unblockWritingAssistance();
    notifyListeners();
  }

  void clearSuggestions() {
    orchestratorController.clearSuggestionState();
  }

  @override
  void dispose() {
    errorService.removeListener(notifyListeners);
    textController.removeListener(_onChange);

    _languageSub?.cancel();
    _settingsUpdateSub?.cancel();
    _updatedMatchSub?.cancel();
    _suggestionSub?.cancel();
    _debounceTimer?.cancel();

    igcController.dispose();
    orchestratorController.hint.removeListener(notifyListeners);
    orchestratorController.dispose();
    errorService.dispose();
    textController.dispose();
    _isFetching.dispose();

    TtsController.forceStop();
    super.dispose();
  }

  void onPaste(String value) => _record.addPastedString(value);

  void _resetDebounceTimer() {
    if (_debounceTimer != null) {
      _debounceTimer?.cancel();
      _debounceTimer = null;
    }
  }

  void _startLoading() {
    _lastChecked = textController.text;
    _isFetching.value = true;
    notifyListeners();
  }

  void _stopLoading() {
    _isFetching.value = false;
    notifyListeners();
  }

  /// Handles any changes to the text input
  void _onChange() {
    // listener triggers when edit type changes, even if text didn't
    // so prevent unnecessary calls
    if (_lastChecked != null && _lastChecked == textController.text) {
      return;
    }
    // Read before the suggestion reset below, which relabels system edits.
    final learnerEdit = textController.editType == EditTypeEnum.keyboard;
    // update assistance state from no message => not fetched and vice versa
    if (_lastChecked == null ||
        _lastChecked!.trim().isEmpty ||
        textController.text.trim().isEmpty) {
      notifyListeners();
    }

    if (textController.editType != EditTypeEnum.suggestion &&
        orchestratorController.hasAcceptedSuggestion) {
      orchestratorController.resetSuggestionState();
      textController.editType = EditTypeEnum.keyboard;
    }

    // if the user cleared the text, reset everything
    if (textController.editType == EditTypeEnum.keyboard &&
        _lastChecked != null &&
        _lastChecked!.isNotEmpty &&
        textController.text.isEmpty) {
      clearWritingAssistance();
    }

    // _lastChecked is the composer's text before this change. The record takes
    // each of the learner's edits, so its original text is what they typed.
    final before = _lastChecked;
    if (learnerEdit && before != null) {
      _choreoRecord?.addLearnerEdit(before: before, after: textController.text);
    }

    _lastChecked = textController.text;
    if (errorService.blockWritingAssistance) return;
    if (textController.editType == EditTypeEnum.keyboard) {
      if (igcController.currentText != null) {
        igcController.clear();
        notifyListeners();
      }

      _resetDebounceTimer();
      // No check after a pause either, where sending skips it (the chat with
      // support): a check asked for by hand still runs.
      if (!room.enableAutomaticWritingAssistance) return;
      _debounceTimer ??= Timer(
        const Duration(milliseconds: ChoreoConstants.msBeforeIGCStart),
        () => requestWritingAssistance(),
      );
    }
  }

  Future<void> requestWritingAssistance({bool manual = false}) async {
    if (assistanceState != AssistanceStateEnum.notFetched) return;
    if (!_mayCheck(manual: manual)) return;

    _resetDebounceTimer();

    // init choreo record to record the original text before any matches are applied
    _choreoRecord ??= ChoreoRecordModel(
      originalText: textController.text,
      choreoSteps: [],
      openMatches: [],
    );

    errorService.clear();
    await _runWritingAssistance();
  }

  /// Whether a check may be sent: requestWritingAssistance is the one place a
  /// check is requested — by the typing pause, the ring and the send — so a
  /// session played without help runs none. Callers that were sending go on
  /// to send.
  bool _mayCheck({required bool manual}) {
    if (!room.playLevel.writingAssistanceOn) {
      Logs().d("Writing assistance is off in a ${room.playLevel.name} session");
      return false;
    }

    final SubscriptionPaywallStatus canSendStatus =
        MatrixState.pangeaController.subscriptionController.paywallStatus;

    if (canSendStatus != SubscriptionPaywallStatus.subscribed) {
      Logs().w("User is not subscribed to a plan that allows IGC");
      return false;
    }

    if (MatrixState.pangeaController.userController.userL2 == null ||
        MatrixState.pangeaController.userController.userL1 == null) {
      Logs().w("User does not have both L1 and L2 languages set");
      return false;
    }

    if (!manual) {
      if (!ToolSetting.autoIGC.enabled) {
        Logs().w("Auto IGC is disabled");
        return false;
      }

      if (_backoffRequest(_lastIgcError, _igcErrorBackoff)) {
        Logs().w("Backing off IGC request due to recent error");
        return false;
      }
    }
    return true;
  }

  /// A tap on the check button after a check has finished (#8193).
  ///
  /// If the learner accepted any of its corrections, the text is no longer
  /// the text that check was made for, so check the text as it is now: a
  /// fresh check with no feedback that keeps the accepted corrections and the
  /// choreo record's steps. The feedback re-run would take those corrections
  /// back first ([rerunWithFeedback]), and the learner would have to accept
  /// every one of them again.
  ///
  /// If they accepted none, the tap says the check missed something, so send
  /// that as feedback and the server asks a stronger model.
  Future<void> recheckWritingAssistance() async {
    if (!igcController.hasAcceptedMatches) {
      return rerunWithFeedback(ChoreoConstants.incorrectCompleteIgcFeedback);
    }

    // requestWritingAssistance runs only from notFetched. Clearing the
    // finished check's matches and text gets there and leaves the composer
    // and the choreo record as they are. Ask first whether a check may go
    // out, so a refused one does not throw the finished check away.
    if (!_mayCheck(manual: true)) return;
    igcController.clear();
    await requestWritingAssistance(manual: true);
  }

  /// Re-runs IGC with user feedback and updates the UI.
  Future<void> rerunWithFeedback(String feedbackText) async {
    // The feedback is about the last check's answer, whose edits fit only the
    // text that check was made for. Take back the corrections already applied
    // so the re-run asks about that text, and its new edits replace them. Sent
    // with the corrections in, the model was shown edits that no longer fit
    // the text and patched only what was left (#9898).
    await igcController.undoAppliedMatches();
    igcController.clearMatches();
    igcController.clearCurrentText();
    MatrixState.pAnyState.closeAllOverlays();
    await _runWritingAssistance(feedbackText: feedbackText);
  }

  Future<void> _runWritingAssistance({String? feedbackText}) async {
    _startLoading();

    feedbackText != null
        ? await igcController.rerunWithFeedback(
            textController.text,
            feedbackText,
          )
        : await igcController.getIGCTextData(textController.text, []);

    if (igcController.openNormalizationMatches.isNotEmpty) {
      await igcController.acceptNormalizationMatches();
    }

    _stopLoading();
  }

  Future<PangeaMessageContentModel> getMessageContent(String message) async {
    // From the text being sent, before the tokens load: the send has already
    // emptied the composer, and the learner may start their next message. The
    // matches left open (neither accepted nor applied) go with the record.
    final record = _choreoRecord ??= ChoreoRecordModel(
      originalText: message,
      choreoSteps: [],
      openMatches: [],
    );
    record.openMatches.addAll(
      igcController.openMatches.map((m) => m.updatedMatch),
    );

    TokensResponseModel? tokensResp;
    final l2LangCode =
        MatrixState.pangeaController.userController.userL2?.langCode;
    final l1LangCode =
        MatrixState.pangeaController.userController.userL1?.langCode;
    if (l1LangCode != null &&
        l2LangCode != null &&
        !_backoffRequest(_lastTokensError, _tokenErrorBackoff)) {
      final res = await TokensRepo.instance
          .get(
            TokensRequestModel(
              fullText: message,
              senderL1: l1LangCode,
              senderL2: l2LangCode,
            ),
          )
          .timeout(
            const Duration(seconds: 10),
            onTimeout: () {
              return Result.error("Token request timed out");
            },
          );

      if (res.isError) {
        _lastTokensError = DateTime.now();
        _tokenErrorBackoff *= 2;
      } else {
        // reset backoff on success
        _tokenErrorBackoff = ChoreoConstants.defaultErrorBackoffSeconds;
      }

      tokensResp = res.isValue ? res.result : null;
    }

    return PangeaMessageContentModel(
      message: message,
      choreo: record,
      tokensSent: tokensResp != null
          ? PangeaMessageTokens(
              tokens: tokensResp.tokens,
              detections: tokensResp.detections,
            )
          : null,
    );
  }

  void clearMatches(Object error) {
    MatrixState.pAnyState.closeAllOverlays();
    igcController.clearMatches();
    errorService.setError(ChoreoError(error));
  }

  void _onUpdateMatch(PangeaMatchState match) {
    textController.setSystemText(igcController.currentText!, EditTypeEnum.igc);

    if (match.updatedMatch.status == PangeaMatchStatusEnum.accepted &&
        match.updatedMatch.isTranslationMatch) {
      JourneyMoments.translationAccepted(room.client);
    }

    switch (match.updatedMatch.status) {
      case PangeaMatchStatusEnum.accepted:
      case PangeaMatchStatusEnum.automatic:
        _record.addRecord(textController.text, match: match.updatedMatch);
        _correctionSteps[match.originalMatch] = _record.choreoSteps.last;
      case PangeaMatchStatusEnum.viewed:
        _record.addRecord(textController.text, match: match.updatedMatch);
      case PangeaMatchStatusEnum.undo:
        final step = _correctionSteps.remove(match.originalMatch);
        if (step == null ||
            !_record.undoCorrection(step, textAfter: textController.text)) {
          ErrorHandler.logError(
            e: StateError('Undid a correction the choreo record does not hold'),
            data: {
              'hasStep': step != null,
              'steps': _record.choreoSteps.length,
            },
          );
        }
      default:
        throw Exception("Unhandled match status: ${match.updatedMatch.status}");
    }

    inputFocus.requestFocus();
    notifyListeners();
  }

  void _onUpdateSuggestion(ActiveSuggestionModel? suggestion) {
    final acceptedChoice = suggestion?.acceptedChoice;
    if (acceptedChoice != null) {
      // Record BEFORE setSystemText so the lazily-created record snapshots
      // pre-suggestion input as originalText; scored as a suggestion use, not
      // as self-written language (#7665). Orchestrator suggestions are
      // deprecated. This stays because a similar assistance flow may replace
      // them, and it must record what it inserts on the choreo record the
      // same way (#9095).
      _record.addSuggestionString(acceptedChoice.text);
      textController.setSystemText(
        acceptedChoice.text,
        EditTypeEnum.suggestion,
      );
      inputFocus.requestFocus();
    }
    notifyListeners();
  }
}
