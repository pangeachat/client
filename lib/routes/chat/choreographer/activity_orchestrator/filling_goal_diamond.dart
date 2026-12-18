import 'package:flutter/material.dart';

import 'package:fluffychat/widgets/goal_diamond.dart';

/// A goal's diamond in a live session: the gold rises as the learner makes
/// progress, and when the goal is earned it fills and pulses once (#10084).
/// A diamond first shown already earned does not pulse.
class FillingGoalDiamond extends StatefulWidget {
  /// How long the gold takes to rise to a new level.
  static const Duration rise = Duration(milliseconds: 600);

  /// How long the pulse lasts, once the gold has risen.
  static const Duration pulse = Duration(milliseconds: 800);
  static const Duration _resize = Duration(milliseconds: 250);

  final bool earned;

  /// The gold share of an unearned goal, 0 to 1.
  final double fill;
  final double size;

  const FillingGoalDiamond({
    required this.earned,
    required this.fill,
    required this.size,
    super.key,
  });

  @override
  State<FillingGoalDiamond> createState() => _FillingGoalDiamondState();
}

class _FillingGoalDiamondState extends State<FillingGoalDiamond>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulse = AnimationController(
    duration: FillingGoalDiamond.pulse,
    vsync: this,
  );

  // Grows, dips under, settles.
  late final Animation<double> _scale = TweenSequence<double>([
    TweenSequenceItem(
      tween: Tween(
        begin: 1.0,
        end: 1.4,
      ).chain(CurveTween(curve: Curves.easeOut)),
      weight: 40,
    ),
    TweenSequenceItem(
      tween: Tween(
        begin: 1.4,
        end: 0.92,
      ).chain(CurveTween(curve: Curves.easeInOut)),
      weight: 35,
    ),
    TweenSequenceItem(
      tween: Tween(
        begin: 0.92,
        end: 1.0,
      ).chain(CurveTween(curve: Curves.easeOut)),
      weight: 25,
    ),
  ]).animate(_pulse);

  /// Whether the goal was just earned and the gold is still rising.
  bool _pulseWhenFull = false;

  @override
  void didUpdateWidget(FillingGoalDiamond old) {
    super.didUpdateWidget(old);
    if (widget.earned && !old.earned) _pulseWhenFull = true;
  }

  void _onRisen() {
    if (!_pulseWhenFull) return;
    _pulseWhenFull = false;
    if (mounted && !MediaQuery.disableAnimationsOf(context)) {
      _pulse.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final still = MediaQuery.disableAnimationsOf(context);
    final level = GoalDiamond.levelFor(widget.earned ? 1.0 : widget.fill);
    return ScaleTransition(
      scale: _scale,
      // The diamond grows and shrinks as the current goal moves on.
      child: TweenAnimationBuilder<double>(
        tween: Tween(end: widget.size),
        duration: still ? Duration.zero : FillingGoalDiamond._resize,
        curve: Curves.easeInOut,
        builder: (context, size, _) => TweenAnimationBuilder<double>(
          // The height, not the share: by share the gold would shoot up from
          // the point and crawl through the middle.
          tween: Tween(end: level),
          duration: still ? Duration.zero : FillingGoalDiamond.rise,
          curve: Curves.easeInOut,
          onEnd: _onRisen,
          builder: (context, level, _) => GoalDiamond(
            earned: widget.earned,
            level: level,
            size: size,
            asProgress: true,
          ),
        ),
      ),
    );
  }
}
