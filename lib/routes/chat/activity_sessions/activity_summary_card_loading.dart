import 'dart:async';

import 'package:flutter/material.dart';

import 'package:shimmer/shimmer.dart';

import 'package:fluffychat/config/pangea_colors.dart';
import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/features/activity_sessions/activity_mode.dart';
import 'package:fluffychat/l10n/l10n.dart';

/// A summary card's waiting state, shown where the card will land: a line
/// saying what the bot is doing, over the card's outline (#9414).
///
/// The summary is one AI call, so the lines are not progress reports. They
/// name, in order, the three things that call does, and the last one stays
/// up until the card arrives: a line never comes round a second time, because
/// that would say the conversation is being read again.
class ActivitySummaryCardLoading extends StatefulWidget {
  /// How long each line but the last stays up.
  static const Duration lineDuration = Duration(seconds: 3);

  final ActivityMode mode;

  const ActivitySummaryCardLoading({super.key, required this.mode});

  @override
  State<ActivitySummaryCardLoading> createState() =>
      _ActivitySummaryCardLoadingState();
}

class _ActivitySummaryCardLoadingState
    extends State<ActivitySummaryCardLoading> {
  static const int _lineCount = 3;

  int _line = 0;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(ActivitySummaryCardLoading.lineDuration, (timer) {
      setState(() => _line++);
      if (_line == _lineCount - 1) timer.cancel();
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final lines = [
      l10n.activitySummaryReadingChat,
      widget.mode.summaryCheckingLine(l10n),
      l10n.activitySummaryWritingFeedback,
    ];
    final reduceMotion = MediaQuery.disableAnimationsOf(context);

    return Column(
      spacing: 12.0,
      mainAxisSize: MainAxisSize.min,
      children: [
        // Each line is announced as it comes up, so a screen reader hears
        // that the card is on its way.
        Semantics(
          liveRegion: true,
          child: AnimatedSwitcher(
            duration: reduceMotion
                ? Duration.zero
                : FluffyThemes.animationDuration,
            child: Text(
              lines[_line],
              key: ValueKey(_line),
              style: const TextStyle(fontStyle: FontStyle.italic),
              textAlign: TextAlign.center,
            ),
          ),
        ),
        ExcludeSemantics(child: _CardOutline(animate: !reduceMotion)),
      ],
    );
  }
}

/// The card's own box and colours with bars where its avatar, name, feedback
/// and level will be, so the summary does not jump when the card lands.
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
