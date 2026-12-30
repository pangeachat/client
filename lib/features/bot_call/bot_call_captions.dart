import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/features/bot_call/bot_call_controller.dart';
import 'package:fluffychat/pangea/common/utils/reduce_motion.dart';

/// The bot's words under its face: the line being spoken, growing as its
/// transcript arrives, and the last finished line until the next starts.
/// The height of [lines] lines is always held, so nothing above or below
/// moves when text appears, grows or is hidden. A line longer than that
/// follows its latest words, and the learner can scroll back to its start.
class BotCallCaptions extends StatefulWidget {
  final ValueListenable<BotCaption?> caption;
  final bool visible;

  /// How many lines of text the box holds: [minLines] on a short screen, up
  /// to [maxLines] where the screen has the room.
  final int lines;

  const BotCallCaptions({
    required this.caption,
    required this.visible,
    this.lines = minLines,
    super.key,
  });

  static const minLines = 3;
  static const maxLines = 6;
  static const double _fontSize = 20;
  static const _lineHeight = 1.4;
  static const double _gutter = 12;

  /// The space kept clear at each side of the call's words.
  static const double margin = 20;

  /// The style of the call's words, the bot's here and the hint's.
  static TextStyle styleOf(BuildContext context) =>
      (Theme.of(context).textTheme.bodyLarge ?? const TextStyle()).copyWith(
        color: Colors.white,
        fontSize: _fontSize,
        height: _lineHeight,
        letterSpacing: 0,
      );

  /// The height of one caption line at the reader's text size.
  static double lineHeightOf(BuildContext context) =>
      MediaQuery.textScalerOf(context).scale(_fontSize) * _lineHeight;

  @override
  State<BotCallCaptions> createState() => _BotCallCaptionsState();
}

class _BotCallCaptionsState extends State<BotCallCaptions>
    with ReduceMotionState {
  static const _gutter = BotCallCaptions._gutter;

  @override
  Widget build(BuildContext context) {
    final style = BotCallCaptions.styleOf(context);
    final still = reduceMotion;
    // The text keeps [margin] and a 480 width; [_gutter] of each is
    // inside the box, clear of the text, for the scroll bar.
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: BotCallCaptions.margin - _gutter,
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480 + 2 * _gutter),
        child: SizedBox(
          height: BotCallCaptions.lineHeightOf(context) * widget.lines,
          width: double.infinity,
          child: !widget.visible
              ? null
              : ValueListenableBuilder<BotCaption?>(
                  valueListenable: widget.caption,
                  builder: (context, caption, _) => AnimatedSwitcher(
                    duration: still
                        ? Duration.zero
                        : FluffyThemes.animationDuration,
                    child: caption == null
                        ? const SizedBox.expand()
                        // A new line fades in; growth inside a line does
                        // not, it just extends.
                        : _CaptionLine(
                            key: ValueKey(caption.line),
                            text: caption.text,
                            style: style,
                          ),
                  ),
                ),
        ),
      ),
    );
  }
}

/// One line of the bot's, in the caption box. Reversed so a line longer than
/// the box shows its end as it grows; a short one still sits at the top. The
/// learner scrolls back for the start, and the bar shows there is more.
class _CaptionLine extends StatefulWidget {
  final String text;
  final TextStyle style;
  const _CaptionLine({required this.text, required this.style, super.key});

  @override
  State<_CaptionLine> createState() => _CaptionLineState();
}

class _CaptionLineState extends State<_CaptionLine> {
  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) => ScrollbarTheme(
      // The panel is dark whatever the app's theme is.
      data: const ScrollbarThemeData(
        thumbColor: WidgetStatePropertyAll(Colors.white38),
      ),
      child: Scrollbar(
        controller: _scroll,
        thumbVisibility: true,
        child: SingleChildScrollView(
          controller: _scroll,
          reverse: true,
          physics: const _HoldPlaceScrolledBack(),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minHeight: box.maxHeight,
              minWidth: box.maxWidth,
            ),
            child: Align(
              alignment: Alignment.topCenter,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: BotCallCaptions._gutter,
                ),
                child: Text(
                  widget.text,
                  textAlign: TextAlign.center,
                  style: widget.style,
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

/// Holds the words the learner scrolled back to in place while the line still
/// grows. The view is reversed, so its offset counts from the end: left
/// alone, each new row of words would push what is being read up and away.
class _HoldPlaceScrolledBack extends ScrollPhysics {
  const _HoldPlaceScrolledBack({super.parent});

  @override
  _HoldPlaceScrolledBack applyTo(ScrollPhysics? ancestor) =>
      _HoldPlaceScrolledBack(parent: buildParent(ancestor));

  @override
  double adjustPositionForNewDimensions({
    required ScrollMetrics oldPosition,
    required ScrollMetrics newPosition,
    required bool isScrolling,
    required double velocity,
  }) {
    final grown = newPosition.maxScrollExtent - oldPosition.maxScrollExtent;
    // At the end, or with nothing new, the line is followed as before. The
    // new position is where the learner is now: the old one dates from the
    // last change of size, before any scrolling since.
    if (newPosition.pixels <= 0 || grown <= 0) {
      return super.adjustPositionForNewDimensions(
        oldPosition: oldPosition,
        newPosition: newPosition,
        isScrolling: isScrolling,
        velocity: velocity,
      );
    }
    return newPosition.pixels + grown;
  }
}
