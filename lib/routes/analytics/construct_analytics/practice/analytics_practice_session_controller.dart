import 'dart:async';
import 'dart:collection';
import 'dart:math';

import 'package:flutter/foundation.dart';

import 'package:async/async.dart' show Result;
import 'package:sentry_flutter/sentry_flutter.dart';

import 'package:fluffychat/features/analytics/construct_type_enum.dart';
import 'package:fluffychat/features/analytics/constructs_model.dart';
import 'package:fluffychat/features/analytics_data/analytics_data_service.dart';
import 'package:fluffychat/features/quests/quest_objectives_loader.dart';
import 'package:fluffychat/features/quests/quests_client_extension.dart';
import 'package:fluffychat/pangea/common/network/requests.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/analytics_practice_constants.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/analytics_practice_data_service.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/analytics_practice_session_model.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/analytics_practice_session_repo.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/practice_session_xp.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/practice_skills_store.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/vocab_audio_practice_exercise_generator.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/vocab_emoji_practice_exercise_generator.dart';
import 'package:fluffychat/routes/chat/toolbar/practice_exercises/message_practice_exercise_request.dart';
import 'package:fluffychat/routes/chat/toolbar/practice_exercises/practice_exercise_model.dart';
import 'package:fluffychat/routes/chat/toolbar/practice_exercises/practice_exercise_type_enum.dart';
import 'package:fluffychat/routes/chat/toolbar/practice_exercises/practice_generation_repo.dart';
import 'package:fluffychat/routes/chat/toolbar/practice_exercises/practice_target.dart';
import 'package:fluffychat/widgets/future_loading_dialog.dart';
import 'package:fluffychat/widgets/matrix.dart';

class _PracticeQueueEntry {
  final MessagePracticeExerciseRequest request;
  final Completer<MultipleChoicePracticeExerciseModel?> completer;

  _PracticeQueueEntry({required this.request, required this.completer});
}

class PracticeSessionController {
  PracticeSessionController({
    this.makeExercise = PracticeRepo.getPracticeExercise,
  });

  /// Makes one exercise; a test passes its own.
  @visibleForTesting
  final Future<Result<PracticeExerciseModel>> Function(
    MessagePracticeExerciseRequest req, {
    required Map<String, dynamic> messageInfo,
  })
  makeExercise;

  AnalyticsPracticeSessionModel? session;
  bool isLoadingSession = false;
  Object? sessionError;

  final Queue<_PracticeQueueEntry> _queue = Queue();

  /// The session's exercises not started on yet, in order.
  final Queue<MessagePracticeExerciseRequest> _waiting = Queue();

  /// Bumped whenever the session's words are picked again, so a pick or an
  /// exercise load still in flight for the words it replaced is dropped
  /// rather than landing in the new session.
  int _generation = 0;

  /// Why an exercise of this session failed to load, for a session none of
  /// whose exercises did. A failure is kept over a lack of material, which
  /// trying again cannot help.
  (Object, StackTrace)? _loadError;

  void clear() {
    _generation++;
    _queue.clear();
    _waiting.clear();
    _loadError = null;
  }

  void _keepLoadError(Object e, StackTrace s) {
    if (_loadError == null || _loadError!.$1 is InsufficientDataException) {
      _loadError = (e, s);
    }
  }

  /// No exercise loaded. Offline, what is missing is data
  /// saved on this device, which only being online can add.
  Never _throwNothingLoaded(AnalyticsPracticeSessionModel session) {
    final error = _loadError;
    if (session.offline || error == null) {
      throw InsufficientDataException(offline: session.offline);
    }
    Error.throwWithStackTrace(error.$1, error.$2);
  }

  List<MessagePracticeExerciseRequest> get exerciseRequests =>
      session?.exerciseRequests ?? [];

  List<OneConstructUse> get bonusUses => session?.state.bonusUses ?? [];

  double get progress => session?.progress ?? 0;

  void updateElapsedTime(int seconds) {
    session?.setElapsedSeconds(seconds);
  }

  void addHint(OneConstructUse use) => session?.addHint(use);

  void addMissed(Iterable<OneConstructUse> uses) => session?.addMissed(uses);

  void completeExercise() {
    session?.completeExercise();
  }

  void skipExercise() {
    session?.incrementSkippedActivities();
  }

  List<OneConstructUse> ownUses(List<OneConstructUse> uses) =>
      session?.ownUses(uses) ?? uses;

  void submitAnswer(List<OneConstructUse> uses) {
    session?.submitAnswer(uses);
  }

