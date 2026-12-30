import 'package:flutter/material.dart';

import 'package:fluffychat/config/app_config.dart';
import 'package:fluffychat/config/pangea_colors.dart';
import 'package:fluffychat/features/bot/widgets/bot_face_svg.dart';
import 'package:fluffychat/features/tutorials/tutorial_copy.dart';
import 'package:fluffychat/features/tutorials/tutorial_step_model.dart';
import 'package:fluffychat/features/tutorials/tutorial_word_bubble.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/widgets/focus_ring_tap_target.dart';

class TutorialTooltipWidget extends StatefulWidget {
  final String text;
  final int currentStep;
  final int totalSteps;

  /// Skips the whole sequence. Null hides the control.
  final VoidCallback? onSkip;

  /// Moves on to the next card. Null hides the button.
  final VoidCallback? onNext;

  /// A branch step's answers. Rendered inside the card, below the progress row,
  /// so the card grows to contain them — floating them over its bottom edge left
  /// them straddling the border and covering the progress bar.
  final List<({String label, TutorialChoiceOutcome outcome})> choices;
  final void Function(TutorialChoiceOutcome)? onChoice;

  /// The L2 greeting, shown as a tappable vocabulary word above [text].
  final TutorialGreeting? wordBubble;

  /// What activating the message does — the keyboard's and the screen
  /// reader's tap-anywhere: advancing a tap step, dismissing an armed one. The
  /// message is then one named button whose name is the step's copy. Null on a
  /// branch step, whose choices are the answers; the message is a named group
  /// there. See tutorials.instructions.md § Accessibility.
  final VoidCallback? onActivate;

  /// Spoken after the message as what activating it does ("Continue",
  /// "Dismiss"). Ignored without [onActivate].
  final String? activateHint;

  const TutorialTooltipWidget({
    required this.text,
    required this.currentStep,
    required this.totalSteps,
    this.onSkip,
    this.onNext,
    this.choices = const [],
    this.onChoice,
    this.wordBubble,
    this.onActivate,
    this.activateHint,
    super.key,
  });

  /// The height of the progress row. A one-step run has no row
  /// ([showsProgress]), and its card is this much shorter, so the room the row
  /// took does not become a gap around the message.
  static const double progressRowHeight = 20.0;

  /// A one-step run has nothing to progress through (#10148): its card shows
  /// no bar and no count.
  static bool showsProgress(int totalSteps) => totalSteps > 1;

  /// A card with nothing under its message: a one-step run whose way on is a
  /// tap on what it lit. It takes the height of its message rather than the
  /// step's full height, which was sized for the rows it does not have and
  /// left the message floating in a tall empty card (#10107).
  static bool isMessageOnly({
    required int totalSteps,
    required bool hasSkip,
    required bool hasNext,
    required bool hasChoices,
  }) => !showsProgress(totalSteps) && !hasSkip && !hasNext && !hasChoices;

  /// The bot face is the card's speaker; at the old 32px it read as an icon
  /// rather than a sender avatar.
  static const double _botFaceSize = 44.0;

  @override
  State<TutorialTooltipWidget> createState() => _TutorialTooltipWidgetState();
}

class _TutorialTooltipWidgetState extends State<TutorialTooltipWidget> {
  /// The message's focus node. It outlives every step — the card is one
  /// element for the whole run — so focus lands here once, when the run
  /// opens, and never has to be moved again: a live region announces each
  /// new step in place.
  final FocusNode _focusNode = FocusNode(debugLabel: 'tutorial message');
  bool _focused = false;

