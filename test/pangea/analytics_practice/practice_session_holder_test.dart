import 'package:flutter/widgets.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/features/analytics/construct_type_enum.dart';
import 'package:fluffychat/pangea/common/utils/async_state.dart';
import 'package:fluffychat/pangea/lemmas/lemma.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/analytics_practice_constants.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/analytics_practice_session_model.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/practice_session_holder.dart';
import 'package:fluffychat/routes/chat/events/models/pangea_token_model.dart';
import 'package:fluffychat/routes/chat/events/models/pangea_token_text_model.dart';
import 'package:fluffychat/routes/chat/toolbar/practice_exercises/multiple_choice_practice_exercise_model.dart';
import 'package:fluffychat/routes/chat/toolbar/practice_exercises/practice_exercise_model.dart';
import 'package:fluffychat/routes/chat/toolbar/practice_exercises/practice_exercise_type_enum.dart';
import 'package:fluffychat/routes/chat/toolbar/practice_exercises/practice_target.dart';

PangeaToken _makeToken({String content = 'gato'}) => PangeaToken(
  text: PangeaTokenText.fromJson({'content': content, 'offset': 0}),
  lemma: Lemma(text: content, saveVocab: true, form: content),
  pos: 'NOUN',
  morph: const {},
);

/// A minimal in-progress session: one target, nothing answered yet.
AnalyticsPracticeSessionModel _makeSession(ConstructTypeEnum type) =>
    AnalyticsPracticeSessionModel(
      startedAt: DateTime.now().subtract(const Duration(seconds: 90)),
      type: type,
      practiceTargets: [
        AnalyticsPracticeTarget(
          target: PracticeTarget(
            tokens: [_makeToken()],
            exerciseType: PracticeExerciseTypeEnum.lemmaMeaning,
          ),
        ),
      ],
      userL1: 'en',
      userL2: 'es',
    );

