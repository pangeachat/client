import 'dart:async';

import 'package:flutter/foundation.dart';

import 'package:collection/collection.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/activity_sessions/activity_mode.dart';
import 'package:fluffychat/features/activity_sessions/activity_plan_model.dart';
import 'package:fluffychat/features/activity_sessions/activity_plan_repo.dart';
import 'package:fluffychat/features/activity_sessions/activity_roles_room_extension.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/routes/chat/choreographer/activity_orchestrator/active_suggestion_model.dart';
import 'package:fluffychat/routes/chat/choreographer/activity_orchestrator/orchestrator_awarded_goals.dart';
import 'package:fluffychat/routes/chat/choreographer/activity_orchestrator/orchestrator_output.dart';
import 'package:fluffychat/routes/chat/choreographer/activity_orchestrator/orchestrator_role_suggestions.dart';
import 'package:fluffychat/routes/chat/choreographer/activity_orchestrator/orchestrator_room_extension.dart';
import 'package:fluffychat/routes/chat/choreographer/activity_orchestrator/orchestrator_suggestion.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';
import 'package:fluffychat/utils/matrix_sdk_extensions/filtered_timeline_extension.dart';

class OrchestratorController {
  final Room room;

  OrchestratorController({required this.room}) {
    _seenAwardIds.addAll(_awardIdsInState());
    _setOrchestratorOutputSubscription();
    _setGoalCompletionSubscription();
    _setInitialSuggestion();
    // After an app restart the plan lands later than the chat opens, and no
    // room state event says so: read the goals and the hint again when it
    // does.
    ActivityPlanRepo.instance.addListener(_onPlanChanged);
    _readHint();
  }

  late final StreamSubscription _orchestratorOutputSubscription;
  late final StreamSubscription _goalCompletionSubscription;

  final StreamController<ActiveSuggestionModel?> suggestionStream =
      StreamController<ActiveSuggestionModel?>.broadcast();

  final StreamController<Set<ActivityRoleGoal>> goalCompletionStream =
      StreamController<Set<ActivityRoleGoal>>.broadcast();

  ActiveSuggestionModel? _activeSuggestion;

  /// The award ids already announced, as the room's state names them. Kept
  /// as ids, not goals: a goal's wording can change under an open chat (a
  /// fresh plan, a translation landing), and a goal compared by its wording
  /// would then look newly earned. Read from the state when the chat opens,
  /// which needs no plan, so what was earned before is never celebrated.
  final Set<String> _seenAwardIds = {};

  List<String> _awardIdsInState() {
    final key = room.ownAwardKey;
    final awarded = room.orchestratorAwardedGoals;
    return [
      ...?(key == null ? null : awarded.awards[key]),
      ...awarded.legacyFlatGoalIds,
    ];
  }

  void _onPlanChanged() {
    if (_disposed) return;
    // A goal earned while the plan was still loading could not be read then.
    _onGoalCompletionEvent();
    _readHint();
  }

  /// What is still missing from the learner's current goal, as the
  /// orchestrator last put it (#10084); empty when it has said nothing, the
  /// goal has no progress, or the learner's part is over.
  final ValueNotifier<String> hint = ValueNotifier('');

  /// Ticks when the room's awards or progress change, for what shows them
  /// and does not otherwise rebuild: the header's diamonds and the open goal
  /// list.
  final ValueNotifier<int> awardedGoalsVersion = ValueNotifier(0);

  bool _disposed = false;

  /// Whether the hint strip opens for [hint]: only for the goal the header
  /// shows. While an earned goal is still being celebrated the next goal's
  /// hint waits, so the header and the message bar never name different
  /// goals.
  static bool hintShows({
    required String hint,
    required String? shownGoalId,
    required String? currentGoalId,
  }) => hint.isNotEmpty && shownGoalId == currentGoalId;

  void _readHint() {
    if (_disposed) return;
    final goal = room.hasCompletedRole ? null : room.currentGoal;
    hint.value = hintOf(goal == null ? null : room.ownGoalProgress(goal));
  }

  /// The hint a goal's stored progress carries: none for a goal with no
  /// progress stored, or a quick one ([GoalProgress.hasBar]).
  static String hintOf(GoalProgress? progress) =>
      progress == null || !progress.hasBar ? '' : progress.hint;

  ActiveSuggestionModel? get activeSuggestion => _activeSuggestion;

  bool get hasAcceptedSuggestion => _activeSuggestion?.acceptedChoice != null;

