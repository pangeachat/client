import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/features/tutorials/tutorial_enum.dart';
import 'package:fluffychat/features/tutorials/tutorial_model.dart';
import 'package:fluffychat/features/tutorials/tutorial_overlay_state_machine.dart';
import 'package:fluffychat/features/tutorials/tutorial_overlay_widget.dart';
import 'package:fluffychat/features/tutorials/tutorial_sequences.dart';
import 'package:fluffychat/features/tutorials/tutorial_step_model.dart';
import 'package:fluffychat/features/tutorials/tutorial_tooltip_container_widget.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/widgets/matrix.dart';

/// #10373: a card that fits above what it lit only by running into the top
/// safe-area inset (a phone's status bar, or the bar a phone's browser lays
/// over the page) goes below instead, where it can be read.
void main() {
  const targetId = 'tutorial-top-inset-target';
  const targetTop = 300.0;
  const targetHeight = 40.0;

  Widget harness(double topInset) {
    final target = MatrixState.pAnyState.layerLinkAndKey(targetId);
    const type = TutorialEnum.writingAssistance;
    return MaterialApp(
      locale: const Locale('en'),
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(padding: EdgeInsets.only(top: topInset)),
        child: child!,
      ),
      home: Scaffold(
        body: Stack(
          children: [
            Positioned(
              left: 100,
              top: targetTop,
              child: CompositedTransformTarget(
                link: target.link,
                child: SizedBox(
                  key: target.key,
                  width: 40,
                  height: targetHeight,
                ),
              ),
            ),
            TutorialOverlayWidget(
              model: TutorialOverlayState(
                activeTutorial: TutorialModel(
                  tutorialType: type,
                  stepsData: List.generate(
                    type.stepCount,
                    (_) => TutorialStepData.single(
                      targetKey: targetId,
                      canShowNextStep: () => true,
                    ),
                  ),
                ),
                stepIndex: 0,
              ),
              sequenceKind: TutorialSequenceKind.chat,
              forward: () {},
              reset: () {},
              skipSequence: () {},
              setTutorialTransitioning: (_) {},
              completedSteps: 1,
              totalSteps: 1,
            ),
          ],
        ),
      ),
    );
  }

  /// The overlay asks for a frame every frame while it is up, so
  /// pumpAndSettle never settles.
  Future<Rect> cardWithInset(WidgetTester tester, double topInset) async {
    tester.view.physicalSize = const Size(390, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(harness(topInset));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }

    expect(tester.takeException(), isNull);
    return tester.getRect(find.byType(TutorialTooltipContainerWidget));
  }

  testWidgets('a card that would run into the top inset goes below', (
    tester,
  ) async {
    final clear = await cardWithInset(tester, 0);
    expect(clear.bottom, lessThanOrEqualTo(targetTop));

    // An inset that reaches just past where the card sat.
    final inset = clear.top + 1;
    final card = await cardWithInset(tester, inset);
    expect(card.top, greaterThanOrEqualTo(targetTop + targetHeight));
  });

  testWidgets('a card that clears the top inset stays above', (tester) async {
    final clear = await cardWithInset(tester, 0);

    final card = await cardWithInset(tester, clear.top - 20);
    expect(card, clear);
  });
}
