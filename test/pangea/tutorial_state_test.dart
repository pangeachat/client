import 'package:flutter/widgets.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/features/activity_sessions/play_level.dart';
import 'package:fluffychat/features/tutorials/tutorial_copy.dart';
import 'package:fluffychat/features/tutorials/tutorial_enum.dart';
import 'package:fluffychat/features/tutorials/tutorial_model.dart';
import 'package:fluffychat/features/tutorials/tutorial_overlay_controller.dart';
import 'package:fluffychat/features/tutorials/tutorial_overlay_state_machine.dart';
import 'package:fluffychat/features/tutorials/tutorial_overlay_widget.dart';
import 'package:fluffychat/features/tutorials/tutorial_seen_backfill.dart';
import 'package:fluffychat/features/tutorials/tutorial_sequences.dart';
import 'package:fluffychat/features/tutorials/tutorial_state_transition_events.dart';
import 'package:fluffychat/features/tutorials/tutorial_step_model.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/lemmas/lemma.dart';
import 'package:fluffychat/routes/chat/events/models/pangea_token_model.dart';
import 'package:fluffychat/routes/chat/events/models/pangea_token_text_model.dart';
import 'tutorials/fake_tutorial_progress.dart';

// Sequences used across tests.
// readingAssistance: 1 step  |  selectModeButtons: 4 steps  |  writingAssistance: 1 step
const _single = [TutorialEnum.readingAssistance];
const _multiStep = [TutorialEnum.selectModeButtons];
const _full = [
  TutorialEnum.readingAssistance,
  TutorialEnum.selectModeButtons,
  TutorialEnum.writingAssistance,
];

TutorialStepData _stepData() =>
    TutorialStepData.single(targetKey: 'test_key', canShowNextStep: () => true);

TutorialModel _model(TutorialEnum type) => TutorialModel(
  tutorialType: type,
  stepsData: List.generate(type.stepCount, (_) => _stepData()),
);

TutorialModel _readingModel() => _model(TutorialEnum.readingAssistance);