  void _log(String message) => Logs().w("[Orchestrator] $message");

  void dispose() {
    _orchestratorOutputSubscription.cancel();
    _goalCompletionSubscription.cancel();
    _disposed = true;
    ActivityPlanRepo.instance.removeListener(_onPlanChanged);
    awardedGoalsVersion.dispose();
    suggestionStream.close();
    goalCompletionStream.close();
    hint.dispose();
  }

  /// A room whose mode has no suggestions (a discussion, where every student
  /// holds the same role) never looks one up.
  bool get _offersSuggestions => room.activityMode?.offersSuggestions ?? true;

  Future<void> _setInitialSuggestion() async {
    if (!_offersSuggestions) return;
    final timeline = await room.getTimeline();
    for (final event in timeline.events) {
      if (event.type == PangeaEventTypes.orchestratorOutput) {
        _onOrchestratorOutputEvent(event);
        break;
      }
    }
  }

  void _setActiveSuggestion(ActiveSuggestionModel? update) {
    _activeSuggestion = update;
    if (!suggestionStream.isClosed) {
      suggestionStream.add(update);
    }
  }

  void _setOrchestratorOutputSubscription() {
    _orchestratorOutputSubscription = room.client.onSync.stream.listen(
      _onRoomTimelineUpdate,
    );
  }

  void _onRoomTimelineUpdate(SyncUpdate update) {
    final events = update.rooms?.join?[room.id]?.timeline?.events;
    if (events == null) return;
    for (final event in events) {
      if (event.type == PangeaEventTypes.orchestratorOutput) {
        _onOrchestratorOutputEvent(event);
      }
    }
  }

  Future<void> _onOrchestratorOutputEvent(MatrixEvent event) async {
    if (!_offersSuggestions) return;
    try {
      final output = OrchestratorOutput.fromJson(event.content);

      final roleId = room.ownRole?.id;
      if (roleId == null) {
        _log("User does not have roleID in room ${room.id}");
        return;
      }

      // Re-fire (choreo#2761): fresh outputs replace the active suggestion —
      // except mid-interaction; a tapped card is never yanked from the user.
      if (_activeSuggestion?.selectedChoice != null) {
        _log(
          "Received orchestrator output while a choice is selected, ignoring",
        );
        return;
      }

      // The orchestrator output is sent by the bot, so its sender identifies the
      // bot for excluding bot messages (e.g. a participant-mode reply) and the
      // bot's own role.
      final botUserId = event.senderId;
      final timeline = await room.getTimeline();
      // Staleness key (choreo#2761 rule 6): the latest visible message of ANY
      // sender — recency against the timeline decides, never arrival order.
      final latestMessage = timeline.events.firstWhereOrNull(
        (e) => e.type == EventTypes.Message && e.isVisibleInGui,
      );
      final latestHumanMessage = timeline.events.firstWhereOrNull(
        (e) =>
            e.type == EventTypes.Message &&
            e.isVisibleInGui &&
            e.senderId != botUserId,
      );
      final humanRoleCount =
          room.assignedRoles?.values
              .map((r) => r.userId)
              .where((userId) => userId != botUserId)
              .toSet()
              .length ??
          0;

      // A stale output decides nothing — keep whatever is showing.
      if (output.basedOnEventId != latestMessage?.eventId) {
        _log("Received stale orchestrator output, ignoring");
        return;
      }

      final suggestion = suggestionToShow(
        output: output,
        ownRoleId: roleId,
        currentUserId: room.client.userID,
        latestMessageEventId: latestMessage?.eventId,
        latestHumanMessageSenderId: latestHumanMessage?.senderId,
        humanRoleCount: humanRoleCount,
      );

      // Null clears on purpose — otherwise a chip from an earlier turn would
      // linger after an output that carries no bucket for this role.
      _setActiveSuggestion(
        suggestion == null
            ? null
            : ActiveSuggestionModel(
                suggestion: suggestion,
                basedOnEventId: output.basedOnEventId,
                goalCompletion: output.goalCompletion,
              ),
      );
    } catch (e, s) {
      ErrorHandler.logError(e: e, s: s, data: event.content);
    }
  }