void main() {
  final holder = PracticeSessionHolder.instance;

  setUp(() {
    holder.end();
    // The holder is a singleton; a timeout raised by one test must not leak
    // into the next.
    holder.consumeTimeoutNotice();
  });

  group('PracticeSessionHolder', () {
    test('claim returns the same state for the same type (resume)', () {
      final first = holder.claim(ConstructTypeEnum.vocab);
      final second = holder.claim(ConstructTypeEnum.vocab);
      expect(identical(first, second), isTrue);
    });

    test('claim replaces the held session on type change', () {
      final vocab = holder.claim(ConstructTypeEnum.vocab);
      final grammar = holder.claim(ConstructTypeEnum.morph);
      expect(identical(vocab, grammar), isFalse);
      expect(holder.current, same(grammar));
      expect(grammar.type, ConstructTypeEnum.morph);
    });

    test('a claimed-but-unstarted session is not live', () {
      holder.claim(ConstructTypeEnum.vocab);
      expect(holder.liveType, isNull);
      expect(holder.hasUnfinishedSession, isFalse);
      expect(holder.blocksAnalytics(ConstructTypeEnum.vocab), isFalse);
    });

    test('an in-progress session is live and blocks its own section only', () {
      final state = holder.claim(ConstructTypeEnum.vocab);
      state.sessionController.session = _makeSession(ConstructTypeEnum.vocab);

      expect(holder.liveType, ConstructTypeEnum.vocab);
      expect(holder.hasUnfinishedSession, isTrue);
      expect(holder.blocksAnalytics(ConstructTypeEnum.vocab), isTrue);
      expect(holder.blocksAnalytics(ConstructTypeEnum.morph), isFalse);
    });

    test('a session on its start page goes live when its clock starts', () {
      final state = holder.claim(ConstructTypeEnum.vocab);
      final session = _makeSession(ConstructTypeEnum.vocab)..startedAt = null;
      state.sessionController.session = session;

      expect(state.awaitingStart, isTrue);
      expect(holder.liveType, isNull);
      expect(holder.hasUnfinishedSession, isFalse);
      expect(holder.blocksAnalytics(ConstructTypeEnum.vocab), isFalse);

      // Start tapped: the first exercise is loading, the clock not yet run.
      state.practiceExerciseState.value = const AsyncState.loading();
      expect(state.awaitingStart, isFalse);
      expect(holder.liveType, isNull);

      session.markStarted();
      expect(holder.liveType, ConstructTypeEnum.vocab);
      expect(holder.hasUnfinishedSession, isTrue);
    });

    test('a session on its start page never times out with a notice', () {
      final state = holder.claim(ConstructTypeEnum.vocab);
      state.sessionController.session = _makeSession(ConstructTypeEnum.vocab)
        ..startedAt = null;
      state.lastInteractionAt = DateTime.now().subtract(
        AnalyticsPracticeConstants.idleTimeout + const Duration(minutes: 1),
      );

      holder.evaluateIdleTimeout();

      expect(holder.current, same(state));
      expect(holder.hasTimeoutNotice, isFalse);
    });

    test('a completed session is not live and unblocks analytics', () {
      final state = holder.claim(ConstructTypeEnum.vocab);
      final session = _makeSession(ConstructTypeEnum.vocab);
      state.sessionController.session = session;
      session.finishSession();

      expect(holder.liveType, isNull);
      expect(holder.blocksAnalytics(ConstructTypeEnum.vocab), isFalse);
    });

    test('an errored session is not live', () {
      final state = holder.claim(ConstructTypeEnum.vocab);
      state.sessionController.session = _makeSession(ConstructTypeEnum.vocab);
      state.sessionController.sessionError = Exception('load failed');

      expect(holder.liveType, isNull);
    });

    test('end drops the session and notifies', () {
      final state = holder.claim(ConstructTypeEnum.vocab);
      state.sessionController.session = _makeSession(ConstructTypeEnum.vocab);

      var notified = false;
      holder.addListener(() => notified = true);
      holder.end();

      expect(holder.current, isNull);
      expect(holder.liveType, isNull);
      expect(notified, isTrue);

      // A fresh claim after end starts a new state.
      final fresh = holder.claim(ConstructTypeEnum.vocab);
      expect(identical(fresh, state), isFalse);
    });

    test('an idle live session is ended and leaves a notice', () {
      final state = holder.claim(ConstructTypeEnum.vocab);
      state.sessionController.session = _makeSession(ConstructTypeEnum.vocab);
      state.lastInteractionAt = DateTime.now().subtract(
        AnalyticsPracticeConstants.idleTimeout + const Duration(minutes: 1),
      );

      holder.evaluateIdleTimeout();

      expect(holder.current, isNull);
      expect(holder.liveType, isNull);
      expect(holder.hasTimeoutNotice, isTrue);
      // The notice is one-shot: whoever tells the learner clears it.
      expect(holder.consumeTimeoutNotice(), isTrue);
      expect(holder.consumeTimeoutNotice(), isFalse);
    });

    test('a session idle for less than the limit survives', () {
      final state = holder.claim(ConstructTypeEnum.vocab);
      state.sessionController.session = _makeSession(ConstructTypeEnum.vocab);
      state.lastInteractionAt = DateTime.now().subtract(
        AnalyticsPracticeConstants.idleTimeout - const Duration(minutes: 1),
      );

      holder.evaluateIdleTimeout();

      expect(holder.current, same(state));
      expect(holder.liveType, ConstructTypeEnum.vocab);
      expect(holder.hasTimeoutNotice, isFalse);
    });

    test('markInteraction pushes the idle deadline out', () {
      final state = holder.claim(ConstructTypeEnum.vocab);
      state.sessionController.session = _makeSession(ConstructTypeEnum.vocab);
      state.lastInteractionAt = DateTime.now().subtract(
        AnalyticsPracticeConstants.idleTimeout + const Duration(minutes: 1),
      );

      holder.markInteraction();
      holder.evaluateIdleTimeout();

      expect(holder.current, same(state));
      expect(holder.hasTimeoutNotice, isFalse);
    });

    test('an idle completed session is left alone — its review stays', () {
      final state = holder.claim(ConstructTypeEnum.vocab);
      final session = _makeSession(ConstructTypeEnum.vocab);
      state.sessionController.session = session;
      session.finishSession();
      state.lastInteractionAt = DateTime.now().subtract(
        AnalyticsPracticeConstants.idleTimeout + const Duration(minutes: 1),
      );

      holder.evaluateIdleTimeout();

      expect(holder.current, same(state));
      expect(holder.hasTimeoutNotice, isFalse);
    });

    test('claim expires a stale session instead of resuming it', () {
      final state = holder.claim(ConstructTypeEnum.vocab);
      state.sessionController.session = _makeSession(ConstructTypeEnum.vocab);
      state.lastInteractionAt = DateTime.now().subtract(
        AnalyticsPracticeConstants.idleTimeout + const Duration(minutes: 1),
      );

      final resumed = holder.claim(ConstructTypeEnum.vocab);

      expect(identical(resumed, state), isFalse);
      expect(holder.hasTimeoutNotice, isTrue);
    });

    test(
      'returning to the foreground expires a session idled out while away',
      () {
        // The watchdog Timer does not run while the app is backgrounded, so the
        // resume hook is what catches this — not the timer (#7812).
        final state = holder.claim(ConstructTypeEnum.vocab);
        state.sessionController.session = _makeSession(ConstructTypeEnum.vocab);
        state.lastInteractionAt = DateTime.now().subtract(
          AnalyticsPracticeConstants.idleTimeout + const Duration(hours: 18),
        );

        holder.didChangeAppLifecycleState(AppLifecycleState.resumed);

        expect(holder.current, isNull);
        expect(holder.liveType, isNull);
        expect(holder.hasTimeoutNotice, isTrue);
      },
    );

    test('returning to the foreground leaves a session under the limit', () {
      final state = holder.claim(ConstructTypeEnum.vocab);
      state.sessionController.session = _makeSession(ConstructTypeEnum.vocab);
      state.lastInteractionAt = DateTime.now().subtract(
        AnalyticsPracticeConstants.idleTimeout - const Duration(minutes: 1),
      );

      holder.didChangeAppLifecycleState(AppLifecycleState.resumed);

      expect(holder.current, same(state));
      expect(holder.liveType, ConstructTypeEnum.vocab);
      expect(holder.hasTimeoutNotice, isFalse);
    });

    test('backgrounding does not expire an idle session', () {
      // Only the return to the foreground decides; leaving must not end a
      // session the learner is coming back to.
      final state = holder.claim(ConstructTypeEnum.vocab);
      state.sessionController.session = _makeSession(ConstructTypeEnum.vocab);
      state.lastInteractionAt = DateTime.now().subtract(
        AnalyticsPracticeConstants.idleTimeout + const Duration(minutes: 1),
      );

      holder.didChangeAppLifecycleState(AppLifecycleState.paused);

      expect(holder.current, same(state));
      expect(holder.hasTimeoutNotice, isFalse);
    });

    test('an explicit end leaves no timeout notice', () {
      final state = holder.claim(ConstructTypeEnum.vocab);
      state.sessionController.session = _makeSession(ConstructTypeEnum.vocab);

      holder.end();

      expect(holder.hasTimeoutNotice, isFalse);
    });

    // The unit tests above call the hook directly. This one proves the holder
    // is actually REGISTERED with the binding, which is the half of the wiring
    // they can't reach.
    testWidgets('the holder is wired to real lifecycle events', (tester) async {
      final state = holder.claim(ConstructTypeEnum.vocab);
      state.sessionController.session = _makeSession(ConstructTypeEnum.vocab);
      state.lastInteractionAt = DateTime.now().subtract(
        AnalyticsPracticeConstants.idleTimeout + const Duration(minutes: 1),
      );

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);

      expect(holder.current, isNull);
      expect(holder.hasTimeoutNotice, isTrue);
    });

    test('resume keeps mid-session progress intact', () {
      final state = holder.claim(ConstructTypeEnum.vocab);
      state.sessionController.session = _makeSession(ConstructTypeEnum.vocab);
      state.progress.value = 0.4;
      state.notifier.selectChoice('some-choice');

      // Simulate the panel closing and reopening: claim again.
      final resumed = holder.claim(ConstructTypeEnum.vocab);
      expect(resumed.progress.value, 0.4);
      expect(resumed.notifier.hasSelectedChoice('some-choice'), isTrue);
      expect(holder.liveType, ConstructTypeEnum.vocab);
    });

    test('an answer that waited goes on only in the held session, on its own '
        'exercise', () {
      VocabMeaningPracticeExerciseModel exercise() =>
          VocabMeaningPracticeExerciseModel(
            tokens: [_makeToken()],
            langCode: 'es',
            multipleChoiceContent: MultipleChoicePracticeExercise(
              choices: {'cat', 'dog'},
              answers: {'cat'},
            ),
          );
      final state = holder.claim(ConstructTypeEnum.vocab);
      final answered = exercise();
      state.practiceExerciseState.value = AsyncState.loaded(answered);
      expect(state.isStillOn(answered), isTrue);

      state.practiceExerciseState.value = AsyncState.loaded(exercise());
      expect(state.isStillOn(answered), isFalse);

      // Dropped by a language change with the panel closed: its exercise is
      // still there.
      state.practiceExerciseState.value = AsyncState.loaded(answered);
      holder.end();
      expect(state.isStillOn(answered), isFalse);
    });
  });
}
