import 'package:flutter/material.dart';

import 'package:fluffychat/routes/analytics/construct_analytics/practice/analytics_practice_constants.dart';

/// The start page's row of emojis (vocab) or grammar icons
/// (practice-exercises.instructions.md, "Start page"). Slots that need more
/// than one line are shared out so the lines are about equal, and the row
/// always takes the height a full session's slots would need at this width,
/// so turning a tile on or off never moves the page.
class PracticeStartIconLines extends StatelessWidget {
  /// One [slotSize] square per word or exercise.
  final List<Widget> slots;

  const PracticeStartIconLines({required this.slots, super.key});

  static const double slotSize = 56.0;
  static const double _spacing = 12.0;
  static const double _topPadding = 20.0;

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
  /// lines a full session's slots need.
  static double reservedHeight(int perLine) {
    final lines = lineLengths(
      AnalyticsPracticeConstants.practiceGroupSize,
      perLine,
    ).length;
    return _topPadding + lines * slotSize + (lines - 1) * _spacing;
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final perLine =
            ((constraints.maxWidth + _spacing) / (slotSize + _spacing)).floor();
        final lines = <List<Widget>>[];
        var start = 0;
        for (final length in lineLengths(slots.length, perLine)) {
          lines.add(slots.sublist(start, start + length));
          start += length;
        }
        return SizedBox(
          height: reservedHeight(perLine),
          child: Padding(
            padding: const EdgeInsets.only(top: _topPadding),
            child: ExcludeSemantics(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.start,
                spacing: _spacing,
                children: [
                  for (final line in lines)
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      spacing: _spacing,
                      children: line,
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
