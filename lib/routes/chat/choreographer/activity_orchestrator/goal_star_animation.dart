import 'package:flutter/material.dart';

import 'package:fluffychat/config/pangea_colors.dart';
import 'package:fluffychat/features/overlay/overlay.dart';
import 'package:fluffychat/features/overlay/overlay_display_details.dart';
import 'package:fluffychat/widgets/goal_diamond.dart';
import 'package:fluffychat/widgets/matrix.dart';

class GoalStarAnimation extends StatefulWidget {
  final String overlayKey;
  final String startTarget;
  final String endTarget;
  final VoidCallback onClose;

  const GoalStarAnimation({
    required this.overlayKey,
    required this.startTarget,
    required this.endTarget,
    required this.onClose,
    super.key,
  });

  @override
  GoalStarAnimationState createState() => GoalStarAnimationState();

  static void show(
    BuildContext context, {
    required String overlayKey,
    required String startTarget,
    required String endTarget,
    required VoidCallback onClose,
  }) {
    final shown = OverlayUtil.showOverlay(
      context: context,
      child: GoalStarAnimation(
        overlayKey: overlayKey,
        startTarget: startTarget,
        endTarget: endTarget,
        onClose: onClose,
      ),
      displayDetails: CenteredOverlayDisplayDetails(
        ignorePointer: true,
        closePrevOverlay: false,
        canPop: false,
        overlayKey: overlayKey,
      ),
    );
    // A refused star (a tutorial is up, or the last star is still flying)
    // never mounts, so its dispose never calls onClose.
    if (!shown) onClose();
  }

  /// How long the chat waits for a star to close before moving the goal
  /// header on regardless.
  static const Duration closeTimeout = Duration(seconds: 15);

  /// Whether a close wait that began at [start] and timed out at [end] took
  /// far longer than [closeTimeout] by the wall clock. The device slept or
  /// the tab was throttled while the star waited, and the timer fired late,
  /// on wake (CLIENT-D8S). That is not a star that failed to fly.
  static bool timedOutLate(DateTime start, DateTime end) =>
      end.difference(start) > closeTimeout + const Duration(seconds: 5);
}

class GoalStarAnimationState extends State<GoalStarAnimation>
    with TickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _curve;

  Animation<Offset>? _positionAnimation;
  Animation<double>? _arcAnimation; // vertical arc offset
  late final Animation<double> _scaleAnimation;
  late final Animation<double> _opacityAnimation;

  bool _ready = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(duration: _duration, vsync: this);

    // Single curved drive for everything
    _curve = CurvedAnimation(parent: _controller, curve: Curves.easeInOutCubic);

    // Scale: pop in, hold, shrink out
    _scaleAnimation = TweenSequence([
      TweenSequenceItem(tween: Tween(begin: 0.0, end: 1.3), weight: 15),
      TweenSequenceItem(tween: Tween(begin: 1.3, end: 1.0), weight: 10),
      TweenSequenceItem(tween: ConstantTween(1.0), weight: 55),
      TweenSequenceItem(tween: Tween(begin: 1.0, end: 0.0), weight: 20),
    ]).animate(_curve);

    // Opacity: fade in fast, hold, fade out
    _opacityAnimation = TweenSequence([
      TweenSequenceItem(tween: Tween(begin: 0.0, end: 1.0), weight: 15),
      TweenSequenceItem(tween: ConstantTween(1.0), weight: 65),
      TweenSequenceItem(tween: Tween(begin: 1.0, end: 0.0), weight: 20),
    ]).animate(_curve);

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _setupAnimation();
    });
  }

  void _setupAnimation() {
    final startRenderBox = MatrixState.pAnyState.getRenderBox(
      widget.startTarget,
    );
    final endRenderBox = MatrixState.pAnyState.getRenderBox(widget.endTarget);

    if (startRenderBox == null || endRenderBox == null) {
      _close();
      return;
    }

    final startOffset = startRenderBox.localToGlobal(Offset.zero);
    final endOffset = endRenderBox.localToGlobal(Offset.zero);
    final startSize = startRenderBox.size;
    final endSize = endRenderBox.size;

    final from = Offset(
      startOffset.dx + startSize.width / 2,
      startOffset.dy + startSize.height / 2,
    );
    final to = Offset(
      endOffset.dx + endSize.width / 2,
      endOffset.dy + endSize.height,
    );

    _positionAnimation = Tween<Offset>(begin: from, end: to).animate(_curve);

    // Arc: offset peaks in the middle — pulls the path into a gentle curve
    final arcHeight = ((to.dy - from.dy).abs() * 0.3).clamp(40.0, 120.0);
    _arcAnimation = TweenSequence([
      TweenSequenceItem(tween: Tween(begin: 0.0, end: -arcHeight), weight: 50),
      TweenSequenceItem(tween: Tween(begin: -arcHeight, end: 0.0), weight: 50),
    ]).animate(_curve);

    if (mounted) setState(() => _ready = true);

    _controller.forward().then((_) => _close());
  }

  @override
  void dispose() {
    _controller.dispose();
    widget.onClose();
    super.dispose();
  }

  Duration get _duration => const Duration(milliseconds: 1800);

  void _close() {
    MatrixState.pAnyState.closeOverlay(widget.overlayKey);
  }

  @override
  Widget build(BuildContext context) {
    // Decoration, so it keeps the bright [PangeaColors.goldFixedDim] rather than
    // the readable [PangeaColors.goldGraphic] its siblings took (#8983): this
    // star pops, arcs and fades over whatever is behind the overlay, and the
    // state it celebrates is carried persistently by the header's diamonds.
    // It flies to the active goal's slot, which need not be the goal earned
    // (activity-session.instructions.md, "The goal header").
    final iconColor = Theme.of(context).pangea.goldFixedDim;

    return IgnorePointer(
      ignoring: true,
      child: Stack(
        fit: StackFit.expand,
        children: [
          AnimatedBuilder(
            animation: _controller,
            builder: (context, child) {
              if (!_ready || _positionAnimation == null) {
                return const SizedBox();
              }

              final pos = _positionAnimation!.value;
              final arc = _arcAnimation!.value;

              return Positioned(
                left: pos.dx - 20, // center the 40px icon
                top: pos.dy + arc - 20,
                child: Opacity(
                  opacity: _opacityAnimation.value,
                  child: Transform.scale(
                    scale: _scaleAnimation.value,
                    child: child!,
                  ),
                ),
              );
            },
            child: GoalDiamond(earned: true, size: 40.0, color: iconColor),
          ),
        ],
      ),
    );
  }
}
