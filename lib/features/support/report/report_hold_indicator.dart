import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';

/// Shows that a hold is counting toward a report: a ring that fills around the
/// finger, and what will happen when it is full.
class ReportHoldIndicator extends StatelessWidget {
  /// The finger's position, or null while no hold is counting.
  final ValueListenable<Offset?> at;

  /// How long the ring takes to fill.
  final Duration duration;

  const ReportHoldIndicator({
    required this.at,
    required this.duration,
    super.key,
  });

  /// Wide enough to show around a fingertip.
  static const double _ringSize = 112;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: ExcludeSemantics(
      child: ValueListenableBuilder(
        valueListenable: at,
        builder: (context, finger, _) {
          if (finger == null) return const SizedBox.shrink();
          return Stack(
            children: [
              Positioned(
                left: finger.dx - _ringSize / 2,
                top: finger.dy - _ringSize / 2,
                width: _ringSize,
                height: _ringSize,
                child: _FillingRing(duration: duration),
              ),
              _Hint(finger: finger),
            ],
          );
        },
      ),
    ),
  );
}

class _FillingRing extends StatefulWidget {
  final Duration duration;

  const _FillingRing({required this.duration});

  static const double _strokeWidth = 8;

  @override
  State<_FillingRing> createState() => _FillingRingState();
}

class _FillingRingState extends State<_FillingRing>
    with SingleTickerProviderStateMixin {
  /// The ring is the count itself, not decoration, so it takes its full time
  /// under reduced motion too.
  late final AnimationController _filled = AnimationController(
    vsync: this,
    duration: widget.duration,
    animationBehavior: AnimationBehavior.preserve,
  )..forward();

  @override
  void dispose() {
    _filled.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return AnimatedBuilder(
      animation: _filled,
      builder: (context, _) => CircularProgressIndicator(
        value: _filled.value,
        strokeWidth: _FillingRing._strokeWidth,
        strokeAlign: CircularProgressIndicator.strokeAlignInside,
        color: colors.primary,
        backgroundColor: colors.surface.withAlpha(220),
      ),
    );
  }
}

/// The words, across the half of the screen the finger is not in.
class _Hint extends StatelessWidget {
  final Offset finger;

  const _Hint({required this.finger});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isFingerLow = finger.dy > MediaQuery.sizeOf(context).height / 2;
    return SafeArea(
      child: Align(
        alignment: isFingerLow
            ? const Alignment(0, -0.8)
            : const Alignment(0, 0.8),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Material(
            color: theme.colorScheme.inverseSurface,
            borderRadius: BorderRadius.circular(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                maxWidth: FluffyThemes.columnWidth,
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: 12,
                ),
                child: Text(
                  L10n.of(context).reportHoldHint,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.titleSmall?.copyWith(
                    color: theme.colorScheme.onInverseSurface,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
