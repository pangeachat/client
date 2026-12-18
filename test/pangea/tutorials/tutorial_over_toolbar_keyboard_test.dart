import 'dart:ui' show ViewFocusDirection, ViewFocusEvent, ViewFocusState;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import 'package:fluffychat/features/overlay/any_state_holder.dart';
import 'package:fluffychat/features/overlay/overlay.dart';
import 'package:fluffychat/features/overlay/overlay_display_details.dart';
import 'package:fluffychat/features/tutorials/tutorial_enum.dart';
import 'package:fluffychat/features/tutorials/tutorial_model.dart';
import 'package:fluffychat/features/tutorials/tutorial_overlay_controller.dart';
import 'package:fluffychat/features/tutorials/tutorial_sequences.dart';
import 'package:fluffychat/features/tutorials/tutorial_step_model.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'fake_tutorial_progress.dart';

/// The chat walkthrough with a keyboard. Its first card opens the message
/// toolbar behind it, and both are keyboard-modal: the card in front has to
/// keep the keyboard, and the toolbar has to get it when the card goes.
void main() {
  const toolbarKey = 'toolbar';
  const message = 'tutorial message';

  late BuildContext chatContext;
  late TutorialOverlayController controller;
  late FocusNode composer;
  late FocusNode chatButton;

  setUpAll(() async {
    // Real async (a deferred library); the fake clock in a test body never
    // gets to it.
    await lookupL10n(const Locale('en'));
  });

  setUp(() {
    MatrixState.pAnyState = PangeaAnyState();
    controller = TutorialOverlayController(
      progress: const FakeTutorialProgress(),
    );
    composer = FocusNode(debugLabel: 'composer');
    chatButton = FocusNode(debugLabel: 'chat button');
  });

  tearDown(() {
    MatrixState.pAnyState.closeAllOverlays(force: true);
    composer.dispose();
    chatButton.dispose();
  });

  bool toolbarOpen() =>
      MatrixState.pAnyState.isOverlayOpen(overlayKey: toolbarKey);

  /// What `showToolbar` does when a tutorial step opens the toolbar.
  Future<void> openToolbar() async {
    OverlayUtil.showOverlay(
      context: chatContext,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextButton(onPressed: () {}, child: const Text('Translate')),
          TextButton(onPressed: () {}, child: const Text('Listen')),
        ],
      ),
      displayDetails: const CenteredOverlayDisplayDetails(
        overlayKey: toolbarKey,
        bypassBlockingOverlays: true,
        blockSemantics: true,
        keyboardModal: true,
      ),
    );
  }

  Future<void> closeToolbar() async =>
      MatrixState.pAnyState.closeOverlay(toolbarKey);

  void host(
    TutorialEnum tutorial,
    List<TutorialStepData> stepsData, {
    Duration? prepares,
  }) => controller.registerLauncher(tutorial, () async {
    if (prepares != null) await Future.delayed(prepares);
    controller.launchTutorial(
      context: chatContext,
      tutorial: TutorialModel(tutorialType: tutorial, stepsData: stepsData),
      isFocused: true,
    );
  });

  /// As in the app: a router, whose root navigator holds the tutorial card,
  /// and the chat and its toolbar in a navigator of their own behind it.
  Widget app() => MaterialApp.router(
    locale: const Locale('en'),
    localizationsDelegates: L10n.localizationsDelegates,
    supportedLocales: L10n.supportedLocales,
    routerConfig: GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (_, _) => Scaffold(
            body: Navigator(
              onGenerateRoute: (_) => MaterialPageRoute(
                builder: (context) {
                  chatContext = context;
                  return Column(
                    children: [
                      TextButton(
                        focusNode: chatButton,
                        onPressed: () {},
                        child: const Text('chat button'),
                      ),
                      Material(child: TextField(focusNode: composer)),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      ],
    ),
  );

  /// The overlay asks for a frame every frame while it is up (its target
  /// monitor), so pumpAndSettle never settles. Long enough for one card to go
  /// and the next to come up and answer.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
    await tester.sendKeyEvent(key);
    await settle(tester);
  }

  String focused() =>
      FocusManager.instance.primaryFocus?.debugLabel ?? '<none>';

  bool isFocused(WidgetTester tester, String label) =>
      Focus.of(tester.element(find.text(label))).hasPrimaryFocus;

  /// With [cardRebuilt], the second tutorial's host is not ready when the first
  /// one ends, so the card is gone for a moment and a new one comes up.
  Future<void> startWalkthrough(
    WidgetTester tester, {
    bool cardRebuilt = false,
  }) async {
    final step = TutorialStepData(canShowNextStep: () => true);
    host(TutorialEnum.readingAssistance, [
      TutorialStepData(onTap: openToolbar, canShowNextStep: toolbarOpen),
    ]);
    host(TutorialEnum.selectModeButtons, [
      step,
      step,
      step,
      TutorialStepData(onTap: closeToolbar, canShowNextStep: () => true),
    ], prepares: cardRebuilt ? const Duration(milliseconds: 250) : null);
    host(TutorialEnum.writingAssistance, [
      TutorialStepData(
        onTap: () async => composer.requestFocus(),
        canShowNextStep: () => true,
      ),
    ]);
    controller.requestSequence(TutorialSequences.chatTutorialSequence);
    await settle(tester);
    expect(find.text('1 / 6'), findsOneWidget);
  }

  testWidgets('Enter moves past every card, and Tab stays in each', (
    tester,
  ) async {
    await tester.pumpWidget(app());
    await settle(tester);
    await startWalkthrough(tester);

    for (var card = 1; card <= 6; card++) {
      expect(find.text('$card / 6'), findsOneWidget);
      expect(focused(), message, reason: 'card $card');

      await press(tester, LogicalKeyboardKey.tab);
      expect(isFocused(tester, 'Skip'), isTrue, reason: 'card $card');
      // The last card, about the message box, is the only one that lights
      // nothing to tap.
      if (card == 6) {
        await press(tester, LogicalKeyboardKey.tab);
        expect(isFocused(tester, 'Next'), isTrue);
      } else {
        expect(find.text('Next'), findsNothing, reason: 'card $card');
      }
      await press(tester, LogicalKeyboardKey.tab);
      expect(focused(), message, reason: 'card $card');

      await press(tester, LogicalKeyboardKey.enter);
    }

    expect(controller.hasActiveSequence, isFalse);
    expect(focused(), 'composer');
  });

  testWidgets('a card closed over the toolbar leaves focus in the toolbar', (
    tester,
  ) async {
    await tester.pumpWidget(app());
    await settle(tester);
    chatButton.requestFocus();
    await settle(tester);
    await startWalkthrough(tester);
    await press(tester, LogicalKeyboardKey.enter);
    expect(find.text('2 / 6'), findsOneWidget);

    await press(tester, LogicalKeyboardKey.escape);
    expect(controller.hasActiveSequence, isFalse);
    expect(toolbarOpen(), isTrue);
    await press(tester, LogicalKeyboardKey.tab);
    expect(isFocused(tester, 'Translate'), isTrue);

    await press(tester, LogicalKeyboardKey.escape);
    expect(toolbarOpen(), isFalse);
    expect(focused(), 'chat button');
  });

  for (final cardRebuilt in [false, true]) {
    testWidgets('a card closed after the toolbar hands focus back to the chat'
        '${cardRebuilt ? ', even one rebuilt over the toolbar' : ''}', (
      tester,
    ) async {
      await tester.pumpWidget(app());
      await settle(tester);
      chatButton.requestFocus();
      await settle(tester);
      await startWalkthrough(tester, cardRebuilt: cardRebuilt);
      for (var card = 1; card <= 5; card++) {
        await press(tester, LogicalKeyboardKey.enter);
      }
      expect(find.text('6 / 6'), findsOneWidget);
      expect(toolbarOpen(), isFalse);

      await press(tester, LogicalKeyboardKey.escape);
      expect(controller.hasActiveSequence, isFalse);
      expect(focused(), 'chat button');
    });
  }

  /// What the browser reports as the app loses or regains focus. Answering a
  /// regained one, the framework focuses the page.
  void viewFocus(WidgetTester tester, ViewFocusState state) =>
      tester.binding.platformDispatcher.onViewFocusChange!(
        ViewFocusEvent(
          viewId: tester.view.viewId,
          state: state,
          direction: ViewFocusDirection.forward,
        ),
      );

  Future<void> leaveAndReturn(WidgetTester tester) async {
    viewFocus(tester, ViewFocusState.unfocused);
    await settle(tester);
    viewFocus(tester, ViewFocusState.focused);
    await settle(tester);
  }

  testWidgets('a card keeps the keyboard when the app regains focus', (
    tester,
  ) async {
    await tester.pumpWidget(app());
    await settle(tester);
    composer.requestFocus();
    await settle(tester);

    // The app has no focus when the card opens, then the card brings it back.
    viewFocus(tester, ViewFocusState.unfocused);
    await settle(tester);
    await startWalkthrough(tester);
    viewFocus(tester, ViewFocusState.focused);
    await settle(tester);
    expect(focused(), message);

    await leaveAndReturn(tester);
    expect(focused(), message);
  });

  testWidgets('focus on what a start-page card lights stays there', (
    tester,
  ) async {
    await tester.pumpWidget(app());
    await settle(tester);
    host(TutorialEnum.activityRoles, [
      TutorialStepData(
        canShowNextStep: () => true,
        arming: TutorialStepArming(signal: composer, isSatisfied: () => false),
      ),
    ]);
    controller.requestSequence(TutorialSequences.activityRolesSequence);
    await settle(tester);
    expect(focused(), message);

    // As a screen reader does, moving to the lit target.
    chatButton.requestFocus();
    await settle(tester);
    await leaveAndReturn(tester);
    expect(focused(), 'chat button');
  });
}
