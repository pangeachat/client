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
  /// ([TutorialTooltipWidget.isMessageOnly]).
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
    final onActivate = this.onActivate;
    // The outer box is only the room kept for the card: it takes no taps and
    // draws nothing, so where a short card leaves part of it empty, what is
    // under that part (a lit role, say) can still be seen and tapped. The tap
    // surface and the shadow are the card's own size.
    return SizedBox(
      width: width + padding * 2,
      height: height + padding,
      child: Align(
        alignment: alignment,
        child: MouseRegion(
          cursor: onActivate != null
              ? SystemMouseCursors.click
              : SystemMouseCursors.basic,
          // Pointer only: the card's accessible tap is the message's. A tap
          // on the card does what a tap on the scrim does instead of falling
          // through onto the pointer layer beneath.
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            excludeFromSemantics: true,
            onTap: onActivate,
            child: Material(
              color: Colors.transparent,
              elevation: 4,
              child: Padding(
                padding: EdgeInsets.fromLTRB(padding, 0, padding, padding),
                // The width is the step's; the height is at most the step's,
                // and only a message-only card takes less.
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    minWidth: width,
                    maxWidth: width,
                    maxHeight: height,
                  ),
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
      ),
    );
  }
}
