import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'package:fluffychat/config/pangea_colors.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/widgets/language_semantics.dart';
import 'package:fluffychat/widgets/hover_builder.dart';
import 'package:fluffychat/widgets/matrix.dart';

/// A unified choice card that handles flipping, color tinting, hovering, and alt widgets
class GameChoiceCard extends StatefulWidget {
  final Widget child;
  final Widget? altChild;
  final VoidCallback onPressed;
  final bool isCorrect;
  final double height;
  final bool shouldFlip;
  final String targetId;
  final bool isEnabled;
  final bool shrinkWrap;

  /// Whether this choice was already picked in the session. The tint and the
  /// flipped face are otherwise local State, so a card rebuilt after the
  /// practice panel closed would come back blank (#8309).
  final bool isSelected;

  /// The fill of a picked card where no choice is right or wrong; null tints
  /// it by [isCorrect].
  final Color? pickedFill;

  /// The width of the space at a full-width card's end that the right or wrong
  /// mark is centred in, and how wide the mark looks. A card that starts with
  /// an emoji or icon gives that one's, so the two ends mirror each other.
  final double? markSlot;
  final double markSize;

  const GameChoiceCard({
    required this.child,
    required this.onPressed,
    required this.isCorrect,
    required this.targetId,
    this.altChild,
    this.height = 72.0,
    this.shouldFlip = false,
    this.isEnabled = true,
    this.shrinkWrap = false,
    this.isSelected = false,
    this.pickedFill,
    this.markSlot,
    this.markSize = 22.0,
    super.key,
  });

  /// An unanswered card's fill.
  static Color neutralFill(ThemeData theme) =>
      theme.colorScheme.surfaceContainerHighest;

  /// An answered card's fill: a pale wash of the right or wrong mark over the
  /// surface. Opaque and painted behind the content, never over it, so a
  /// card's text keeps its full ink; small text on it is held to 4.5:1 by
  /// listening_exercise_test.
  static Color answerFill(ThemeData theme, {required bool isCorrect}) =>
      markFill(
        theme,
        isCorrect ? theme.pangea.successGraphic : theme.pangea.errorGraphic,
      );

  /// The wash [answerFill] gives a card, in any [mark] colour.
  static Color markFill(ThemeData theme, Color mark) =>
      Color.alphaBlend(mark.withValues(alpha: 0.2), theme.colorScheme.surface);

  /// What a full-width card's content leaves free at its end, where the right
  /// or wrong mark appears without moving it.
  static double markRoom({required double slot, double size = 22.0}) =>
      (slot + size) / 2 + 4.0;

  /// Half a flip, down to flat, and the whole of it, over and back up, with
  /// the frames it takes to start.
  static const Duration halfFlip = Duration(milliseconds: 220);
  static const Duration flip = Duration(milliseconds: 500);

  /// The width of the space a card's emoji is centred in at its start.
  static double emojiSlot(double height) => height * .7;

  @override
  State<GameChoiceCard> createState() => _GameChoiceCardState();
}