  /// Pure turn-based decision: the suggestion bucket (if any) to show the
  /// current user for an orchestrator output, or null if they should not be
  /// prompted. Extracted from [_onOrchestratorOutputEvent] for unit testing.
  ///
  /// The orchestrator re-fires on every message (choreo#2761), so outputs are
  /// legitimately based on bot replies too; the recommendation goes to the
  /// responder, not the speaker:
  /// - multi-human (>= 2 human roles): prompt the user who did NOT send the
  ///   latest human message — after A's message B is prompted; after B's, A.
  /// - single-human (participant mode, bot holds a role): prompt the lone human
  ///   whenever a fresh own-role bucket exists — after their own message, after
  ///   the bot's reply, and on the bot's turn-0 opener before they have spoken
  ///   (#7703; under v2 the sender's own role is omitted and empty buckets are
  ///   dropped, so a surviving own-role bucket already means it is their turn).
  /// Stale outputs — not based on the latest visible message of ANY sender —
  /// are dropped (the caller also checks this before deciding to clear).
  @visibleForTesting
  static OrchestratorRoleSuggestions? suggestionToShow({
    required OrchestratorOutput output,
    required String ownRoleId,
    required String? currentUserId,
    required String? latestMessageEventId,
    required String? latestHumanMessageSenderId,
    required int humanRoleCount,
  }) {
    final roleSuggestion = output.suggestionsByRoleId(ownRoleId).firstOrNull;
    if (roleSuggestion == null) return null;

    if (output.basedOnEventId != latestMessageEventId) return null;

    final isMultiHumanActivity = humanRoleCount >= 2;
    final currentUserSpokeLast = latestHumanMessageSenderId == currentUserId;
    // Single-human: reaching here already means a fresh own-role bucket exists
    // (the guards above), and under v2 the sender's own role is omitted from
    // outputs — so a surviving own-role bucket means it is the human's turn.
    // Prompt regardless of whether they have spoken yet, so the bot's turn-0
    // opener gets a chip too (#7703). Multi-human still prompts the responder.
    final shouldPrompt = isMultiHumanActivity ? !currentUserSpokeLast : true;
    return shouldPrompt ? roleSuggestion : null;
  }

  static const _goalStateTypes = {
    PangeaEventTypes.orchestratorAwardedGoals,
    PangeaEventTypes.activityRole,
    PangeaEventTypes.activityPlan,
  };

  void _setGoalCompletionSubscription() {
    _goalCompletionSubscription = room.client.onRoomState.stream
        .where((s) => s.roomId == room.id)
        .listen((s) {
          // The goal and its hint change with an award, a role taken or a
          // part finished, and the plan; no other state event touches them.
          if (!_goalStateTypes.contains(s.state.type)) return;
          _readHint();
          if (s.state.type == PangeaEventTypes.orchestratorAwardedGoals) {
            awardedGoalsVersion.value++;
            _onGoalCompletionEvent();
          }
        });
  }

  void _onGoalCompletionEvent() {
    final key = room.ownAwardKey;
    if (key == null) return;
    final awarded = room.orchestratorAwardedGoals;
    final earned = <ActivityRoleGoal>{};
    // Without the plan no goal is read here, and its award stays unseen
    // until the plan lands.
    for (final goal in room.ownCompletedGoals) {
      final awardId = awarded.awardedIdForRole(
        key,
        goal.id,
        goalSlug: goal.goalSlug,
      );
      if (awardId != null && _seenAwardIds.add(awardId)) earned.add(goal);
    }
    if (earned.isNotEmpty && !goalCompletionStream.isClosed) {
      goalCompletionStream.add(earned);
    }
  }

  void clearSuggestionState() {
    _setActiveSuggestion(null);
  }

  void resetSuggestionState() {
    final activeSuggestion = _activeSuggestion;
    if (activeSuggestion == null) return;
    _setActiveSuggestion(
      ActiveSuggestionModel(
        suggestion: activeSuggestion.suggestion,
        basedOnEventId: activeSuggestion.basedOnEventId,
        goalCompletion: activeSuggestion.goalCompletion,
      ),
    );
  }

  void selectChoice(OrchestratorSuggestion choice) {
    final activeSuggestion = _activeSuggestion;
    if (activeSuggestion == null) {
      throw StateError("Cannot select choice without active suggestion");
    }

    if (!activeSuggestion.suggestion.suggestions.contains(choice)) {
      throw StateError("Invalid choice selection");
    }

    final update = choice.type == OrchestratorSuggestionType.best
        ? activeSuggestion.copyWith(
            selectedChoice: choice,
            acceptedChoice: choice,
          )
        : activeSuggestion.copyWith(selectedChoice: choice);

    _setActiveSuggestion(update);
  }
}
