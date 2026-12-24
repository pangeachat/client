import 'dart:async';

import 'package:flutter/material.dart';

import 'package:async/async.dart';
import 'package:collection/collection.dart';

import 'package:fluffychat/pangea/common/models/llm_feedback_model.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/routes/chat/choreographer/igc/igc_repo.dart';
import 'package:fluffychat/routes/chat/choreographer/igc/igc_request_model.dart';
import 'package:fluffychat/routes/chat/choreographer/igc/igc_response_model.dart';
import 'package:fluffychat/routes/chat/choreographer/igc/pangea_match_model.dart';
import 'package:fluffychat/routes/chat/choreographer/igc/pangea_match_state_model.dart';
import 'package:fluffychat/routes/chat/choreographer/igc/pangea_match_status_enum.dart';
import 'package:fluffychat/routes/chat/choreographer/igc/span_data_model.dart';
import 'package:fluffychat/widgets/future_loading_dialog.dart';
import 'package:fluffychat/widgets/matrix.dart';

class IgcController {
  final Function(Object) onError;
  final VoidCallback onFetch;

  /// The composer's text as it is now. A check's answer is loaded only while
  /// the composer still holds the text it checked.
  final String Function() composerText;

  final Future<Result<IGCResponseModel>> Function(IGCRequestModel) _fetch;

  /// [fetch] stands in for the network in tests; the app leaves it unset.
  IgcController(
    this.onError,
    this.onFetch, {
    required this.composerText,
    Future<Result<IGCResponseModel>> Function(IGCRequestModel)? fetch,
  }) : _fetch = fetch ?? IgcRepo.instance.get;

  bool _isFetching = false;
  String? _currentText;

  /// Last request made - stored for feedback rerun
  IGCRequestModel? _lastRequest;

  /// Last response received - stored for feedback rerun
  IGCResponseModel? _lastResponse;

  final List<PangeaMatchState> _matches = [];

  StreamController<PangeaMatchState> matchUpdateStream =
      StreamController.broadcast();

  final ValueNotifier<PangeaMatchState?> _activeMatch = ValueNotifier(null);

  ValueNotifier<PangeaMatchState?> get activeMatch => _activeMatch;

  String? get currentText => _currentText;

  List<PangeaMatchState> get matches => _matches;

  List<PangeaMatchState> get sortedMatches => _matches.sorted(
    (a, b) =>
        a.updatedMatch.match.offset.compareTo(b.updatedMatch.match.offset),
  );

  List<PangeaMatchState> get openMatches =>
      _matches.where((m) => m.updatedMatch.status.isOpen).toList();

  bool get hasOpenMatches => openMatches.isNotEmpty;

  /// Whether the learner accepted a correction from the last check. Automatic
  /// fixes do not count: every check applies them again.
  bool get hasAcceptedMatches => _matches.any(
    (m) => m.updatedMatch.status == PangeaMatchStatusEnum.accepted,
  );

  List<PangeaMatchState> get openNormalizationMatches => _matches
      .where(
        (match) =>
            match.updatedMatch.status.isOpen &&
            match.updatedMatch.match.isNormalizationError(),
      )
      .toList();

  IGCRequestModel _igcRequest(
    String text,
    List<PreviousMessage> prevMessages,
  ) => IGCRequestModel(
    fullText: text,
    userId: MatrixState.pangeaController.userController.client.userID!,
    enableIGC: true,
    enableIT: true,
    prevMessages: prevMessages,
  );

  /// True once [dispose] has run. A writing assistance run that resolves after
  /// the user closed the chat still holds a reference to this controller, so
  /// every entry point it can reach has to decline rather than act.
  bool get isDisposed => matchUpdateStream.isClosed;

  void dispose() {
    matchUpdateStream.close();
    _activeMatch.dispose();
  }

  void clear() {
    _isFetching = false;
    _currentText = null;
    _lastRequest = null;
    _lastResponse = null;
    clearMatches();
    MatrixState.pAnyState.closeAllOverlays();
  }

