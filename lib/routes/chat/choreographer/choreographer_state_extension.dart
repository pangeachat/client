import 'package:fluffychat/routes/chat/choreographer/assistance_state_enum.dart';
import 'package:fluffychat/routes/chat/choreographer/choreographer.dart';
import 'package:fluffychat/widgets/matrix.dart';

extension ChoregrapherStateExtension on Choreographer {
  AssistanceStateEnum get assistanceState {
    final subscribed = MatrixState
        .pangeaController
        .subscriptionController
        .showSubscriptionGatedContent;
    final empty = currentText.trim().isEmpty;

    if (empty &&
        subscribed &&
        orchestratorController.activeSuggestion != null &&
        orchestratorController.activeSuggestion!.shuffledChoices.isNotEmpty) {
      return AssistanceStateEnum.suggesting;
    }
    // A hint is part of the activity, not of writing help: it shows to every
    // learner, subscribed or not (decided 2026-12-18).
    if (empty && orchestratorController.hint.value.isNotEmpty) {
      return AssistanceStateEnum.hinting;
    }
    if (!subscribed) return AssistanceStateEnum.noSub;
    if (empty) return AssistanceStateEnum.noMessage;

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