  @override
  void initState() {
    super.initState();
    FocusManager.instance.addHighlightModeListener(_onHighlightModeChanged);
    // Post-frame, not autofocus: the overlay's own scope takes focus in the
    // same frame (OverlayKeyboardModal), and autofocus yields to that.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focusNode.requestFocus();
    });
  }

  /// A step can drop the button that moved to it: the map introduction has
  /// Next and the pin card after it has none, and the tour offer's answers go
  /// with the offer. The focus that button held goes to the message, since an
  /// unmounted control leaves it nowhere (#9050).
  @override
  void didUpdateWidget(TutorialTooltipWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    final droppedNext = oldWidget.onNext != null && widget.onNext == null;
    final droppedSkip = oldWidget.onSkip != null && widget.onSkip == null;
    final droppedChoices =
        oldWidget.choices.isNotEmpty && widget.choices.isEmpty;
    if (!droppedNext && !droppedSkip && !droppedChoices) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final focused = FocusManager.instance.primaryFocus;
      if (focused == null || focused is FocusScopeNode) {
        _focusNode.requestFocus();
      }
    });
  }

  @override
  void dispose() {
    FocusManager.instance.removeHighlightModeListener(_onHighlightModeChanged);
    _focusNode.dispose();
    super.dispose();
  }

  String _choiceLabel(TutorialChoiceOutcome outcome) =>
      widget.choices.firstWhere((choice) => choice.outcome == outcome).label;

  void _onHighlightModeChanged(FocusHighlightMode _) {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    final style = theme.textTheme.bodyMedium;

    final showsProgress = TutorialTooltipWidget.showsProgress(
      widget.totalSteps,
    );
    final progress = widget.currentStep / widget.totalSteps;

    final onActivate = widget.onActivate;
    final wordBubble = widget.wordBubble;
    final choices = widget.choices;

    final messageOnly = TutorialTooltipWidget.isMessageOnly(
      totalSteps: widget.totalSteps,
      hasSkip: widget.onSkip != null,
      hasNext: widget.onNext != null,
      hasChoices: choices.isNotEmpty,
    );

    // One node — name, role, focus, action — so a screen reader hears the
    // message and can act on it in place, and the keyboard's Enter or Space
    // does the same. Actions rather than a shortcuts wrapper: a key event
    // bubbles up from the focused node, so a wrapper here would answer Enter
    // before the Skip button could; an intent resolves from the focused node
    // outward, so the button wins while it has focus. A live region, so a new
    // step's copy is read without moving focus. The row inside is excluded
    // (the face is decoration, the text IS the label).
    final message = Semantics(
      key: const ValueKey('tutorial-message'),
      container: true,
      liveRegion: true,
      button: onActivate != null,
      label: widget.text,
      hint: onActivate == null ? null : widget.activateHint,
      onTap: onActivate,
      child: Actions(
        actions: <Type, Action<Intent>>{
          if (onActivate != null) ...{
            ActivateIntent: CallbackAction<ActivateIntent>(
              onInvoke: (_) {
                onActivate();
                return null;
              },
            ),
            ButtonActivateIntent: CallbackAction<ButtonActivateIntent>(
              onInvoke: (_) {
                onActivate();
                return null;
              },
            ),
          },
        },
        child: Focus(
          focusNode: _focusNode,
          onFocusChange: (focused) => setState(() => _focused = focused),
          child: ExcludeSemantics(
            child: Row(
              spacing: 8.0,
              // Top-aligned like a chat message: the avatar sits at the head
              // of the text, not floating beside its middle.
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const BotFace(
                  width: TutorialTooltipWidget._botFaceSize,
                  expression: BotExpression.gold,
                ),
                Expanded(
                  child: Text(
                    widget.text,
                    style: style,
                    textAlign: TextAlign.start,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    final card = Container(
      // Tighter on top than elsewhere: the message block centers itself in the
      // card's slack, so top padding stacks onto that slack. Sides and bottom
      // match, so the bottom row (buttons, Skip) sits at the same
      // distance from every edge it touches. A message-only card has no slack
      // and no bottom row, so its message sits evenly inside all four edges.
      padding: EdgeInsets.fromLTRB(14.0, messageOnly ? 14.0 : 4.0, 14.0, 14.0),
      // Styled like a message from the bot, not a generic tooltip: the same
      // surface and corner radius other-party chat bubbles use, no border.
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHigh,
        borderRadius: const BorderRadius.all(
          Radius.circular(AppConfig.borderRadius),
        ),
      ),
      child: Column(
        mainAxisSize: messageOnly ? MainAxisSize.min : MainAxisSize.max,
        children: [
          // The greeting and the message are ONE vertically centered block, so
          // the slack above and below it is equal. Held apart before — the
          // greeting a fixed-height child at the top, the message given all the
          // slack — every spare pixel pooled under the greeting: it sat tight
          // against the card's top edge with a gap beneath it.
          //
          // One Flexible for both fits, so a card keeps its element (and the
          // focus it holds) whichever way it is sized.
          Flexible(
            fit: messageOnly ? FlexFit.loose : FlexFit.tight,
            child: LayoutBuilder(
              builder: (context, constraints) {
                return SingleChildScrollView(
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      minHeight: messageOnly ? 0.0 : constraints.maxHeight,
                    ),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        // Above the bot-face row rather than inside it: sharing
                        // the row centered the greeting on the text column
                        // instead of the card, reading as offset to the right.
                        if (wordBubble != null) ...[
                          _TutorialGreeting(greeting: wordBubble),
                          const SizedBox(height: 8.0),
                        ],
                        message,
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
          if (showsProgress)
            Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: 4.0,
                vertical: 2.0,
              ),
              child: Row(
                children: [
                  Text(
                    "${widget.currentStep} / ${widget.totalSteps}",
                    style: theme.textTheme.labelSmall,
                  ),
                  const SizedBox(width: 8.0),
                  Expanded(
                    // Silent: the text beside it says what the bar shows, and a
                    // progress role merging into the card would misname it.
                    child: ExcludeSemantics(
                      child: LinearProgressIndicator(
                        value: progress,
                        minHeight: 8.0,
                        borderRadius: BorderRadius.circular(
                          AppConfig.borderRadius,
                        ),
                        // Green from the first step: the bar reports progress
                        // made, and a color that only arrives at the end read as
                        // the earlier steps not counting. The mark tone, so the
                        // fill clears 3:1 on the card in both themes.
                        color: theme.pangea.successGraphic,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          // Under the progress bar, the card's bottom line. A branch step's
          // two answers take the same places, in the same styles. Keyed apart:
          // as one row, the offer's "no" became the next card's Skip and took
          // the focus, so Enter after accepting the tour ended it.
          if (choices.isNotEmpty)
            _TutorialActionRow(
              key: const ValueKey('tutorial-choices'),
              skipLabel: _choiceLabel(TutorialChoiceOutcome.decline),
              onSkip: () =>
                  widget.onChoice?.call(TutorialChoiceOutcome.decline),
              nextLabel: _choiceLabel(TutorialChoiceOutcome.advance),
              onNext: () =>
                  widget.onChoice?.call(TutorialChoiceOutcome.advance),
            )
          else if (widget.onSkip != null || widget.onNext != null)
            _TutorialActionRow(
              key: const ValueKey('tutorial-actions'),
              skipLabel: L10n.of(context).skip,
              onSkip: widget.onSkip,
              nextLabel: L10n.of(context).next,
              onNext: widget.onNext,
            ),
        ],
      ),
    );

    // The ring frames the whole card, because the whole card is what a tap
    // lands on, even though the focus sits on the message.
    return FocusRing(
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(AppConfig.borderRadius)),
      ),
      show: _focused && FocusRingTapTarget.highlightsEnabled,
      child: card,
    );
  }
}

/// The line under the progress bar: the way out at its start, the way on at
/// its end. The way on is the app's usual primary button, kept small so the
/// message stays the card's subject; the way out is plain text. Real labelled
/// buttons because the overlay hides everything under it from assistive tech,
/// so every control it adds must stand on its own.
class _TutorialActionRow extends StatelessWidget {
  final String skipLabel;
  final VoidCallback? onSkip;
  final String nextLabel;
  final VoidCallback? onNext;

  const _TutorialActionRow({
    required this.skipLabel,
    required this.onSkip,
    required this.nextLabel,
    required this.onNext,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final textStyle = theme.textTheme.labelMedium;
    const minimumSize = Size(0, 30);
    const spacing = 8.0;
    return Padding(
      padding: const EdgeInsets.only(top: 4.0),
      child: LayoutBuilder(
        builder: (context, constraints) => Row(
          spacing: spacing,
          mainAxisAlignment: onSkip == null
              ? MainAxisAlignment.end
              : MainAxisAlignment.spaceBetween,
          children: [
            // Skip takes its own width, so a long way on ("Give me a tour")
            // has the rest, where two flexible children would each stop at
            // half the row. Capped at that half: at large text sizes a long
            // Skip (German, Kyrgyz) would otherwise leave Next no room.
            if (onSkip != null)
              ConstrainedBox(
                key: const ValueKey('tutorial-skip'),
                constraints: BoxConstraints(
                  maxWidth: onNext == null
                      ? constraints.maxWidth
                      : (constraints.maxWidth - spacing) / 2,
                ),
                child: TextButton(
                  onPressed: onSkip,
                  style: TextButton.styleFrom(
                    foregroundColor: theme.colorScheme.onSurfaceVariant,
                    textStyle: textStyle,
                    minimumSize: minimumSize,
                    padding: const EdgeInsets.symmetric(horizontal: 8.0),
                  ),
                  child: Text(
                    skipLabel,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
            // Keyed, so keyboard focus stays on Next from one card to the next
            // even where Skip comes or goes beside it.
            if (onNext != null)
              Flexible(
                key: const ValueKey('tutorial-next'),
                child: ElevatedButton(
                  onPressed: onNext,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: theme.colorScheme.primary,
                    foregroundColor: theme.colorScheme.onPrimary,
                    textStyle: textStyle,
                    minimumSize: minimumSize,
                    padding: const EdgeInsets.symmetric(horizontal: 14.0),
                  ),
                  child: Text(
                    nextLabel,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// The step's L2 greeting, displayed large and centered across the full width
/// of the card, above everything else. Why it stands on its own line rather
/// than inside the sentence belongs to the step's copy — see the welcome entry
/// in the step templates.
class _TutorialGreeting extends StatelessWidget {
  final TutorialGreeting greeting;

  const _TutorialGreeting({required this.greeting});

  @override
  Widget build(BuildContext context) {
    // Display size, not body size: the greeting IS the step's subject, and at
    // the sentence's size it read as an aside.
    final style = Theme.of(
      context,
    ).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.bold);

    return SizedBox(
      width: double.infinity,
      child: Center(
        // Shown either way. Only a resolved L2 word is a tappable vocabulary
        // bubble; the fallbacks still greet the learner, just in a language they
        // already speak and with nothing to look up. The sentence no longer
        // carries the greeting, so dropping it here would leave the step with no
        // greeting at all.
        child: greeting.isBubble
            ? TutorialWordBubble(greeting: greeting, style: style)
            : Text(greeting.word, style: style, textAlign: TextAlign.center),
      ),
    );
  }
}