  void clearMatches() {
    _matches.clear();
    clearMatchToShow();
  }

  void clearCurrentText() => _currentText = null;

  /// Set the active match to the provided [match], if valid
  void setMatchToShow(PangeaMatchState match) {
    if (!_matches.any((m) => m == match)) {
      throw "showMatch called with invalid match";
    }

    _setActiveMatch(match);
  }

  /// Set the active match to the next valid match, if present
  void showNextMatchToShow() {
    final match = openMatches.firstOrNull ?? _matches.firstOrNull;
    if (match == null) {
      throw "Show next match called without next valid match";
    }

    _setActiveMatch(match);
  }

  void clearMatchToShow() => _setActiveMatch(null);

  void _setActiveMatch(PangeaMatchState? match) {
    if (match?.updatedMatch.status == PangeaMatchStatusEnum.open) {
      updateMatchStatus(match!, PangeaMatchStatusEnum.viewed);
    }
    _activeMatch.value = match;
  }

  /// The match under a tap on the input field, where [fieldOffset] is the
  /// caret position the field reports.
  PangeaMatchState? getMatchAtFieldOffset(int fieldOffset) {
    final text = _currentText;
    if (text == null) return null;
    final offset = graphemeIndexOfFieldOffset(
      text: text,
      autocorrected: sortedMatches
          .where(
            (m) => m.updatedMatch.status == PangeaMatchStatusEnum.automatic,
          )
          .map((m) => m.updatedMatch.match),
      fieldOffset: fieldOffset,
    );
    return matches.firstWhereOrNull(
      (match) => match.updatedMatch.match.isOffsetInMatchSpan(offset),
    );
  }

  /// Converts a caret position in the input field to a grapheme index into
  /// [text]. The field counts UTF-16 units of the text as drawn, and
  /// `PangeaTextController` draws each auto-applied correction as a widget
  /// that counts as a single unit, so every [autocorrected] span (sorted by
  /// offset) before the caret shifts it.
  @visibleForTesting
  static int graphemeIndexOfFieldOffset({
    required String text,
    required Iterable<SpanData> autocorrected,
    required int fieldOffset,
  }) {
    final chars = text.characters;
    int textOffset = fieldOffset;
    for (final span in autocorrected) {
      if (span.length == 0) continue;
      if (chars.take(span.offset).toString().length >= textOffset) break;
      textOffset +=
          chars.skip(span.offset).take(span.length).toString().length - 1;
    }
    final prefixEnd = textOffset.clamp(0, text.length);
    return text.substring(0, prefixEnd).characters.length +
        textOffset -
        prefixEnd;
  }

  void setSpanData(PangeaMatchState matchState, SpanData spanData) {
    final openMatch = openMatches.firstWhereOrNull(
      (m) => m.originalMatch == matchState.originalMatch,
    );

    matchState.setMatch(spanData);
    _matches.remove(openMatch);
    _matches.add(matchState);
  }

  void updateMatchStatus(PangeaMatchState match, PangeaMatchStatusEnum status) {
    if (isDisposed) return;

    final PangeaMatchState currentMatch = _matches.firstWhere(
      (m) => m.originalMatch == match.originalMatch,
      orElse: () => throw StateError('No match found while updating match.'),
    );

    final selectedChoice = match.updatedMatch.match.selectedChoice;

    match.setStatus(status);
    if (status == PangeaMatchStatusEnum.undo) {
      match.resetChoices();
    }

    _matches.remove(currentMatch);
    _matches.add(match);

    switch (status) {
      case PangeaMatchStatusEnum.accepted:
      case PangeaMatchStatusEnum.automatic:
        if (selectedChoice == null) {
          throw ArgumentError('acceptMatch called with a null selectedChoice.');
        }
        _applyReplacement(
          match.updatedMatch.match.offset,
          match.updatedMatch.match.length,
          selectedChoice.value,
        );
      case PangeaMatchStatusEnum.undo:
        final selectedValue = selectedChoice?.value;
        if (selectedValue == null) {
          throw StateError(
            'Cannot update match without a selectedChoice value.',
          );
        }

        final currentOffset = match.updatedMatch.match.offset;
        final currentLength = match.updatedMatch.match.length;
        final replacement = match.originalMatch.match.errorSpan;

        _applyReplacement(currentOffset, currentLength, replacement);
      case PangeaMatchStatusEnum.open:
      case PangeaMatchStatusEnum.viewed:
        break;
    }
    matchUpdateStream.add(match);
  }