TutorialModel _selectModel() => _model(TutorialEnum.selectModeButtons);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('TutorialOverlayStateMachine', () {
    // -------------------------------------------------------------------------
    // Initial state
    // -------------------------------------------------------------------------
    group('initial state', () {
      test(
        'tutorialIndex=0, stepIndex=0, no active tutorial, not transitioning',
        () {
          final sm = TutorialOverlayStateMachine(_single);
          expect(sm.model.tutorialIndex, 0);
          expect(sm.model.stepIndex, 0);
          expect(sm.model.activeTutorial, isNull);
          expect(sm.model.isStepTransitioning, false);
        },
      );

      test(
        'empty sequence: tutorialType is null, totalStepsInSequence is 0',
        () {
          final sm = TutorialOverlayStateMachine([]);
          expect(sm.tutorialType, isNull);
          expect(sm.totalStepsInSequence, 0);
        },
      );

      test('initialStepIndex parameter is respected', () {
        final sm = TutorialOverlayStateMachine(_multiStep, initialStepIndex: 2);
        expect(sm.model.stepIndex, 2);
      });
    });

    // -------------------------------------------------------------------------
    // LaunchTutorialEvent
    // -------------------------------------------------------------------------
    group('dispatch — LaunchTutorialEvent', () {
      test('sets activeTutorial', () {
        final sm = TutorialOverlayStateMachine(_single);
        sm.dispatch(LaunchTutorialEvent(_readingModel()));
        expect(
          sm.model.activeTutorial?.tutorialType,
          TutorialEnum.readingAssistance,
        );
      });

      test('does not change tutorialIndex or stepIndex', () {
        final sm = TutorialOverlayStateMachine(_full);
        sm.dispatch(const ForwardTutorialEvent()); // tutorialIndex → 1
        sm.dispatch(LaunchTutorialEvent(_selectModel()));
        expect(sm.model.tutorialIndex, 1);
        expect(sm.model.stepIndex, 0);
      });

      test('notifies listeners', () {
        final sm = TutorialOverlayStateMachine(_single);
        int count = 0;
        sm.addListener(() => count++);
        sm.dispatch(LaunchTutorialEvent(_readingModel()));
        expect(count, 1);
      });
    });

    // -------------------------------------------------------------------------
    // TutorialTransitionEvent
    // -------------------------------------------------------------------------
    group('dispatch — TutorialTransitionEvent', () {
      test('sets isStepTransitioning to true', () {
        final sm = TutorialOverlayStateMachine(_single);
        sm.dispatch(const TutorialTransitionEvent(true));
        expect(sm.model.isStepTransitioning, true);
      });

      test('sets isStepTransitioning back to false', () {
        final sm = TutorialOverlayStateMachine(_single);
        sm.dispatch(const TutorialTransitionEvent(true));
        sm.dispatch(const TutorialTransitionEvent(false));
        expect(sm.model.isStepTransitioning, false);
      });
    });

    // -------------------------------------------------------------------------
    // ForwardTutorialEvent
    // -------------------------------------------------------------------------
    group('dispatch — ForwardTutorialEvent', () {
      test('increments stepIndex within a multi-step tutorial', () {
        final sm = TutorialOverlayStateMachine(_multiStep);
        sm.dispatch(const ForwardTutorialEvent());
        expect(sm.model.stepIndex, 1);
        sm.dispatch(const ForwardTutorialEvent());
        expect(sm.model.stepIndex, 2);
      });

      test(
        'advances to next tutorial at last step, resets stepIndex, clears activeTutorial',
        () {
          final sm = TutorialOverlayStateMachine(_full);
          sm.dispatch(LaunchTutorialEvent(_readingModel()));
          // readingAssistance has 1 step — forward should move to selectModeButtons
          sm.dispatch(const ForwardTutorialEvent());
          expect(sm.model.tutorialIndex, 1);
          expect(sm.model.stepIndex, 0);
          expect(sm.model.activeTutorial, isNull);
          expect(sm.tutorialType, TutorialEnum.selectModeButtons);
        },
      );

      test('increments past end of sequence, tutorialType becomes null', () {
        final sm = TutorialOverlayStateMachine(_single);
        sm.dispatch(const ForwardTutorialEvent());
        expect(sm.model.tutorialIndex, 1);
        expect(sm.tutorialType, isNull);
      });

      test('stays safe when tutorialIndex already exceeds sequence length', () {
        final sm = TutorialOverlayStateMachine([]);
        sm.dispatch(const ForwardTutorialEvent());
        expect(sm.model.stepIndex, 0);
        expect(sm.model.activeTutorial, isNull);
      });
    });

    // -------------------------------------------------------------------------
    // Per-tutorial resume: crossing into a tutorial consults ITS saved step
    // -------------------------------------------------------------------------
    group('resumeStepOf', () {
      test(
        'crossing into the next tutorial resumes at its saved step — the bug '
        'this pins: only the sequence\'s first tutorial ever resumed, and a '
        'learner who abandoned mid-selectModeButtons replayed it from step 0',
        () {
          final sm = TutorialOverlayStateMachine(
            _full,
            resumeStepOf: (tutorial) =>
                tutorial == TutorialEnum.selectModeButtons ? 2 : 0,
          );
          sm.dispatch(const ForwardTutorialEvent()); // → selectModeButtons
          expect(sm.tutorialType, TutorialEnum.selectModeButtons);
          expect(sm.model.stepIndex, 2);
        },
      );

      test('a stale save past the tutorial\'s end is clamped to its last '
          'step, not stranded on one that no longer exists', () {
        final sm = TutorialOverlayStateMachine(_full, resumeStepOf: (_) => 99);
        sm.dispatch(const ForwardTutorialEvent()); // → selectModeButtons
        expect(
          sm.model.stepIndex,
          TutorialEnum.selectModeButtons.stepCount - 1,
        );
      });

      test('without a resume source the next tutorial starts at 0', () {
        final sm = TutorialOverlayStateMachine(_full);
        sm.dispatch(const ForwardTutorialEvent());
        expect(sm.model.stepIndex, 0);
      });
    });

    // -------------------------------------------------------------------------
    // ResetTutorialEvent
    // -------------------------------------------------------------------------
    group('dispatch — ResetTutorialEvent', () {
      test('clears activeTutorial', () {
        final sm = TutorialOverlayStateMachine(_single);
        sm.dispatch(LaunchTutorialEvent(_readingModel()));
        sm.dispatch(const ResetTutorialEvent());
        expect(sm.model.activeTutorial, isNull);
      });

      test('preserves tutorialIndex and stepIndex', () {
        final sm = TutorialOverlayStateMachine(_full);
        sm.dispatch(const ForwardTutorialEvent()); // tutorialIndex = 1
        sm.dispatch(const ResetTutorialEvent());
        expect(sm.model.tutorialIndex, 1);
        expect(sm.model.stepIndex, 0);
      });
    });

    // -------------------------------------------------------------------------
    // completedStepsOffset
    // -------------------------------------------------------------------------
    group('completedStepsOffset', () {
      test('is 0 at the start of the sequence', () {
        final sm = TutorialOverlayStateMachine(_full);
        expect(sm.completedStepsOffset, 0);
      });

      test('equals stepCount of first tutorial after advancing to second', () {
        final sm = TutorialOverlayStateMachine(_full);
        sm.dispatch(const ForwardTutorialEvent()); // → index 1
        expect(sm.completedStepsOffset, 1); // readingAssistance: 1 step
      });

      test('accumulates correctly after multiple tutorial advances', () {
        final sm = TutorialOverlayStateMachine(_full);
        sm.dispatch(
          const ForwardTutorialEvent(),
        ); // → selectModeButtons (index 1)
        sm.dispatch(const ForwardTutorialEvent()); // step 1
        sm.dispatch(const ForwardTutorialEvent()); // step 2
        sm.dispatch(const ForwardTutorialEvent()); // step 3
        sm.dispatch(const ForwardTutorialEvent()); // → writingAssistance
        expect(sm.completedStepsOffset, 5); // 1 + 4
      });
    });

    // -------------------------------------------------------------------------
    // totalStepsInSequence
    // -------------------------------------------------------------------------
    group('totalStepsInSequence', () {
      test('returns 0 for empty sequence', () {
        expect(TutorialOverlayStateMachine([]).totalStepsInSequence, 0);
      });

      test('returns stepCount for single-tutorial sequence', () {
        expect(TutorialOverlayStateMachine(_single).totalStepsInSequence, 1);
      });

      test('returns sum of all step counts for full sequence', () {
        // 1 + 4 + 1 = 6
        expect(TutorialOverlayStateMachine(_full).totalStepsInSequence, 6);
      });
    });

    // -------------------------------------------------------------------------
    // Navigation flags
    // -------------------------------------------------------------------------
    group('navigation flags', () {
      test('hasNextStep is true for multi-step tutorial at step 0', () {
        expect(TutorialOverlayStateMachine(_multiStep).hasNextStep, true);
      });

      test('hasNextStep is false for single-step tutorial', () {
        expect(TutorialOverlayStateMachine(_single).hasNextStep, false);
      });

      test('hasNextTutorial is true when not at the last tutorial', () {
        expect(TutorialOverlayStateMachine(_full).hasNextTutorial, true);
      });

      test('hasNextTutorial is false for single-tutorial sequence', () {
        expect(TutorialOverlayStateMachine(_single).hasNextTutorial, false);
      });

      test('canGoForward is false after completing the sequence', () {
        final sm = TutorialOverlayStateMachine(_single);
        sm.dispatch(const ForwardTutorialEvent()); // past end
        expect(sm.canGoForward, false);
        expect(sm.hasNextStep, false);
        expect(sm.hasNextTutorial, false);
      });
    });

    // -------------------------------------------------------------------------
    // tutorialType
    // -------------------------------------------------------------------------
    group('tutorialType', () {
      test('returns first tutorial at index 0', () {
        expect(
          TutorialOverlayStateMachine(_full).tutorialType,
          TutorialEnum.readingAssistance,
        );
      });

      test('returns correct type after advancing to next tutorial', () {
        final sm = TutorialOverlayStateMachine(_full);
        sm.dispatch(const ForwardTutorialEvent());
        expect(sm.tutorialType, TutorialEnum.selectModeButtons);
      });

      test('returns null when tutorialIndex is past end of sequence', () {
        final sm = TutorialOverlayStateMachine(_single);
        sm.dispatch(const ForwardTutorialEvent());
        expect(sm.tutorialType, isNull);
      });

      test('returns null for empty sequence', () {
        expect(TutorialOverlayStateMachine([]).tutorialType, isNull);
      });
    });

    // -------------------------------------------------------------------------
    // isTutorialActive
    // -------------------------------------------------------------------------
    group('isTutorialActive', () {
      test('returns false before any launch', () {
        final sm = TutorialOverlayStateMachine(_single);
        expect(sm.isTutorialActive(TutorialEnum.readingAssistance), false);
      });

      test('returns true for the launched tutorial type', () {
        final sm = TutorialOverlayStateMachine(_single);
        sm.dispatch(LaunchTutorialEvent(_readingModel()));
        expect(sm.isTutorialActive(TutorialEnum.readingAssistance), true);
      });

      test('returns false for a different tutorial type', () {
        final sm = TutorialOverlayStateMachine(_single);
        sm.dispatch(LaunchTutorialEvent(_readingModel()));
        expect(sm.isTutorialActive(TutorialEnum.selectModeButtons), false);
      });

      test('returns false after reset clears activeTutorial', () {
        final sm = TutorialOverlayStateMachine(_single);
        sm.dispatch(LaunchTutorialEvent(_readingModel()));
        sm.dispatch(const ResetTutorialEvent());
        expect(sm.isTutorialActive(TutorialEnum.readingAssistance), false);
      });
    });

    // -------------------------------------------------------------------------
    // hasCompletedSequence
    // -------------------------------------------------------------------------
    group('hasCompletedSequence', () {
      test('is false at the start of a non-empty sequence', () {
        expect(
          TutorialOverlayStateMachine(_single).hasCompletedSequence,
          false,
        );
      });

      test('is true after advancing past the last tutorial', () {
        final sm = TutorialOverlayStateMachine(_single);
        sm.dispatch(
          const ForwardTutorialEvent(),
        ); // tutorialIndex = 1 >= length 1
        expect(sm.hasCompletedSequence, true);
      });

      test('is false mid-sequence', () {
        final sm = TutorialOverlayStateMachine(_full);
        sm.dispatch(const ForwardTutorialEvent()); // tutorialIndex = 1
        expect(sm.hasCompletedSequence, false);
      });

      test('is true for empty sequence (nothing left to show)', () {
        expect(TutorialOverlayStateMachine([]).hasCompletedSequence, true);
      });
    });
  });

  // ===========================================================================
  // Step declarations: the template list is the single source of the count
  // ===========================================================================
  group('step count derivation', () {
    test('every tutorial reports the length of its template list', () {
      for (final tutorial in TutorialEnum.values) {
        expect(
          tutorial.stepCount,
          tutorial.stepTemplates.length,
          reason: '$tutorial step count must derive from its templates',
        );
      }
    });

    test('no tutorial declares zero steps', () {
      for (final tutorial in TutorialEnum.values) {
        expect(tutorial.stepCount, greaterThan(0), reason: '$tutorial');
      }
    });

    test('every declared step is reachable — none is dead config', () {
      // The bug this pins: writingAssistance once declared two tooltip sizes
      // and two styles against a step count of 1, so its second step could
      // never run. Walking a model to its last step proves each has data.
      for (final tutorial in TutorialEnum.values) {
        final sm = TutorialOverlayStateMachine([tutorial]);
        final model = _model(tutorial);
        for (var i = 0; i < tutorial.stepCount; i++) {
          expect(model.dataAt(i), isNotNull);
          expect(tutorial.stepTemplates[i].tooltipSize, isNotNull);
          if (i < tutorial.stepCount - 1) {
            sm.dispatch(const ForwardTutorialEvent());
            expect(sm.model.stepIndex, i + 1);
          }
        }
      }
    });

    test('a model cannot be built with the wrong number of steps', () {
      expect(
        () => TutorialModel(
          tutorialType: TutorialEnum.readingAssistance,
          stepsData: [_stepData(), _stepData()],
        ),
        throwsA(isA<AssertionError>()),
      );
    });
  });

  // ===========================================================================
  // The catalog as the design lays it out: which tutorials teach the app, how
  // long each run is, and how the greeting comes once ever. See
  // tutorials.instructions.md § The experience.
  // ===========================================================================
  group('the catalog', () {
    test('the chat tools are the only feature tutorials — everything else '
        'teaches the app', () {
      expect(
        TutorialEnum.values.where((t) => !t.isOrientation).toSet(),
        TutorialSequences.chatTutorialSequence.toSet(),
      );
    });

    test('each orientation tutorial runs the length the design names — the '
        'tour reads 1/6 through 6/6 because its offer counts', () {
      expect(
        {
          for (final t in TutorialEnum.values.where((t) => t.isOrientation))
            t: t.stepCount,
        },
        {
          TutorialEnum.welcome: 1,
          TutorialEnum.worldMap: 2,
          TutorialEnum.coursePlan: 1,
          TutorialEnum.appTour: 6,
          TutorialEnum.openSessions: 1,
          TutorialEnum.activityRoles: 1,
          TutorialEnum.playLevels: 4,
        },
      );
    });

    test('the tour opens on its offer, the only branch step, with a way in '
        'and a way out', () {
      final offer = TutorialEnum.appTour.stepTemplates.first;
      expect(offer.choices.map((c) => c.outcome).toSet(), {
        TutorialChoiceOutcome.advance,
        TutorialChoiceOutcome.decline,
      });
      for (final tutorial in TutorialEnum.values) {
        for (var i = 0; i < tutorial.stepCount; i++) {
          if (tutorial == TutorialEnum.appTour && i == 0) continue;
          expect(
            tutorial.stepTemplates[i].choices,
            isEmpty,
            reason: '$tutorial step $i',
          );
        }
      }
    });

    test('both orientation sequences open with the greeting, so a learner '
        'who has seen it starts straight at the second surface', () {
      expect(
        TutorialSequences.worldOrientationSequence.first,
        TutorialEnum.welcome,
      );
      expect(
        TutorialSequences.courseOrientationSequence.first,
        TutorialEnum.welcome,
      );
      final c = TutorialOverlayController(
        progress: const FakeTutorialProgress(seen: {TutorialEnum.welcome}),
      );
      c.requestSequence(TutorialSequences.courseOrientationSequence);
      expect(c.state.tutorialType, TutorialEnum.coursePlan);
      expect(c.state.totalStepsInSequence, TutorialEnum.coursePlan.stepCount);
    });
  });

  // ===========================================================================
  // App-scoped controller: one sequence at a time, the rest queued
  // ===========================================================================
  group('TutorialOverlayController — sequences', () {
    const chat = [
      TutorialEnum.readingAssistance,
      TutorialEnum.selectModeButtons,
    ];
    const other = [TutorialEnum.writingAssistance];

    test('no sequence active before one is requested', () {
      final c = TutorialOverlayController(
        progress: const FakeTutorialProgress(),
      );
      expect(c.hasActiveSequence, false);
      expect(c.state.tutorialType, isNull);
      // Reads safely with nothing running rather than needing a null check.
      expect(c.state.hasCompletedSequence, true);
      expect(c.isCurrentTutorial(TutorialEnum.readingAssistance), false);
    });

    test('requesting a sequence arms its first enabled tutorial', () {
      final c = TutorialOverlayController(
        progress: const FakeTutorialProgress(),
      );
      expect(c.requestSequence(chat), true);
      expect(c.hasActiveSequence, true);
      expect(c.state.tutorialType, TutorialEnum.readingAssistance);
    });

    test('already-seen tutorials are left out of the counter', () {
      final c = TutorialOverlayController(
        progress: const FakeTutorialProgress(
          seen: {TutorialEnum.readingAssistance},
        ),
      );
      c.requestSequence(chat);
      expect(c.state.tutorialType, TutorialEnum.selectModeButtons);
      expect(
        c.state.totalStepsInSequence,
        TutorialEnum.selectModeButtons.stepCount,
      );
    });

    test('a fully-seen sequence does not start', () {
      final c = TutorialOverlayController(
        progress: const FakeTutorialProgress(
          seen: {
            TutorialEnum.readingAssistance,
            TutorialEnum.selectModeButtons,
          },
        ),
      );
      expect(c.requestSequence(chat), false);
      expect(c.hasActiveSequence, false);
    });

    test('resumes at the saved step', () {
      final c = TutorialOverlayController(
        progress: const FakeTutorialProgress(
          seen: {TutorialEnum.readingAssistance},
          resumeSteps: {TutorialEnum.selectModeButtons: 2},
        ),
      );
      c.requestSequence(chat);
      expect(c.state.model.stepIndex, 2);
    });

    test('re-requesting the active sequence is a no-op', () {
      final c = TutorialOverlayController(
        progress: const FakeTutorialProgress(),
      );
      c.requestSequence(chat);
      expect(c.requestSequence(chat), false);
      expect(c.state.tutorialType, TutorialEnum.readingAssistance);
    });

    testWidgets(
      'a second sequence is queued, not dropped, and starts on release',
      (tester) async {
        final c = TutorialOverlayController(
          progress: const FakeTutorialProgress(),
        );
        c.requestSequence(chat);
        expect(c.requestSequence(other), false);
        expect(c.state.tutorialType, TutorialEnum.readingAssistance);

        c.releaseSequence(chat);
        // The drain is deferred until the ending sequence's overlay close has run,
        // so the next one never reuses an entry that is about to be removed.
        expect(c.hasActiveSequence, false, reason: 'drain waits for the frame');
        await tester.pump();
        expect(c.hasActiveSequence, true);
        expect(c.state.tutorialType, TutorialEnum.writingAssistance);
      },
    );

    test(
      'releasing a queued sequence removes it without disturbing the active one',
      () {
        final c = TutorialOverlayController(
          progress: const FakeTutorialProgress(),
        );
        c.requestSequence(chat);
        c.requestSequence(other);
        c.releaseSequence(other);
        c.releaseSequence(chat);
        expect(c.hasActiveSequence, false);
      },
    );

    testWidgets(
      'a queued sequence with nothing left to show is skipped on drain',
      (tester) async {
        final c = TutorialOverlayController(
          progress: const FakeTutorialProgress(
            seen: {TutorialEnum.writingAssistance},
          ),
        );
        c.requestSequence(chat);
        c.requestSequence(other);
        c.releaseSequence(chat);
        await tester.pump();
        expect(c.hasActiveSequence, false);
      },
    );

    test('sequence identity is by content, not list instance', () {
      final c = TutorialOverlayController(
        progress: const FakeTutorialProgress(),
      );
      c.requestSequence(TutorialSequences.chatTutorialSequence);
      // A fresh list with the same tutorials is the same sequence.
      expect(c.requestSequence(TutorialSequences.chatTutorialSequence), false);
      c.releaseSequence(TutorialSequences.chatTutorialSequence);
      expect(c.hasActiveSequence, false);
    });
  });

  // ===========================================================================
  // Skip: the learner opts out of the WHOLE running sequence, not one card
  // ===========================================================================
  group('TutorialOverlayController — skipCurrentSequence', () {
    test('marks every unseen tutorial in the requested sequence seen', () {
      final log = <TutorialEnum, int>{};
      final c = TutorialOverlayController(
        progress: FakeTutorialProgress(progressLog: log),
      );
      c.requestSequence(_full);
      c.skipCurrentSequence();
      // Each saved at its step count — that is what marks it seen.
      expect(log, {
        TutorialEnum.readingAssistance:
            TutorialEnum.readingAssistance.stepCount,
        TutorialEnum.selectModeButtons:
            TutorialEnum.selectModeButtons.stepCount,
        TutorialEnum.writingAssistance:
            TutorialEnum.writingAssistance.stepCount,
      });
      expect(c.hasActiveSequence, false);
    });

    test(
      'skips the tutorials still to come, not only the one showing — the bug '
      'this pins: marking only the current one partially re-offered the same '
      'walkthrough on the next trigger',
      () {
        final log = <TutorialEnum, int>{};
        final c = TutorialOverlayController(
          progress: FakeTutorialProgress(progressLog: log),
        );
        c.requestSequence(_full);
        expect(c.state.tutorialType, TutorialEnum.readingAssistance);
        c.skipCurrentSequence();
        expect(log.containsKey(TutorialEnum.selectModeButtons), true);
        expect(log.containsKey(TutorialEnum.writingAssistance), true);
      },
    );

    test('already-seen tutorials in the sequence are not re-marked', () {
      final log = <TutorialEnum, int>{};
      final c = TutorialOverlayController(
        progress: FakeTutorialProgress(
          seen: {TutorialEnum.readingAssistance},
          progressLog: log,
        ),
      );
      c.requestSequence(_full);
      c.skipCurrentSequence();
      expect(log.containsKey(TutorialEnum.readingAssistance), false);
      expect(log.containsKey(TutorialEnum.selectModeButtons), true);
      expect(log.containsKey(TutorialEnum.writingAssistance), true);
    });

    testWidgets('a queued sequence still starts after a skip', (tester) async {
      final c = TutorialOverlayController(
        progress: FakeTutorialProgress(progressLog: {}),
      );
      c.requestSequence(_full);
      c.requestSequence(const [TutorialEnum.appTour]);
      c.skipCurrentSequence();
      await tester.pump();
      expect(c.state.tutorialType, TutorialEnum.appTour);
    });

    test('a skip with nothing running is a no-op', () {
      final log = <TutorialEnum, int>{};
      final c = TutorialOverlayController(
        progress: FakeTutorialProgress(progressLog: log),
      );
      c.skipCurrentSequence();
      expect(log, isEmpty);
    });
  });

  // ===========================================================================
  // The veteran backfill's design decision: which tutorials a learner with
  // finished activities on record is assumed past, and which stay offerable
  // ===========================================================================
  group('TutorialSeenBackfill.veteranSeenTutorials', () {
    test('a veteran skips the greeting, both tours, and the in-activity '
        'pointers', () {
      expect(TutorialSeenBackfill.veteranSeenTutorials, [
        TutorialEnum.welcome,
        TutorialEnum.worldMap,
        TutorialEnum.appTour,
        TutorialEnum.activityRoles,
      ]);
    });

    test('the per-case surfaces stay offerable to veterans — open sessions, '
        'the chat tools, and the course plan may genuinely never have been '
        'seen, and best usability wins there', () {
      for (final tutorial in [
        TutorialEnum.openSessions,
        TutorialEnum.playLevels,
        TutorialEnum.coursePlan,
        TutorialEnum.readingAssistance,
        TutorialEnum.selectModeButtons,
        TutorialEnum.writingAssistance,
      ]) {
        expect(
          TutorialSeenBackfill.veteranSeenTutorials.contains(tutorial),
          isFalse,
          reason: '$tutorial must stay offerable',
        );
      }
    });
  });

  // ===========================================================================
  // Sequence identity: the card's Skip control comes from the kind
  // ===========================================================================
  group('TutorialSequenceKind', () {
    test('matches every catalog sequence by content', () {
      for (final kind in TutorialSequenceKind.values) {
        expect(TutorialSequenceKind.of(kind.sequence), kind);
      }
    });

    test('matches a fresh list with the same tutorials — content, not '
        'instance, because the controller holds the requested list', () {
      expect(
        TutorialSequenceKind.of([TutorialEnum.welcome, TutorialEnum.worldMap]),
        TutorialSequenceKind.worldOrientation,
      );
    });

    test('an ad-hoc sequence matches nothing — no skip', () {
      expect(TutorialSequenceKind.of(_single), isNull);
      expect(TutorialSequenceKind.of(null), isNull);
    });

    test('activeSequenceKind names the running sequence', () {
      final c = TutorialOverlayController(
        progress: const FakeTutorialProgress(),
      );
      expect(c.activeSequenceKind, isNull);
      c.requestSequence(TutorialSequences.chatTutorialSequence);
      expect(c.activeSequenceKind, TutorialSequenceKind.chat);
    });

    test('the start-page tutorials are one-step orientation tutorials — '
        'they teach the app on a free surface, so the subscription gate '
        'must not apply', () {
      for (final tutorial in [
        TutorialEnum.openSessions,
        TutorialEnum.activityRoles,
      ]) {
        expect(tutorial.isOrientation, isTrue, reason: '$tutorial');
        expect(tutorial.stepCount, 1, reason: '$tutorial');
      }
    });

    test('the level tutorial is free orientation: one card for all the '
        'levels, then one per level in the order the tiles sit', () {
      expect(TutorialEnum.playLevels.isOrientation, isTrue);
      expect(TutorialEnum.playLevels.stepCount, PlayLevel.values.length + 1);
      expect(
        TutorialSequenceKind.of(TutorialSequences.playLevelsSequence),
        TutorialSequenceKind.playLevels,
      );
    });

    test('activeSequenceKind survives the seen-filter dropping a tutorial — '
        'identity is the REQUESTED sequence, not the filtered one', () {
      final c = TutorialOverlayController(
        progress: const FakeTutorialProgress(seen: {TutorialEnum.welcome}),
      );
      c.requestSequence(TutorialSequences.worldOrientationSequence);
      expect(c.state.tutorialType, TutorialEnum.worldMap);
      expect(c.activeSequenceKind, TutorialSequenceKind.worldOrientation);
    });
  });

  // ===========================================================================
  // Launcher registry: hosts declare what they own, no host-side switch
  // ===========================================================================
  group('TutorialOverlayController — launchers', () {
    const chat = [
      TutorialEnum.readingAssistance,
      TutorialEnum.selectModeButtons,
    ];

    test('the armed tutorial\'s launcher runs when the sequence starts', () {
      final calls = <TutorialEnum>[];
      final c = TutorialOverlayController(
        progress: const FakeTutorialProgress(),
      );
      c.registerLauncher(TutorialEnum.readingAssistance, () async {
        calls.add(TutorialEnum.readingAssistance);
      });
      c.requestSequence(chat);
      expect(calls, [TutorialEnum.readingAssistance]);
    });

    testWidgets(
      'a host registering while its tutorial waits is the launch trigger',
      (tester) async {
        final calls = <TutorialEnum>[];
        final c = TutorialOverlayController(
          progress: const FakeTutorialProgress(),
        );
        c.requestSequence(chat);
        expect(calls, isEmpty, reason: 'nothing registered yet');

        c.registerLauncher(TutorialEnum.readingAssistance, () async {
          calls.add(TutorialEnum.readingAssistance);
        });
        await tester.pump();
        expect(calls, [TutorialEnum.readingAssistance]);
      },
    );

    testWidgets(
      'registering a tutorial that is not waiting does not launch it',
      (tester) async {
        final calls = <TutorialEnum>[];
        final c = TutorialOverlayController(
          progress: const FakeTutorialProgress(),
        );
        c.requestSequence(chat);
        c.registerLauncher(TutorialEnum.selectModeButtons, () async {
          calls.add(TutorialEnum.selectModeButtons);
        });
        await tester.pump();
        expect(calls, isEmpty);
      },
    );

    test('an owner wins over an opener for the same tutorial', () {
      final calls = <String>[];
      final c = TutorialOverlayController(
        progress: const FakeTutorialProgress(),
      );
      c.registerLauncher(
        TutorialEnum.readingAssistance,
        () async => calls.add('opener'),
        role: TutorialLaunchRole.opener,
      );
      c.registerLauncher(
        TutorialEnum.readingAssistance,
        () async => calls.add('owner'),
      );
      c.requestSequence(chat);
      expect(calls, ['owner']);
    });

    testWidgets('an opener that mounts the owner hands off to it', (
      tester,
    ) async {
      final calls = <String>[];
      final c = TutorialOverlayController(
        progress: const FakeTutorialProgress(),
      );
      // The opener's whole job: make the owner exist. Mirrors the chat opening
      // its toolbar so SelectModeButtons can mount.
      c.registerLauncher(TutorialEnum.readingAssistance, () async {
        calls.add('opener');
        c.registerLauncher(
          TutorialEnum.readingAssistance,
          () async => calls.add('owner'),
        );
      }, role: TutorialLaunchRole.opener);
      c.requestSequence(chat);
      await tester.pump();
      expect(calls, ['opener', 'owner']);
    });

    testWidgets(
      'the owner mounting mid-preparation does not launch underneath it',
      (tester) async {
        final calls = <String>[];
        final c = TutorialOverlayController(
          progress: const FakeTutorialProgress(),
        );
        c.registerLauncher(TutorialEnum.readingAssistance, () async {
          c.registerLauncher(
            TutorialEnum.readingAssistance,
            () async => calls.add('owner'),
          );
          // Preparation continues after the owner mounts; the owner must wait.
          await Future<void>.microtask(() {});
          calls.add('opener-done');
        }, role: TutorialLaunchRole.opener);
        c.requestSequence(chat);
        await tester.pump();
        expect(calls, ['opener-done', 'owner']);
      },
    );

    test('unregistering falls back to the opener', () {
      final calls = <String>[];
      final c = TutorialOverlayController(
        progress: const FakeTutorialProgress(),
      );
      Future<void> opener() async => calls.add('opener');
      Future<void> owner() async => calls.add('owner');
      c.registerLauncher(
        TutorialEnum.readingAssistance,
        opener,
        role: TutorialLaunchRole.opener,
      );
      c.registerLauncher(TutorialEnum.readingAssistance, owner);
      c.unregisterLauncher(TutorialEnum.readingAssistance, owner);
      c.requestSequence(chat);
      expect(calls, ['opener']);
    });

    test('unregistering a launcher that was replaced leaves the new one', () {
      // Two hosts can own the same tutorial at different times (the greeting
      // fires on the map or a course plan). The one that left must not take the
      // current registration with it.
      final calls = <String>[];
      final c = TutorialOverlayController(
        progress: const FakeTutorialProgress(),
      );
      Future<void> first() async => calls.add('first');
      Future<void> second() async => calls.add('second');
      c.registerLauncher(TutorialEnum.readingAssistance, first);
      c.registerLauncher(TutorialEnum.readingAssistance, second);
      c.unregisterLauncher(TutorialEnum.readingAssistance, first);
      c.requestSequence(chat);
      expect(calls, ['second']);
    });

    test(
      'a sequence with no registered host stays armed rather than failing',
      () {
        final c = TutorialOverlayController(
          progress: const FakeTutorialProgress(),
        );
        expect(c.requestSequence(chat), true);
        expect(c.state.tutorialType, TutorialEnum.readingAssistance);
        expect(c.state.model.activeTutorial, isNull);
      },
    );
  });
  // ===========================================================================
  // The welcome greeting: shown as a vocabulary word when we resolved a real
  // L2 one, as plain text otherwise. See tutorials.instructions.md.
  // ===========================================================================
  group('soleLemmaToken', () {
    PangeaToken token(String content, String pos) => PangeaToken(
      text: PangeaTokenText(
        content: content,
        length: content.length,
        offset: 0,
      ),
      lemma: Lemma(text: content, saveVocab: true, form: content),
      pos: pos,
      morph: const {},
    );

    test('a bare word is the word', () {
      expect(
        soleLemmaToken([token('Welcome', 'intj')])?.text.content,
        'Welcome',
      );
    });

    test(
      "punctuation around the word is ignored — the regression: the greeting "
      "carries its language's own marks, and counting raw tokens rejected "
      'every punctuated greeting',
      () {
        final tokens = [
          token('¡', 'punct'),
          token('Bienvenido', 'intj'),
          token('!', 'punct'),
        ];
        expect(soleLemmaToken(tokens)?.text.content, 'Bienvenido');
      },
    );

    test('a trailing mark after a space is ignored too (French)', () {
      final tokens = [token('Bonjour', 'intj'), token('!', 'punct')];
      expect(soleLemmaToken(tokens)?.text.content, 'Bonjour');
    });

    test('two real words is ambiguous — no word card rather than a guess', () {
      final tokens = [token('Buenos', 'adj'), token('días', 'noun')];
      expect(soleLemmaToken(tokens), isNull);
    });

    test('nothing but punctuation resolves to no word', () {
      expect(soleLemmaToken([token('!', 'punct')]), isNull);
      expect(soleLemmaToken([]), isNull);
    });
  });

  group('TutorialGreeting', () {
    PangeaToken token() => PangeaToken(
      text: PangeaTokenText(content: 'Bienvenido', length: 10, offset: 0),
      lemma: Lemma(text: 'bienvenido', saveVocab: true, form: 'Bienvenido'),
      // What a greeting actually tags as. A function word, so it will never be
      // reported "new" — the bubble still renders, just without the green.
      pos: 'intj',
      morph: const {},
    );

    test('a tokenized L2 greeting is a bubble', () {
      final greeting = TutorialGreeting(
        'Bienvenido',
        token: token(),
        langCode: 'es',
      );
      expect(greeting.isBubble, isTrue);
    });

    test('the greeting shows Next whether or not its word can be tapped, since '
        'tapping it only opens the word', () async {
      final l10n = await lookupL10n(const Locale('en'));
      for (final greeting in [
        TutorialGreeting('Bienvenido', token: token(), langCode: 'es'),
        const TutorialGreeting('Welcome!'),
      ]) {
        expect(
          TutorialOverlayWidget.showsNext(
            data: TutorialModel.welcome(greeting).dataAt(0),
            style: TutorialEnum.welcome.stepTemplates.single.resolve(
              l10n,
              const [],
            ),
          ),
          isTrue,
          reason: greeting.word,
        );
      }
    });

    test('a greeting with no token is not a bubble — the fallback paths leave '
        'the word in a language the learner already speaks', () {
      expect(const TutorialGreeting('Welcome').isBubble, isFalse);
    });

    test('a token with no language is not a bubble', () {
      expect(TutorialGreeting('Bienvenido', token: token()).isBubble, isFalse);
    });
  });

  group('TutorialModel.welcome', () {
    test('a tokenized L2 greeting is carried as a bubble', () {
      final greeting = TutorialGreeting(
        'Bienvenido',
        token: PangeaToken(
          text: PangeaTokenText(content: 'Bienvenido', length: 10, offset: 0),
          lemma: Lemma(text: 'bienvenido', saveVocab: true, form: 'Bienvenido'),
          pos: 'intj',
          morph: const {},
        ),
        langCode: 'es',
      );
      final data = TutorialModel.welcome(greeting).dataAt(0);
      expect(data.wordBubble!()!.isBubble, isTrue);
    });

    test('a greeting that could not be tokenized is carried as plain text', () {
      final data = TutorialModel.welcome(
        const TutorialGreeting('Welcome'),
      ).dataAt(0);
      expect(data.wordBubble!()!.isBubble, isFalse);
    });

    test('the copy takes NO runtime arguments — the word is shown above the '
        'sentence, never spliced into it, so no word order is assumed', () {
      final data = TutorialModel.welcome(
        const TutorialGreeting('Welcome'),
      ).dataAt(0);
      expect(data.resolvedTooltipArgs, isEmpty);
    });

    test('the greeting step carries no target and needs no host state', () {
      final data = TutorialModel.welcome(
        const TutorialGreeting('Welcome'),
      ).dataAt(0);
      expect(data.hasSpotlight, isFalse);
      expect(data.isArmed, isFalse);
      expect(data.canShowNextStep(), isTrue);
    });
  });

  // ===========================================================================
  // Which armed steps may be put back on screen
  // ===========================================================================
  group('the scrim, and which steps withhold it', () {
    // Only ONE step drops the scrim now, and only for a visual reason: the map
    // introduction is about the whole screen, so darkening the screen works
    // against it. It still advances on a tap like any other step.
    //
    // The pin step used to drop it too, because it shimmered every two-role pin
    // and a cut-out could not match an 8px dot. Pointing at ONE activity, at a
    // guaranteed mid tier, with a padded circular hole, removed that reason —
    // and with it the whole shimmer path and the undimmed-armed step kind.
    test('the map introduction is the one step without a scrim', () {
      expect(TutorialEnum.worldMap.stepTemplates.first.dimsBackground, isFalse);
      for (final tutorial in TutorialEnum.values) {
        for (var i = 0; i < tutorial.stepCount; i++) {
          final expected = !(tutorial == TutorialEnum.worldMap && i == 0);
          expect(
            tutorial.stepTemplates[i].dimsBackground,
            expected,
            reason: '$tutorial step $i',
          );
        }
      }
    });

    test('the pin step lights something, so it keeps its scrim', () {
      expect(TutorialEnum.worldMap.stepTemplates.last.dimsBackground, isTrue);
    });

    test('the greeting is the one step without a Skip control — it fronts a '
        'longer run, and "Skip" there is ambiguous between "skip this hello" '
        'and "skip the walkthrough"', () {
      for (final tutorial in TutorialEnum.values) {
        for (var i = 0; i < tutorial.stepCount; i++) {
          expect(
            tutorial.stepTemplates[i].showsSkip,
            tutorial != TutorialEnum.welcome,
            reason: '$tutorial step $i',
          );
        }
      }
    });

    test('the course plan keeps its scrim throughout — every one of its steps '
        'lights something, so there is something to cut out of', () {
      for (final template in TutorialEnum.coursePlan.stepTemplates) {
        expect(template.dimsBackground, isTrue);
      }
    });
  });

  // Which cards light something to tap, and so show no Next (#10106). Open
  // sessions and the role picker are absent because their host arms them.
  test('the cards that light something to tap', () {
    expect(
      {
        for (final tutorial in TutorialEnum.values)
          tutorial: [
            for (var i = 0; i < tutorial.stepCount; i++)
              if (tutorial.stepTemplates[i].lightsTapTarget) i,
          ],
      }..removeWhere((_, steps) => steps.isEmpty),
      {
        TutorialEnum.worldMap: [1],
        TutorialEnum.appTour: [1, 2, 3, 4, 5],
        TutorialEnum.readingAssistance: [0],
        TutorialEnum.selectModeButtons: [0, 1, 2, 3],
      },
    );
  });

  // Which cards carry the sequence-wide Skip control. The interesting case is
  // the one-step run: skipping there is the same act as finishing, which a tap
  // anywhere already performs. See tutorials.instructions.md, "Skip ends the
  // whole walkthrough".
  group('TutorialOverlayWidget.showsSkip', () {
    const plain = TutorialStepStyle(tooltip: 'x', tooltipSize: Size(1, 1));
    const branch = TutorialStepStyle(
      tooltip: 'x',
      tooltipSize: Size(1, 1),
      choices: [(label: 'yes', outcome: TutorialChoiceOutcome.advance)],
    );
    const optedOut = TutorialStepStyle(
      tooltip: 'x',
      tooltipSize: Size(1, 1),
      showsSkip: false,
    );

    bool shows(TutorialStepStyle style, int totalSteps) =>
        TutorialOverlayWidget.showsSkip(
          sequenceKind: TutorialSequenceKind.chat,
          style: style,
          totalSteps: totalSteps,
        );

    test('a multi-step run carries it', () {
      expect(shows(plain, 2), isTrue);
      expect(shows(plain, 6), isTrue);
    });

    test('a one-step run does not — skipping it IS finishing it', () {
      expect(shows(plain, 1), isFalse);
    });

    test('a branch never carries it: its decline choice IS the skip', () {
      expect(shows(branch, 6), isFalse);
    });

    test('a step that opts out never carries it (the greeting)', () {
      expect(shows(optedOut, 6), isFalse);
    });

    test('an uncatalogued sequence has nothing to skip out of', () {
      expect(
        TutorialOverlayWidget.showsSkip(
          sequenceKind: null,
          style: plain,
          totalSteps: 6,
        ),
        isFalse,
      );
    });

    // The rule reads the RUN's total, so the seen-filter narrowing a longer
    // walkthrough down to its last remaining step drops the control too.
    test('the one-step rule is about the run, not the tutorial', () {
      final narrowed = TutorialOverlayStateMachine([
        TutorialEnum.readingAssistance,
      ]);
      expect(narrowed.totalStepsInSequence, 1);
      expect(shows(plain, narrowed.totalStepsInSequence), isFalse);
    });
  });
}
