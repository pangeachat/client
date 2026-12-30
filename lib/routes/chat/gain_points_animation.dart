import 'dart:math';

import 'package:flutter/material.dart';

import 'package:fluffychat/config/app_config.dart';
import 'package:fluffychat/config/pangea_colors.dart';
import 'package:fluffychat/features/overlay/overlay.dart';
import 'package:fluffychat/features/overlay/overlay_display_details.dart';
import 'package:fluffychat/widgets/matrix.dart';

class PointsGainedAnimation extends StatefulWidget {
  final int points;
  final String targetID;
  final bool invert;

  /// Whether the particles leave in every direction and keep going, rather
  /// than up and then falling: for an anchor at the top of the screen, where
  /// up is off it (#10084).
  final bool outward;

  /// The overlay this burst opens, so a second burst on the same anchor (a
  /// goal's, beside the message's own) opens its own rather than being refused.
  final String? overlayKey;

  const PointsGainedAnimation({
    super.key,
    required this.points,
    required this.targetID,
    this.overlayKey,
    this.invert = false,
    this.outward = false,
  });

  /// Hosted in the Overlay nearest the anchor itself, resolved from the
  /// registry — never a listener's context. The construct streams reach every
  /// live listener, so an open chat hears XP earned on the vocab panel; an
  /// overlay resolved from the chat's context lives in its nested Navigator,
  /// where an anchor in another panel never paints (#8613). No-op when the
  /// anchor isn't mounted: an unlinked follower wouldn't paint either.
  static void show(
    String targetId,
    int points, {
    String tag = 'points',
    bool outward = false,
  }) {
    if (points == 0) return;
    final anchorContext = MatrixState.pAnyState
        .layerLinkAndKey(targetId)
        .key
        .currentContext;
    if (anchorContext == null) return;
    final overlayKey = "${targetId}_$tag";
    OverlayUtil.showOverlay(
      context: anchorContext,
      child: PointsGainedAnimation(
        points: points,
        targetID: targetId,
        overlayKey: overlayKey,
        outward: outward,
      ),
      displayDetails: TransformOverlayDisplayDetails(
        overlayKey: overlayKey,
        followerAnchor: outward ? Alignment.center : Alignment.bottomCenter,
        targetAnchor: outward ? Alignment.center : Alignment.bottomCenter,
        transformTargetId: targetId,
        closePrevOverlay: false,
        backDropToDismiss: false,
        ignorePointer: true,
        canPop: false,
        // It takes no taps, so a tutorial that blocks other overlays has
        // nothing to protect from it, and its greeting word earns XP.
        bypassBlockingOverlays: true,
      ),
    );
  }

  @override
  PointsGainedAnimationState createState() => PointsGainedAnimationState();
}

class PointsGainedAnimationState extends State<PointsGainedAnimation>
    with SingleTickerProviderStateMixin {
  /// The progress bar's gold, not the 3:1 mark gold: the burst is decoration
  /// that repeats what the bar shows (#9112).
  Color get gainColor => Theme.of(context).pangea.goldFixedDim;
  Color get loseColor => Theme.of(context).pangea.errorGraphic;

  AnimationController? _controller;
  Animation<double>? _fadeAnimation;
  Animation<double>? _progressAnimation;

  final List<Offset> _trajectories = [];
  final Random _random = Random();

  static const double _particleSpeed = 50;
  static const double gravity = 15;

  /// A third of how far an outward particle ends from its anchor.
  static const double _outwardSpeed = 26;
  static const int duration = 2000;

  /// Size of the "+" / "-" particles. Deliberately independent of the device
  /// text scaler — these are decorative animation particles, not readable
  /// text, so they stay the same size at every text size setting.
  static const double _particleFontSize = AppConfig.messageFontSize * 1.2;

  @override
  void initState() {
    super.initState();
    if (_points == 0) return;

    _controller = AnimationController(
      duration: const Duration(milliseconds: duration),
      vsync: this,
    );

    _progressAnimation = Tween<double>(
      begin: 0.0,
      end: 3.0,
    ).animate(CurvedAnimation(parent: _controller!, curve: Curves.easeOut));

    _fadeAnimation = Tween<double>(
      begin: 1.0,
      end: 0.0,
    ).animate(CurvedAnimation(parent: _controller!, curve: Curves.easeIn));

    initParticleTrajectories();
    _controller?.forward().then((_) {
      if (!mounted) return;
      MatrixState.pAnyState.closeOverlay(_overlayKey);
    });
  }

  String get _overlayKey => widget.overlayKey ?? "${widget.targetID}_points";

  int get _points => widget.points.clamp(-25, 25);

  void initParticleTrajectories() {
    for (int i = 0; i < _points.abs(); i++) {
      if (widget.outward) {
        // Spread evenly round the anchor, each a little off its spoke.
        final angle =
            (i + (_random.nextDouble() - 0.5) * 0.6) / _points.abs() * 2 * pi;
        final speed = _outwardSpeed * (0.6 + _random.nextDouble() * 0.4);
        _trajectories.add(Offset(speed * cos(angle), speed * sin(angle)));
        continue;
      }
      final angle =
          (i - _points.abs() / 2) / _points.abs() * (pi / 3) +
          (_random.nextDouble() - 0.5) * pi / 6 +
          pi / 2;

      final speedMultiplier =
          0.75 + _random.nextDouble() / 4; // Random speed multiplier.
      final speed =
          _particleSpeed *
          speedMultiplier *
          (_points > 0 ? 2 : 1); // Exponential speed.
      _trajectories.add(
        Offset(
          speed * cos(angle) * (widget.invert ? -1 : 1),
          -speed * sin(angle) * (widget.invert ? -1 : 1),
        ),
      );
    }
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_points == 0 ||
        _controller == null ||
        _fadeAnimation == null ||
        _progressAnimation == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          MatrixState.pAnyState.closeOverlay(_overlayKey);
        }
      });
      return const SizedBox();
    }

    final textColor = _points > 0 ? gainColor : loseColor;

    final plusWidget = Text(
      _points > 0 ? "+" : "-",
      // The particles fly along trajectories measured in fixed pixels, so a
      // scaled glyph would drift off its own path. Decoration is the one thing
      // the device text scaler does not drive (issue #7719).
      textScaler: TextScaler.noScaling,
      style: TextStyle(
        fontSize: _particleFontSize,
        color: textColor,
        height: 1.3,
      ),
    );

    // Decoration: a screen reader would otherwise read every "+" glyph.
    return ExcludeSemantics(
      child: Material(
        type: MaterialType.transparency,
        child: FadeTransition(
          opacity: _fadeAnimation!,
          child: IgnorePointer(
            ignoring: _controller!.isAnimating,
            child: Stack(
              children: List.generate(_points.abs(), (index) {
                return AnimatedBuilder(
                  animation: _controller!,
                  builder: (context, child) {
                    final progress = _progressAnimation!.value;
                    final trajectory = _trajectories[index];
                    return Transform.translate(
                      offset: Offset(
                        trajectory.dx * progress,
                        trajectory.dy * progress +
                            (widget.outward ? 0 : gravity * pow(progress, 2)),
                      ),
                      child: plusWidget,
                    );
                  },
                );
              }),
            ),
          ),
        ),
      ),
    );
  }
}