  /// Pick the session's words. Returns false when a later pick superseded
  /// this one.
  Future<bool> startSession(
    ConstructTypeEnum type, {
    String? missionId,
    String? activityRoomId,
    Set<PracticeExerciseTypeEnum> vocabTypes = PracticeSkillsStore.vocabTypes,
    Set<PracticeExerciseTypeEnum> grammarTypes =
        PracticeSkillsStore.grammarTypes,
    int size = AnalyticsPracticeConstants.practiceGroupSize,
  }) async {
    clear();
    final generation = _generation;
    try {
      isLoadingSession = true;
      sessionError = null;
      session = null;
      earnedXp = null;

      final l1 = MatrixState.pangeaController.userController.userL1;
      final l2 = MatrixState.pangeaController.userController.userL2;
      if (l1 == null || l2 == null) throw Exception('Languages not set');
      final picked = await AnalyticsPracticeSessionRepo.get(
        type,
        l1,
        l2,
        missionId: missionId,
        activityRoomId: activityRoomId,
        vocabTypes: vocabTypes,
        grammarTypes: grammarTypes,
        size: size,
      );
      if (generation != _generation) return false;
      session = picked;
    } catch (e, s) {
      // silent-ok: a later pick replaced this one; its error is moot.
      if (generation != _generation) return false;
      if (e is! UnsubscribedException && e is! InsufficientDataException) {
        ErrorHandler.logError(e: e, s: s, data: {});
      }
      session = null;
      sessionError = e;
    } finally {
      if (generation == _generation) isLoadingSession = false;
    }
    return true;
  }

  /// Deal the session's words for other start page chips; any exercise
  /// already loading is dropped.
  void dealVocabTypes(Set<PracticeExerciseTypeEnum> vocabTypes) {
    final current = session;
    if (current == null) return;
    clear();
    session = current.withVocabTypes(vocabTypes);
  }

  /// Share the grammar session's targets for other start page tiles; any
  /// exercise already loading is dropped.
  void dealGrammarTypes(Set<PracticeExerciseTypeEnum> types) {
    final current = session;
    if (current == null) return;
    clear();
    session = current.withGrammarTypes(types);
  }

  /// Give the session another number of exercises; any exercise already
  /// loading is dropped.
  void resize(int size) {
    final current = session;
    if (current == null) return;
    clear();
    session = current.withSize(size);
  }

  Future<void> completeSession() async {
    session?.finishSession();
  }

  /// What the finished session's XP did; null until [measureEarnedXp] runs.
  Future<PracticeSessionXp>? earnedXp;

  /// Reads back what the finished session earned. Call once every use it
  /// recorded, bonuses included, has been written to [analytics].
  void measureEarnedXp(AnalyticsDataService analytics, String language) {
    final session = this.session;
    if (session == null) return;
    earnedXp = _measureEarnedXp(analytics, language, session);
  }

  Future<PracticeSessionXp> _measureEarnedXp(
    AnalyticsDataService analytics,
    String language,
    AnalyticsPracticeSessionModel session,
  ) async {
    try {
      final missionId = session.missionId;
      // A Mission no joined course carries any more (one since left) has no
      // meter to have moved, so it gets no Mission line.
      final mission = missionId == null
          ? null
          : await MatrixState.pangeaController.matrixState.client
                .joinedMissionGroup(missionId);
      return PracticeSessionXp.measure(
        sessionUses: session.state.recordedUses,
        missedUses: session.state.missedUses,
        accuracyBonus: session.state.earnsAccuracyBonus,
        speedBonus: session.earnsTimeBonus,
        learnerUses: await analytics.getUses(language),
        blocked: analytics.blockedConstructs,
        // The words the Mission's total counts: every joined course's for it,
        // not only this one's (`CanDoTotals`).
        missionLemmas: mission == null
            ? null
            : {
                ...mission.creditedLemmas,
                ...QuestObjectivesLoader.sharedProgression.value.totals.wordsOf(
                  mission.objective.id,
                ),
              },
      );
    } catch (e, s) {
      ErrorHandler.logError(
        e: e,
        s: s,
        data: {'language': language, 'missionId': session.missionId},
      );
      rethrow;
    }
  }

  Future<MultipleChoicePracticeExerciseModel?> _initExerciseData(
    Future Function(PracticeTarget) onSkip,
    Future Function(MultipleChoicePracticeExerciseModel) onFetch,
  ) async {
    final requests = exerciseRequests;
    final generation = _generation;
    for (var i = 0; i < requests.length; i++) {
      try {
        final req = requests[i];
        final res = await _fetchExercise(req, onFetch);
        // The words were picked again while this loaded; the new pick fills
        // the queue with its own.
        if (generation != _generation) return null;
        _waiting.addAll(requests.skip(i + 1));
        _fillExerciseQueue(onSkip, onFetch);
        return res;
      } catch (e, s) {
        // silent-ok: a skip would count against the session that replaced it.
        if (generation != _generation) return null;
        _keepLoadError(e, s);
        await onSkip(requests[i].target);
        // Try next request
        continue;
      }
    }
    return null;
  }

