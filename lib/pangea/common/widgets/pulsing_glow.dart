import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import 'package:fluffychat/config/app_config.dart';

/// A single ticker driving every [PulsingGlow] on screen.
///
/// The pulse is a pure function of elapsed time rather than of when a
/// particular widget started animating, so glows stay in phase however they
/// mount, unmount, or pause — hovering one role card never leaves it pulsing
/// against the beat of its neighbours (#8970, #9220).
///
/// The ticker only runs while something is listening.
class _PulseClock extends ChangeNotifier {
  _PulseClock._();

  static final _PulseClock instance = _PulseClock._();

  late final Ticker _ticker = Ticker((elapsed) {
    _elapsed = elapsed;
    notifyListeners();
    // A glow whose run just ended removed itself during that notification,
    // and hasListeners doesn't drop until notifyListeners returns.
    if (!hasListeners) _ticker.stop();
  });

  Duration _elapsed = Duration.zero;
  Duration get elapsed => _elapsed;

  @override
  void addListener(VoidCallback listener) {
    super.addListener(listener);
    if (!_ticker.isActive) {
      // A restarted ticker counts from zero; a run must not start from the
      // last run's time.
      _elapsed = Duration.zero;
      _ticker.start();
    }
  }

  @override
  void removeListener(VoidCallback listener) {
    super.removeListener(listener);
    if (!hasListeners) _ticker.stop();
  }
}

/// A primary-coloured glow that radiates out from behind [child] to say
/// "tap me" (#10003).
///
/// Each time it turns on — it mounts, [enabled] flips on, or its route comes
/// back on screen — it pulses [pulsesPerRun] times and stops. Motion that
/// starts on its own and lasts more than five seconds needs a pause control
/// under WCAG 2.2.2 (#9003), and a run this short needs none.
///
/// A [continuous] glow pulses until [enabled] goes false. Keep it for the one
/// action a screen is waiting on, where the learner's tap is what ends it.
///
/// Every glow is still when the platform asks for reduced motion: Android's
/// "Remove animations" and the web's prefers-reduced-motion come through
/// [MediaQuery], iOS's Reduce Motion only as an accessibility feature.
class PulsingGlow extends StatefulWidget {
  final bool enabled;
  final bool continuous;

  /// The glow's colour; the theme's primary when null.
  final Color? color;

  /// The shape the glow follows; the standard corner radius when null.
  final BorderRadius? borderRadius;
  final Widget child;

  const PulsingGlow({
    required this.child,
    this.enabled = true,
    this.continuous = false,
    this.color,
    this.borderRadius,
    super.key,
  });

  static const Duration pulseDuration = Duration(milliseconds: 1400);

  static const int pulsesPerRun = 3;

  /// How far past [child]'s edge the glow has spread when a pulse ends.
  static const double maxSpread = 10.0;

  /// Opacity of the glow as a pulse begins, at [child]'s edge.
  static const double maxOpacity = 0.45;

  @visibleForTesting
  static Duration get runDuration => pulseDuration * pulsesPerRun;

  /// How far through its pulse the glow is at [elapsed], from 0 as it leaves
  /// [child]'s edge to 1 as it fades out at [maxSpread].
  @visibleForTesting
  static double pulseProgress(Duration elapsed) {
    final int pulse = pulseDuration.inMicroseconds;
    return Curves.easeOut.transform(elapsed.inMicroseconds % pulse / pulse);
  }

  @override
  State<PulsingGlow> createState() => _PulsingGlowState();
}

class _PulsingGlowState extends State<PulsingGlow> with WidgetsBindingObserver {
  static _PulseClock get _clock => _PulseClock.instance;

  /// Clock time the current run started at; null when no run is going.
  Duration? _runStart;

  /// The run ended while the glow stayed on. Cleared when it turns off, so
  /// turning it back on starts a new run.
  bool _runDone = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncRun();
  }

  @override
  void didChangeAccessibilityFeatures() => setState(_syncRun);

  @override
  void didUpdateWidget(PulsingGlow oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncRun();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _endRun();
    super.dispose();
  }

  bool get _reduceMotion =>
      MediaQuery.disableAnimationsOf(context) ||
      WidgetsBinding
          .instance
          .platformDispatcher
          .accessibilityFeatures
          .reduceMotion;

  void _syncRun() {
    // TickerMode is false for routes that aren't on screen — no reason to
    // hold the shared ticker awake for a glow nobody can see.
    if (!widget.enabled ||
        _reduceMotion ||
        !TickerMode.valuesOf(context).enabled) {
      _endRun();
      _runDone = false;
      return;
    }
    if (_runStart != null || _runDone) return;

    _clock.addListener(_endShortRun);
    // Start at the top of the pulse the clock is in, so a glow that turns on
    // beside running ones joins them in phase, and that pulse counts.
    final int pulse = PulsingGlow.pulseDuration.inMicroseconds;
    _runStart = Duration(
      microseconds: _clock.elapsed.inMicroseconds ~/ pulse * pulse,
    );
  }

  /// The painter redraws itself from the clock; the state only rebuilds when
  /// a short run is over.
  void _endShortRun() {
    if (widget.continuous ||
        _clock.elapsed - _runStart! < PulsingGlow.runDuration) {
      return;
    }
    setState(() {
      _endRun();
      _runDone = true;
    });
  }

  void _endRun() {
    if (_runStart == null) return;
    _clock.removeListener(_endShortRun);
    _runStart = null;
  }

  @override
  Widget build(BuildContext context) {
    // The CustomPaint stays when the glow stops, so the child isn't remounted.
    return CustomPaint(
      painter: _runStart == null
          ? null
          : _PulsingGlowPainter(
              clock: _clock,
              color: widget.color ?? Theme.of(context).colorScheme.primary,
              borderRadius:
                  widget.borderRadius ??
                  BorderRadius.circular(AppConfig.borderRadius),
            ),
      child: widget.child,
    );
  }
}

/// Paints the glow where [clock] has it: a ring around the child's outline,
/// spreading out to [PulsingGlow.maxSpread] and fading as it goes.
///
/// Only the ring is painted, never inside the outline, so the glow radiates
/// outward the same way behind a see-through child (an emoji, a word in a
/// message) as behind a solid button.
class _PulsingGlowPainter extends CustomPainter {
  final _PulseClock clock;
  final Color color;
  final BorderRadius borderRadius;

  _PulsingGlowPainter({
    required this.clock,
    required this.color,
    required this.borderRadius,
  }) : super(repaint: clock);

  @override
  void paint(Canvas canvas, Size size) {
    final progress = PulsingGlow.pulseProgress(clock.elapsed);
    final outline = borderRadius.toRRect(Offset.zero & size);
    canvas.drawDRRect(
      outline.inflate(PulsingGlow.maxSpread * progress),
      outline,
      Paint()
        ..color = color.withValues(
          alpha: PulsingGlow.maxOpacity * (1 - progress),
        ),
    );
  }

  @override
  bool shouldRepaint(_PulsingGlowPainter oldDelegate) =>
      oldDelegate.clock != clock ||
      oldDelegate.color != color ||
      oldDelegate.borderRadius != borderRadius;

  /// Decoration only: a screen reader has nothing to hear in it, so a pulse
  /// doesn't rebuild the semantics tree every frame.
  @override
  bool shouldRebuildSemantics(_PulsingGlowPainter oldDelegate) => false;

  /// Takes no taps, so a tap lands on the same thing whether or not the glow
  /// is running.
  @override
  bool hitTest(Offset position) => false;
}
