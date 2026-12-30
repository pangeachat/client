import 'package:flutter/material.dart';

import 'package:fluffychat/features/tutorials/tutorial_copy.dart';
import 'package:fluffychat/features/tutorials/tutorial_step_model.dart';
import 'package:fluffychat/features/tutorials/tutorial_tooltip_widget.dart';

class TutorialTooltipContainerWidget extends StatelessWidget {
  final double width;
  final double height;
  final double padding;
  final String text;

  /// Skips the whole running sequence. Null hides the control — see
  /// [TutorialOverlayWidget.showsSkip] for which cards go without it. An armed
  /// card keeps it: a tap there completes the step wherever it lands, and the
  /// Skip label just says so honestly.
  final VoidCallback? onSkip;

  /// Moves on to the next card. Null hides the button — see
  /// [TutorialOverlayWidget.showsNext].
  final VoidCallback? onNext;

  final int currentStep;
  final int totalSteps;

  /// A branch step's answers, forwarded to the card so they render inside it.
  /// Each is a real labelled button so it is reachable on its own — the overlay
  /// hides everything under it from assistive tech.
  final List<({String label, TutorialChoiceOutcome outcome})> choices;
  final void Function(TutorialChoiceOutcome) onChoice;

  /// See [TutorialStepData.wordBubble].
  final TutorialGreeting? wordBubble;

  /// See [TutorialTooltipWidget.onActivate] and
  /// [TutorialTooltipWidget.activateHint].
  final VoidCallback? onActivate;
  final String? activateHint;

  /// Where a card shorter than [height] sits in the room kept for it: against
  /// the edge nearest what it describes. Only a message-only card is shorter
  /// (see [TutorialTooltipWidget]).
  final Alignment alignment;

  const TutorialTooltipContainerWidget({
    super.key,
    required this.width,
    required this.height,
    required this.text,
    this.padding = 8.0,
    this.onSkip,
    this.onNext,
    required this.currentStep,
    required this.totalSteps,
    this.choices = const [],
    required this.onChoice,
    this.wordBubble,
    this.onActivate,
    this.activateHint,
    this.alignment = Alignment.topCenter,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      elevation: 4,
      child: SizedBox(
        width: width + padding * 2,
        height: height + padding,
        child: Align(
          alignment: Alignment.topCenter,
          child: SizedBox(
            width: width,
            height: height,
            child: Align(
              alignment: alignment,
              // The width stays the step's; only the height can be less.
              child: SizedBox(
                width: width,
                child: TutorialTooltipWidget(
                  text: text,
                  currentStep: currentStep,
                  totalSteps: totalSteps,
                  onSkip: onSkip,
                  onNext: onNext,
                  choices: choices,
                  onChoice: onChoice,
                  wordBubble: wordBubble,
                  onActivate: onActivate,
                  activateHint: activateHint,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