  /// Starts making the next exercises, up to
  /// [AnalyticsPracticeConstants.exercisesAhead] ready or on their way, and
  /// near the end no more than the session needs with a few spares.
  void _fillExerciseQueue(
    Future Function(PracticeTarget) onSkip,
    Future Function(MultipleChoicePracticeExerciseModel) onFetch,
  ) {
    final generation = _generation;
    final ahead = min(
      AnalyticsPracticeConstants.exercisesAhead,
      // Less the one about to be on screen.
      (session?.exercisesLeft ?? 0) -
          1 +
          AnalyticsPracticeConstants.errorBufferSize,
    );
    while (_queue.length < ahead && _waiting.isNotEmpty) {
      final request = _waiting.removeFirst();
      final completer = Completer<MultipleChoicePracticeExerciseModel?>();
      _queue.add(_PracticeQueueEntry(request: request, completer: completer));
      _fetchExercise(request, onFetch)
          .then((exercise) {
            exercise != null
                ? completer.complete(exercise)
                : completer.complete(null);
          })
          .catchError((Object e, StackTrace s) async {
            if (generation == _generation) _keepLoadError(e, s);
            completer.complete(null);
            // A skip would count against the session that replaced this one.
            if (generation == _generation) await onSkip(request.target);
            return null;
          });
    }
  }

  Future<MultipleChoicePracticeExerciseModel?> _fetchExercise(
    MessagePracticeExerciseRequest req,
    Future Function(MultipleChoicePracticeExerciseModel) onFetch,
  ) {
    final generation = _generation;
    return loadUsable(
      req,
      _generateExercise,
      onFetch,
      isCurrent: () => generation == _generation,
    );
  }

  /// How many of a word's messages a listening exercise tries. Each may cost
  /// a new audio request, and the learner may be waiting.
  static const int _maxListeningMessages = 3;

  /// The exercise for [req], generated and with what it shows loaded by
  /// [onFetch]. A listening exercise whose message cannot be used tries the
  /// word's other messages, then becomes a meaning exercise for the word
  /// (practice-exercises.instructions.md, "Loading"). Once [isCurrent] is
  /// false the session was replaced, so nothing more is tried.
  @visibleForTesting
  static Future<MultipleChoicePracticeExerciseModel> loadUsable(
    MessagePracticeExerciseRequest req,
    Future<MultipleChoicePracticeExerciseModel> Function(
      MessagePracticeExerciseRequest,
    )
    generate,
    Future Function(MultipleChoicePracticeExerciseModel) onFetch, {
    required bool Function() isCurrent,
  }) async {
    final unusable = <String>{};
    var request = req;
    for (var tried = 1; ; tried++) {
      final exercise = await generate(request);
      try {
        await onFetch(exercise);
        return exercise;
      } on UnusableListeningMessageException catch (e, s) {
        // The learner just sees another exercise, so say why, once a session.
        ErrorHandler.logErrorOnce(
          key: 'listening_message_${e.reason}',
          e: e,
          s: s,
          data: {'language': req.userL2, 'tried': tried},
          level: SentryLevel.warning,
        );
        if (!isCurrent()) rethrow;
        final eventId = exercise is VocabAudioPracticeExerciseModel
            ? exercise.eventId
            : null;
        if (eventId != null) unusable.add(eventId);
        request = eventId == null || tried >= _maxListeningMessages
            ? VocabAudioPracticeExerciseGenerator.asMeaningRequest(req)
            : req.withoutExamples({...unusable});
      }
    }
  }

  Future<MultipleChoicePracticeExerciseModel> _generateExercise(
    MessagePracticeExerciseRequest req,
  ) async {
    final result = await makeExercise(req, messageInfo: {});

    // A failed generation was reported by PracticeRepo.
    if (result.isError) {
      final error = result.error;
      // Only a failed fetch is worth trying again.
      if (error is NoExerciseContentException) {
        throw error.fetchError ?? InsufficientDataException();
      }
      throw error ?? Exception("Failed to fetch exercise");
    }
    if (result.result is! MultipleChoicePracticeExerciseModel) {
      final e = StateError('Practice exercise is not multiple choice');
      // Per exercise, so one report a session.
      ErrorHandler.logErrorOnce(
        key: 'analytics_practice_exercise_not_multiple_choice',
        e: e,
        data: {
          'exerciseType': req.target.exerciseType.name,
          'modelType': result.result.runtimeType.toString(),
        },
      );
      throw e;
    }

    return result.result as MultipleChoicePracticeExerciseModel;
  }

  Future<MultipleChoicePracticeExerciseModel?> getNextExercise(
    Future Function(PracticeTarget) onSkip,
    Future Function(MultipleChoicePracticeExerciseModel) onFetch,
  ) async {
    final session = this.session;
    if (session == null) {
      throw Exception("Called getNextExercise without loading session");
    }

    if (!session.isComplete && _queue.isEmpty) {
      final initialExercise = await _initExerciseData(onSkip, onFetch);
      if (initialExercise == null && session.nothingShown) {
        _throwNothingLoaded(session);
      }
      return initialExercise;
    }

    while (_queue.isNotEmpty) {
      final nextExerciseCompleter = _queue.removeFirst();
      _fillExerciseQueue(onSkip, onFetch);
      // Never completes with an error: _fillExerciseQueue completes a failed
      // fetch with null.
      final exercise = await nextExerciseCompleter.completer.future;
      if (exercise != null) return exercise;
    }

    if (session.nothingShown) {
      _throwNothingLoaded(session);
    }

    return null;
  }
}
