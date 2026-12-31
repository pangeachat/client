import 'package:fluffychat/routes/chat/choreographer/assistance_state_enum.dart';
import 'package:fluffychat/routes/chat/choreographer/choreographer.dart';
import 'package:fluffychat/widgets/matrix.dart';

/// What the writing-assistance button is before there is text to check, or
/// null when there is text and the learner is subscribed.
///
/// A hint is part of the activity, not of writing help: it shows to every
/// learner, subscribed or not (decided 2026-12-18). It comes before a
/// suggestion, so the lightbulb always reopens a hint that was put away.
AssistanceStateEnum? idleAssistanceState({
  required bool empty,
  required bool subscribed,
  required bool hasHint,
  required bool hasSuggestion,
}) {
  if (empty && hasHint) return AssistanceStateEnum.hinting;
  if (empty && subscribed && hasSuggestion) {
    return AssistanceStateEnum.suggesting;
  }
  if (!subscribed) return AssistanceStateEnum.noSub;
  if (empty) return AssistanceStateEnum.noMessage;
  return null;
}

extension ChoregrapherStateExtension on Choreographer {
  AssistanceStateEnum get assistanceState {
    final subscribed = MatrixState
        .pangeaController
        .subscriptionController
        .showSubscriptionGatedContent;
    final idle = idleAssistanceState(
      empty: currentText.trim().isEmpty,
      subscribed: subscribed,
      hasHint: orchestratorController.hint.value.isNotEmpty,
      hasSuggestion:
          orchestratorController.activeSuggestion?.shuffledChoices.isNotEmpty ??
          false,
    );
    if (idle != null) return idle;

    if (errorService.blockWritingAssistance) {
      return AssistanceStateEnum.error;
    }

    if (igcController.openMatches.isNotEmpty) {
      return AssistanceStateEnum.fetched;
    }

    if (isFetching.value) return AssistanceStateEnum.fetching;
    if (igcController.currentText == null) {
      if (orchestratorController.hasAcceptedSuggestion) {
        return AssistanceStateEnum.suggestionComplete;
      }
      return AssistanceStateEnum.notFetched;
    }
    return AssistanceStateEnum.igcComplete;
  }
}
