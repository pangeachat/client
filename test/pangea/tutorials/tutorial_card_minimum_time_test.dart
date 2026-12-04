import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/features/overlay/any_state_holder.dart';
import 'package:fluffychat/features/tutorials/tutorial_constants.dart';
import 'package:fluffychat/features/tutorials/tutorial_enum.dart';
import 'package:fluffychat/features/tutorials/tutorial_model.dart';
import 'package:fluffychat/features/tutorials/tutorial_overlay_controller.dart';
import 'package:fluffychat/features/tutorials/tutorial_sequences.dart';
import 'package:fluffychat/features/tutorials/tutorial_step_model.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'fake_tutorial_progress.dart';

/// #9872 — a card answers nothing for its first moment on screen
/// ([TutorialConstants.minimumCardTime]), so a quick second tap meant for the
/// card before cannot move past it unseen. Keyboard and screen-reader users
/// wait the same moment and no longer (tutorials.instructions.md
/// § Accessibility). The learner's own touch on an armed step's lit target,
/// and Escape, stay immediate.
void main() {
  const targetId = 'tutorial-minimum-time-target';
  const targetLabel = 'lit target';
  const messageKey = ValueKey('tutorial-message');

  /// Off every card: on the scrim, where a tap means "next".
  const scrimPoint = Offset(20, 20);

  late L10n l10n;
  late BuildContext hostContext;
  late Map<TutorialEnum, int> saved;
  late TutorialOverlayController controller;
  late int targetTaps;

  setUpAll(() async {
    // Real async (a deferred library); the fake clock in a test body never
    // gets to it.
    l10n = await lookupL10n(const Locale('en'));
  });

  setUp(() {
    MatrixState.pAnyState = PangeaAnyState();
    saved = {};
    targetTaps = 0;
    controller = TutorialOverlayController(
      progress: FakeTutorialProgress(
        // The chat walkthrough from its select-mode tutorial on: four tap
        // steps and one more, so every card carries Skip.
        seen: const {TutorialEnum.readingAssistance},
        progressLog: saved,
      ),
    );
  });

  Widget app() {
    final target = MatrixState.pAnyState.layerLinkAndKey(targetId);
    return MaterialApp(
      locale: const Locale('en'),
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      home: Scaffold(
        body: Builder(
          builder: (context) {
            hostContext = context;
            return Stack(
              children: [
                Positioned(
                  left: 100,
                  top: 300,
                  child: SizedBox(
                    key: target.key,
                    width: 160,
                    height: 48,
                    child: TextButton(
                      onPressed: () => targetTaps++,
                      child: const Text(targetLabel),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  /// The overlay asks for a frame every frame while it is up (its target
  /// monitor), so pumpAndSettle never settles: pump a fixed few instead.
  Future<void> frames(WidgetTester tester, [int count = 4]) async {
    for (var i = 0; i < count; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
  }

  /// The app and its localizations, which load a frame or two after the
  /// first pump; the host context exists only once they have.
  Future<void> pumpApp(WidgetTester tester) async {
    await tester.pumpWidget(app());
    await frames(tester);
  }

  /// Long enough for a tap step's card to go and the next one to show.
  Future<void> transition(WidgetTester tester) =>
      tester.pump(const Duration(milliseconds: 400));

  /// The rest of the card's first moment on screen.
  Future<void> waitOutFirstMoment(WidgetTester tester) =>
      tester.pump(TutorialConstants.minimumCardTime);

  /// Hosts [tutorial] with every step built by [stepData].
  void host(TutorialEnum tutorial, TutorialStepData Function() stepData) {
    controller.registerLauncher(tutorial, () async {
      controller.launchTutorial(
        context: hostContext,
        tutorial: TutorialModel(
          tutorialType: tutorial,
          stepsData: List.generate(tutorial.stepCount, (_) => stepData()),
        ),
        isFocused: true,
      );
    });
  }

  /// The chat walkthrough's select-mode tutorial: four cards about the app,
  /// centered over the scrim.
  Future<void> startChatWalkthrough(WidgetTester tester) async {
    await pumpApp(tester);
    host(
      TutorialEnum.selectModeButtons,
      () => TutorialStepData(canShowNextStep: () => true),
    );
    expect(
      controller.requestSequence(TutorialSequences.chatTutorialSequence),
      isTrue,
    );
    await frames(tester);
  }

  /// The role picker's one armed step, lighting the harness target.
  Future<void> startArmedStep(WidgetTester tester) async {
    await pumpApp(tester);
    final signal = ValueNotifier(0);
    addTearDown(signal.dispose);
    host(
      TutorialEnum.activityRoles,
      () => TutorialStepData.single(
        targetKey: targetId,
        canShowNextStep: () => true,
        arming: TutorialStepArming(signal: signal, isSatisfied: () => false),
      ),
    );
    controller.requestSequence(TutorialSequences.activityRolesSequence);
    await frames(tester);
  }

  /// What a screen reader's double-tap on the message does.
  void activateMessage(WidgetTester tester) {
    final message = tester.getSemantics(find.byKey(messageKey));
    message.owner!.performAction(message.id, SemanticsAction.tap);
  }

  int stepIndex() => controller.state.model.stepIndex;

  testWidgets('a quick second tap cannot pass a card that has just appeared', (
    tester,
  ) async {
    await startChatWalkthrough(tester);
    expect(stepIndex(), 0);

    // The run's first card waits its moment too: the tap that opened the
    // chat may still be coming down.
    await tester.tapAt(scrimPoint);
    await transition(tester);
    expect(stepIndex(), 0);

    await waitOutFirstMoment(tester);
    await tester.tapAt(scrimPoint);
    await transition(tester);
    expect(stepIndex(), 1);

    // The double-click: its second tap lands as the next card shows.
    await frames(tester, 2);
    await tester.tapAt(scrimPoint);
    await transition(tester);
    expect(stepIndex(), 1, reason: 'the second card stays up');
    expect(find.text(l10n.selectModeTutorialTranslate), findsOneWidget);

    await waitOutFirstMoment(tester);
    await tester.tapAt(scrimPoint);
    await transition(tester);
    expect(stepIndex(), 2);
  });

  testWidgets(
    'a keyboard or screen reader waits the same moment, and no longer',
    (tester) async {
      final handle = tester.ensureSemantics();
      await startChatWalkthrough(tester);

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await transition(tester);
      expect(stepIndex(), 0);

      await waitOutFirstMoment(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await transition(tester);
      expect(stepIndex(), 1);

      activateMessage(tester);
      await transition(tester);
      expect(stepIndex(), 1);

      await waitOutFirstMoment(tester);
      activateMessage(tester);
      await transition(tester);
      expect(stepIndex(), 2);

      handle.dispose();
    },
  );

  testWidgets(
    "Skip waits the same moment, so a stray tap can't end the walkthrough",
    (tester) async {
      await startChatWalkthrough(tester);

      await tester.tap(find.text(l10n.skip));
      await frames(tester);
      expect(controller.hasActiveSequence, isTrue);

      await waitOutFirstMoment(tester);
      await tester.tap(find.text(l10n.skip));
      await frames(tester);
      expect(controller.hasActiveSequence, isFalse);
      expect(
        saved[TutorialEnum.selectModeButtons],
        TutorialEnum.selectModeButtons.stepCount,
        reason: 'marked seen',
      );
    },
  );

  testWidgets("Android's Back waits the same moment, then skips", (
    tester,
  ) async {
    await startChatWalkthrough(tester);

    expect(MatrixState.pAnyState.dismissOverlay(), isTrue);
    await frames(tester);
    expect(controller.hasActiveSequence, isTrue);

    await waitOutFirstMoment(tester);
    MatrixState.pAnyState.dismissOverlay();
    await frames(tester);
    expect(controller.hasActiveSequence, isFalse);
  });

  testWidgets("Android's Back moves on from the greeting, which has no Skip", (
    tester,
  ) async {
    await pumpApp(tester);
    host(
      TutorialEnum.welcome,
      () => TutorialStepData(canShowNextStep: () => true),
    );
    controller.requestSequence(TutorialSequences.worldOrientationSequence);
    await frames(tester);
    await waitOutFirstMoment(tester);

    MatrixState.pAnyState.dismissOverlay();
    await transition(tester);
    expect(controller.isCurrentTutorial(TutorialEnum.worldMap), isTrue);
  });

  testWidgets('Escape skips at once, in the first moment too', (tester) async {
    await startChatWalkthrough(tester);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await frames(tester);
    expect(controller.hasActiveSequence, isFalse);
  });

  testWidgets("a branch's answers wait the same moment", (tester) async {
    await pumpApp(tester);
    host(
      TutorialEnum.appTour,
      () => TutorialStepData(canShowNextStep: () => true),
    );
    controller.requestSequence(TutorialSequences.appTourSequence);
    await frames(tester);

    await tester.tap(find.text(l10n.tutorialAppTourDecline));
    await frames(tester);
    expect(controller.hasActiveSequence, isTrue);

    await tester.tap(find.text(l10n.tutorialAppTourAccept));
    await transition(tester);
    expect(stepIndex(), 0);

    await waitOutFirstMoment(tester);
    await tester.tap(find.text(l10n.tutorialAppTourAccept));
    await transition(tester);
    expect(stepIndex(), 1);
  });

  group('an armed card', () {
    testWidgets('a tap off its spotlight waits before it dismisses', (
      tester,
    ) async {
      await startArmedStep(tester);

      await tester.tapAt(scrimPoint);
      await frames(tester);
      expect(controller.hasActiveSequence, isTrue);

      await waitOutFirstMoment(tester);
      await tester.tapAt(scrimPoint);
      await frames(tester);
      expect(controller.hasActiveSequence, isFalse);
      expect(saved[TutorialEnum.activityRoles], 1, reason: 'marked seen');
      expect(targetTaps, 0);
    });

    testWidgets(
      "the learner's touch on the lit target reaches it and completes the "
      'step at once',
      (tester) async {
        await startArmedStep(tester);

        await tester.tap(find.text(targetLabel));
        await frames(tester);
        expect(targetTaps, 1);
        expect(controller.hasActiveSequence, isFalse);
        expect(saved[TutorialEnum.activityRoles], 1);
      },
    );
  });
}