  Future<void> acceptNormalizationMatches() =>
      _updateAndWait(openNormalizationMatches, (match) {
        match.selectBestChoice();
        updateMatchStatus(match, PangeaMatchStatusEnum.automatic);
      });

  /// Takes back every correction applied to the checked text, accepted or
  /// automatic, so the text is again the one the last check was made for.
  /// A feedback re-run asks about that text: its feedback carries the last
  /// answer, and that answer's edits only fit the text it was made for
  /// (#9898).
  Future<void> undoAppliedMatches() => _updateAndWait(
    _matches
        .where(
          (m) =>
              m.updatedMatch.status == PangeaMatchStatusEnum.accepted ||
              m.updatedMatch.status == PangeaMatchStatusEnum.automatic,
        )
        .toList(),
    (match) => updateMatchStatus(match, PangeaMatchStatusEnum.undo),
  );

  /// Runs [update] on each of [matches] and waits until the choreographer has
  /// heard about every one, so the composer holds the result on return.
  Future<void> _updateAndWait(
    List<PangeaMatchState> matches,
    void Function(PangeaMatchState) update,
  ) async {
    if (isDisposed) return;
    if (matches.isEmpty) return;

    final expectedSpans = matches.map((m) => m.originalMatch).toSet();
    final completer = Completer<void>();

    int completedCount = 0;

    late final StreamSubscription<PangeaMatchState> sub;
    sub = matchUpdateStream.stream.listen((match) {
      if (expectedSpans.remove(match.originalMatch)) {
        completedCount++;
        if (completedCount >= matches.length) {
          completer.complete();
          sub.cancel();
        }
      }
    });

    try {
      matches.forEach(update);

      // If no updates arrive (edge case), auto-timeout after a short delay
      Future.delayed(const Duration(seconds: 1), () {
        if (!completer.isCompleted) {
          completer.complete();
          sub.cancel();
        }
      });
    } catch (e, s) {
      ErrorHandler.logError(
        e: e,
        s: s,
        data: {"currentTextLength": currentText?.length},
      );
      if (!completer.isCompleted) completer.complete();
    }

    return completer.future;
  }

  /// Applies a text replacement to [_currentText] and adjusts match offsets.
  ///
  /// Called internally when a correction is accepted or undone.
  void _applyReplacement(int offset, int length, String replacement) {
    if (_currentText == null) {
      throw StateError('_applyReplacement called with null _currentText');
    }

    final start = _currentText!.characters.take(offset);
    final end = _currentText!.characters.skip(offset + length);
    final updatedText = start + replacement.characters + end;
    _currentText = updatedText.toString();

    final lengthOffset = replacement.characters.length - length;

    for (final matchState in _matches) {
      final match = matchState.updatedMatch.match;
      final updatedMatch = match.copyWith(
        fullText: _currentText,
        offset: match.offset > offset
            ? match.offset + lengthOffset
            : match.offset,
        length: match.offset == offset && match.length == length
            ? replacement.characters.length
            : match.length,
      );
      matchState.setMatch(updatedMatch);
    }
  }

  Future<void> getIGCTextData(
    String text,
    List<PreviousMessage> prevMessages,
  ) async {
    if (text.isEmpty) return clear();
    if (_isFetching) return;

    final request = _igcRequest(text, prevMessages);
    await fetchIGC(request);
  }

