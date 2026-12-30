import 'dart:math';

import 'package:flutter/material.dart';

import 'package:fluffychat/pangea/common/utils/reduce_motion.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/analytics_practice_constants.dart';

/// The start page's row of emojis (vocab) or grammar icons
/// (practice-exercises.instructions.md, "Start page"). Slots that need more
/// than one line are shared out so the lines are about equal, and the row
/// always takes the height a default session's slots would need at this width,
/// drawing more of them smaller, so changing the session never moves the page.
///
/// A slot whose content changes flips over to the new one, and one left empty
/// fades out while the others close up (Will, 2026-12-30).
class PracticeStartIconLines extends StatefulWidget {
  /// One [slotSize] square per word or exercise, keyed by what it shows. Null
  /// is an empty slot, which takes no room.
  final List<Widget?> slots;

  const PracticeStartIconLines({required this.slots, super.key});

  static const double slotSize = 56.0;
  static const double _spacing = 12.0;
  static const double _topPadding = 20.0;
  static const double _minScale = 0.3;
  static const Duration _duration = Duration(milliseconds: 300);

  /// How many slots go on each line: as few lines as fit [perLine] slots
  /// each, sharing [count] about equally, longer lines first.
  static List<int> lineLengths(int count, int perLine) {
    if (count <= 0) return const [];
    final lines = (count / perLine.clamp(1, count)).ceil();
    final base = count ~/ lines;
    final extra = count % lines;
    return [for (var i = 0; i < lines; i++) base + (i < extra ? 1 : 0)];
  }

  /// The row's height at a width fitting [perLine] slots: room for the
  /// lines a default session's slots need.
  static double reservedHeight(int perLine) =>
      _topPadding +
      _linesHeight(
        lineLengths(
          AnalyticsPracticeConstants.practiceGroupSize,
          perLine,
        ).length,
        1.0,
      );

  static double _linesHeight(int lines, double scale) =>
      scale * (lines * slotSize + (lines - 1) * _spacing);

  static int _perLine(double width, double scale) =>
      ((width + _spacing * scale) / ((slotSize + _spacing) * scale)).floor();

  /// Where each of [count] slots goes, at the largest size that fits.
  static List<Rect> positions(int count, double width) {
    if (count <= 0) return const [];
    final room = reservedHeight(_perLine(width, 1.0)) - _topPadding;
    var scale = 1.0;
    var lines = lineLengths(count, _perLine(width, scale));
    while (scale > _minScale && _linesHeight(lines.length, scale) > room) {
      scale = max(_minScale, scale - 0.05);
      lines = lineLengths(count, _perLine(width, scale));
    }
    final size = slotSize * scale;
    final step = size + _spacing * scale;
    return [
      for (final (line, length) in lines.indexed)
        for (var i = 0; i < length; i++)
          Rect.fromLTWH(
            (width - (length * step - _spacing * scale)) / 2 + i * step,
            _topPadding + line * step,
            size,
            size,
          ),
    ];
  }

  @override
  State<PracticeStartIconLines> createState() => _PracticeStartIconLinesState();
}

class _PracticeStartIconLinesState extends State<PracticeStartIconLines> {
  /// Where each slot was last drawn, so an emptied one fades out in place.
  final Map<int, Rect> _rects = {};
  bool _shown = false;

  @override
  Widget build(BuildContext context) {
    final duration = reduceMotionOf(context)
        ? Duration.zero
        : PracticeStartIconLines._duration;
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final filled = [
          for (final (i, slot) in widget.slots.indexed)
            if (slot != null) i,
        ];
        final positions = PracticeStartIconLines.positions(
          filled.length,
          width,
        );
        for (final (i, slot) in filled.indexed) {
          _rects[slot] = positions[i];
        }
        final appearing = _shown;
        _shown = true;
        return SizedBox(
          width: width,
          height: PracticeStartIconLines.reservedHeight(
            PracticeStartIconLines._perLine(width, 1.0),
          ),
          child: ExcludeSemantics(
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                for (final MapEntry(key: i, value: rect) in _rects.entries)
                  AnimatedPositioned(
                    key: ValueKey(i),
                    duration: duration,
                    curve: Curves.easeInOut,
                    left: rect.left,
                    top: rect.top,
                    width: rect.width,
                    height: rect.height,
                    child: _FlipSlot(
                      duration: duration,
                      fadeIn: appearing,
                      child: i < widget.slots.length ? widget.slots[i] : null,
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// Flips from one child to the next, or fades when either is empty.
class _FlipSlot extends StatefulWidget {
  final Duration duration;

  /// Whether to fade in when first shown.
  final bool fadeIn;
  final Widget? child;

  const _FlipSlot({
    required this.duration,
    required this.fadeIn,
    required this.child,
  });

  @override
  State<_FlipSlot> createState() => _FlipSlotState();
}

class _FlipSlotState extends State<_FlipSlot> {
  late final double _from = widget.fadeIn ? 0.0 : 1.0;
  bool _fade = false;

  @override
  void didUpdateWidget(_FlipSlot oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.child?.key != widget.child?.key) {
      _fade = oldWidget.child == null || widget.child == null;
    }
  }

  Widget _transition(Widget child, Animation<double> animation) {
    if (_fade) return FadeTransition(opacity: animation, child: child);
    return AnimatedBuilder(
      animation: animation,
      child: child,
      // The old side turns away in the first half and the new one turns in in
      // the second, so each is only drawn for its own half.
      builder: (context, child) {
        final turned = ((animation.value - 0.5) * 2).clamp(0.0, 1.0);
        return Opacity(
          opacity: turned == 0.0 ? 0.0 : 1.0,
          child: Transform(
            alignment: Alignment.center,
            transform: Matrix4.identity()
              ..setEntry(3, 2, 0.002)
              ..rotateY((1 - turned) * pi / 2),
            child: child,
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    tween: Tween(begin: _from, end: 1.0),
    duration: widget.duration,
    builder: (context, opacity, child) =>
        Opacity(opacity: opacity, child: child),
    child: FittedBox(
      child: SizedBox.square(
        dimension: PracticeStartIconLines.slotSize,
        child: AnimatedSwitcher(
          duration: widget.duration,
          transitionBuilder: _transition,
          child:
              widget.child ??
              const SizedBox.shrink(key: ValueKey('empty slot')),
        ),
      ),
    ),
  );
}
