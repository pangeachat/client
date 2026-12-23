import 'dart:async';

import 'package:flutter/material.dart';

import 'package:shimmer/shimmer.dart';

import 'package:fluffychat/config/pangea_colors.dart';
import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/features/activity_sessions/activity_mode.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/utils/reduce_motion.dart';

/// A summary card's waiting state, shown where the card will land: a line
/// saying what the bot is doing, over the card's outline (#9414).
///
/// The summary is one AI call, so the lines are not progress reports. They
/// name, in order, the three things that call does, and the last one stays
/// up until the card arrives. The line is worked out from when the wait
/// began, so a card scrolled out of the chat and back, or picked again, takes
/// up where it was instead of reading the conversation a second time.
class ActivitySummaryCardLoading extends StatefulWidget {
  /// How long each line but the last stays up.
  static const Duration lineDuration = Duration(seconds: 3);

  final ActivityMode mode;

  /// When the wait for this card began; null counts from when this shows.
  final DateTime? since;

  const ActivitySummaryCardLoading({super.key, required this.mode, this.since});

  @override
  State<ActivitySummaryCardLoading> createState() =>
      _ActivitySummaryCardLoadingState();
}

class _ActivitySummaryCardLoadingState extends State<ActivitySummaryCardLoading>
    with ReduceMotionState {
  static const int _lastLine = 2;

  int _line = 0;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    const step = ActivitySummaryCardLoading.lineDuration;
    final since = widget.since;
    // A start in the future is a clock that disagrees with the server's:
    // count from now.
    final waited = since == null || since.isAfter(DateTime.now())
        ? Duration.zero
        : DateTime.now().difference(since);
    final passed = waited.inMicroseconds ~/ step.inMicroseconds;
    _line = passed < _lastLine ? passed : _lastLine;
    if (_line < _lastLine) {
      _timer = Timer(step - (waited - step * passed), _nextLine);
    }
  }

  void _nextLine() {
    setState(() => _line++);
    if (_line < _lastLine) {
      _timer = Timer(ActivitySummaryCardLoading.lineDuration, _nextLine);
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final line = [
      l10n.activitySummaryReadingChat,
      widget.mode.summaryCheckingLine(l10n),
      l10n.activitySummaryWritingFeedback,
    ][_line];

    return Column(
      spacing: 12.0,
      mainAxisSize: MainAxisSize.min,
      children: [
        // Each line is announced as it comes up, so a screen reader hears
        // that the card is on its way. The label is the new line alone: the
        // switcher holds the old line too while it fades. Its own node, so
        // text beside it in the chat row is not read out with every line.
        Semantics(
          container: true,
          liveRegion: true,
          label: line,
          child: ExcludeSemantics(
            child: AnimatedSwitcher(
              duration: reduceMotion
                  ? Duration.zero
                  : FluffyThemes.animationDuration,
              child: Text(
                line,
                key: ValueKey(_line),
                style: const TextStyle(fontStyle: FontStyle.italic),
                textAlign: TextAlign.center,
              ),
            ),
          ),
        ),
        ExcludeSemantics(child: _CardOutline(animate: !reduceMotion)),
      ],
    );
  }
}

/// The card's own box and colours with bars where its avatar, name, feedback
/// and level will be. The card that lands is rarely this height; the
/// summary eases the difference.
class _CardOutline extends StatelessWidget {
  final bool animate;

  const _CardOutline({required this.animate});

  @override
  Widget build(BuildContext context) {
    final gold = Theme.of(context).pangea.goldFixedDim;
    final ink = Theme.of(context).pangea.onGoldFixed;
    // Solid colours: the shimmer paints over the bars, so a see-through
    // colour would let the bars' own fill show.
    final base = Color.alphaBlend(ink.withAlpha(44), gold);
    final highlight = Color.alphaBlend(ink.withAlpha(18), gold);

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12.0),
      decoration: ShapeDecoration(
        color: gold,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
      child: Shimmer.fromColors(
        enabled: animate,
        baseColor: base,
        highlightColor: highlight,
        child: Column(
          spacing: 8.0,
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              spacing: 10.0,
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: base,
                    shape: BoxShape.circle,
                  ),
                ),
                _Bar(color: base, width: 140),
              ],
            ),
            _Bar(color: base),
            _Bar(color: base),
            _Bar(color: base),
            FractionallySizedBox(widthFactor: 0.6, child: _Bar(color: base)),
            Center(child: _Bar(color: base, width: 48)),
          ],
        ),
      ),
    );
  }
}

/// One line of the outline, the height of a line of the card's text.
class _Bar extends StatelessWidget {
  final Color color;
  final double? width;

  const _Bar({required this.color, this.width});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3.0),
      child: Container(
        width: width ?? double.infinity,
        height: 14.0,
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(4),
        ),
      ),
    );
  }
}