  /// Re-runs IGC with user feedback about the previous response.
  /// Returns true if feedback was submitted, false if no previous data.
  Future<bool> rerunWithFeedback(String text, String feedbackText) async {
    final lastResponse = _lastResponse;
    final lastRequest = _lastRequest;
    final currentText = _currentText;

    debugPrint('rerunWithFeedback called with: $feedbackText');
    debugPrint('_lastRequest: $lastRequest, _lastResponse: $lastResponse');
    if (lastRequest == null || lastResponse == null) {
      ErrorHandler.logError(
        e: StateError(
          'rerunWithFeedback called without prior request/response',
        ),
        data: {
          'hasLastRequest': lastRequest != null,
          'hasLastResponse': lastResponse != null,
          'currentTextLength': currentText?.length,
        },
      );
      return false;
    }
    if (_isFetching) {
      debugPrint('rerunWithFeedback: already fetching, returning false');
      return false;
    }

    // Create feedback containing the original response
    final feedback = LLMFeedbackModel<IGCResponseModel>(
      feedback: feedbackText,
      content: lastResponse,
      contentToJson: (r) => r.toJson(),
    );

    // Clear existing matches and state
    clearMatches();

    // Create request with feedback attached
    final requestWithFeedback = lastRequest.copyWithFeedback([feedback], text);
    debugPrint(
      'requestWithFeedback.feedback.length: ${requestWithFeedback.feedback.length}',
    );
    debugPrint('requestWithFeedback.hashCode: ${requestWithFeedback.hashCode}');
    debugPrint('_lastRequest.hashCode: ${lastRequest.hashCode}');
    debugPrint('Calling IgcRepo.get...');
    return fetchIGC(requestWithFeedback);
  }

  @visibleForTesting
  Future<bool> fetchIGC(IGCRequestModel request) async {
    _isFetching = true;
    _lastRequest = request;

    final res = await _fetch(request).timeout(
      const Duration(seconds: 10),
      onTimeout: () {
        return Result.error(
          TimeoutException(
            request.feedback.isNotEmpty
                ? 'IGC feedback request timed out'
                : 'IGC request timed out',
          ),
        );
      },
    );

    if (res.isError) {
      debugPrint('IgcRepo.get error: ${res.asError}');
      onError(res.error!);
      clear();
      return false;
    }

    debugPrint('IgcRepo.get success, calling onFetch');
    onFetch();

    if (!_isFetching) return false;
    _isFetching = false;

    // Corrections are placed in the text that was checked. Applied after the
    // learner typed on, they would write that text back over the new typing
    // (#9877); the next pause or send checks the text as it is.
    if (composerText() != request.fullText) return false;

    return loadResponse(res.result!, checkedText: request.fullText);
  }

  /// Loads [response]'s matches into [checkedText], the composer's text as
  /// sent: the server answers with a trimmed copy, and a correction must keep
  /// the learner's surrounding spaces. Returns false for other text.
  @visibleForTesting
  bool loadResponse(IGCResponseModel response, {String? checkedText}) {
    final checked = response.originalInput;
    final text = checkedText ?? checked;
    final start = text.indexOf(checked);
    if (start < 0 ||
        text.substring(0, start).trim().isNotEmpty ||
        text.substring(start + checked.length).trim().isNotEmpty) {
      ErrorHandler.logError(
        e: StateError('IGC response is about other text than was checked'),
        // The lengths, never the text: learner content stays out of Sentry.
        data: {'sentLength': text.length, 'checkedLength': checked.length},
      );
      return false;
    }
    final lead = text.substring(0, start).characters.length;

    _lastResponse = response;
    _currentText = text;
    for (final match in response.matches) {
      final placed = PangeaMatch(
        match: match.match.copyWith(
          offset: match.match.offset + lead,
          fullText: text,
        ),
        status: match.status,
      );
      final matchState = PangeaMatchState(
        match: placed.match,
        status: PangeaMatchStatusEnum.open,
        original: placed,
      );
      _matches.add(matchState);
    }
    return true;
  }
}