class _GameChoiceCardState extends State<GameChoiceCard>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _scaleAnim;

  late bool _clicked = widget.isSelected;

  /// Reached by keyboard, so outlined.
  bool _focused = false;

  /// Seeded, not derived: an in-progress tap sets [widget.isSelected] before
  /// the flip animation runs, so deriving it would skip the animation.
  late bool _revealed = widget.isSelected;

  @override
  void initState() {
    super.initState();

    _controller = AnimationController(
      duration: GameChoiceCard.halfFlip,
      vsync: this,
    );

    _scaleAnim = CurvedAnimation(
      parent: _controller,
      curve: Curves.easeInOut,
    ).drive(Tween(begin: 1.0, end: 0.0));
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _handleTap() async {
    if (!widget.isEnabled) return;
    widget.onPressed();

    if (widget.shouldFlip) {
      if (_controller.isAnimating || _revealed) return;

      await _controller.forward();
      if (!mounted) return;
      setState(() => _revealed = true);
      await _controller.reverse();
    } else {
      if (_clicked) return;
      setState(() => _clicked = true);
    }
  }

  late final Map<Type, Action<Intent>> _actions = {
    ActivateIntent: CallbackAction<ActivateIntent>(
      onInvoke: (_) => _handleTap(),
    ),
    // What Enter sends on web.
    ButtonActivateIntent: CallbackAction<ButtonActivateIntent>(
      onInvoke: (_) => _handleTap(),
    ),
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    final neutralFill = GameChoiceCard.neutralFill(theme);
    final hoverFill = Color.alphaBlend(
      theme.colorScheme.onSurface.withValues(alpha: 0.08),
      neutralFill,
    );
    final answerFill =
        widget.pickedFill ??
        GameChoiceCard.answerFill(theme, isCorrect: widget.isCorrect);

    final markSlot = widget.markSlot ?? GameChoiceCard.emojiSlot(widget.height);
    final answered = _clicked || _revealed;
    // Said and drawn, so right or wrong is not left to the colour. Not where
    // no choice is right or wrong.
    final mark = answered && widget.pickedFill == null
        ? widget.isCorrect
        : null;
    final result = switch (mark) {
      true => L10n.of(context).practiceChoiceCorrect,
      false => L10n.of(context).practiceChoiceIncorrect,
      null => null,
    };
    // The XP burst is hosted in the overlay nearest this anchor, found
    // through the registry's key; a card that gives only the link gets no
    // burst ([PointsGainedAnimation.show]).
    final anchor = MatrixState.pAnyState.layerLinkAndKey(widget.targetId);
    return CompositedTransformTarget(
      key: anchor.key,
      link: anchor.link,
      child: HoverBuilder(
        // The anchor is named after the choice alone, so an exercise that
        // repeats a choice takes over its anchor. It must not take over what
        // is inside, whose place in the focus order is the old card's.
        key: ObjectKey(this),
        builder: (context, hovered) => SizedBox(
          width: widget.shrinkWrap ? null : double.infinity,
          height: widget.shrinkWrap ? null : widget.height,
          child: Semantics(
            button: true,
            enabled: widget.isEnabled,
            selected: answered,
            // In the app's language, whatever language the choice is in.
            attributedValue: result != null
                ? LanguageSemantics.labelWithPart(
                    result,
                    part: result,
                    langCode: Localizations.localeOf(context).languageCode,
                  )
                : null,
            child: FocusableActionDetector(
              enabled: widget.isEnabled,
              actions: _actions,
              onShowFocusHighlight: (focused) =>
                  setState(() => _focused = focused),
              child: GestureDetector(
                onTap: _handleTap,
                child: widget.shouldFlip
                    ? AnimatedBuilder(
                        animation: _scaleAnim,
                        builder: (context, _) {
                          final scale = _scaleAnim.value;
                          final showContent = scale > 0.05;

                          return Transform.scale(
                            scaleY: scale,
                            child: _CardContainer(
                              height: widget.height,
                              fill: _revealed
                                  ? answerFill
                                  : (hovered ? hoverFill : neutralFill),
                              shrinkWrap: widget.shrinkWrap,
                              focused: _focused,
                              mark: mark,
                              markSlot: markSlot,
                              markSize: widget.markSize,
                              child: Opacity(
                                opacity: showContent ? 1 : 0,
                                child: _revealed
                                    ? widget.altChild!
                                    : widget.child,
                              ),
                            ),
                          );
                        },
                      )
                    : _CardContainer(
                        height: widget.height,
                        fill: _clicked
                            ? answerFill
                            : (hovered ? hoverFill : neutralFill),
                        shrinkWrap: widget.shrinkWrap,
                        focused: _focused,
                        mark: mark,
                        markSlot: markSlot,
                        markSize: widget.markSize,
                        child: widget.child,
                      ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _CardContainer extends StatelessWidget {
  final double height;
  final Color fill;
  final Widget child;
  final bool shrinkWrap;
  final bool focused;

  /// Whether to mark the card right or wrong; null for neither.
  final bool? mark;
  final double markSlot;
  final double markSize;

  const _CardContainer({
    required this.height,
    required this.fill,
    required this.child,
    required this.markSlot,
    required this.markSize,
    this.shrinkWrap = false,
    this.focused = false,
    this.mark,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final mark = this.mark;
    final card = Container(
      height: shrinkWrap ? null : height,
      padding: shrinkWrap
          ? const EdgeInsets.symmetric(horizontal: 16.0, vertical: 12.0)
          : null,
      alignment: shrinkWrap ? null : Alignment.center,
      decoration: BoxDecoration(
        color: fill,
        borderRadius: BorderRadius.circular(16),
      ),
      // Within the card's edge, where a scroll view cannot cut it off, and in
      // the foreground, where it does not move the content. Always there:
      // adding it on focus would rebuild the content from nothing.
      foregroundDecoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        border: focused
            ? Border.all(color: theme.colorScheme.primary, width: 2.0)
            : null,
      ),
      child: child,
    );
    // Over the card, in room its content leaves free: the end of a full-width
    // card, or the corner of a chip's padding.
    return Stack(
      children: [
        card,
        if (mark != null)
          PositionedDirectional(
            top: shrinkWrap ? 4.0 : 0.0,
            bottom: shrinkWrap ? null : 0.0,
            end: shrinkWrap ? 4.0 : 0.0,
            width: shrinkWrap ? null : markSlot,
            child: Center(
              widthFactor: shrinkWrap ? 1.0 : null,
              child: Icon(
                mark ? Icons.check_circle : Icons.cancel,
                // The circle fills 20 of the icon's 24.
                size: shrinkWrap ? 12.0 : math.min(markSize, markSlot) * 1.2,
                color: mark
                    ? theme.pangea.successGraphic
                    : theme.pangea.errorGraphic,
              ),
            ),
          ),
      ],
    );
  }
}
