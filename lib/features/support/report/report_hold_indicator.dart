import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'package:fluffychat/features/support/report/counted_hold.dart';
import 'package:fluffychat/features/support/report/held_outline.dart';
import 'package:fluffychat/features/support/report/hold_message_layout.dart';
import 'package:fluffychat/l10n/l10n.dart';

/// Shows that a hold is counting toward a report: an outline around what the
/// user holds on, and beside it a snackbar that says what will happen, with a
/// bar that fills until it does.
class ReportHoldIndicator extends StatelessWidget {
  /// Null while no hold is counting.
  final ValueListenable<CountedHold?> hold;

  /// How long the bar takes to fill.
  final Duration duration;

  const ReportHoldIndicator({
    required this.hold,
    required this.duration,
    super.key,
  });

  static const Duration _fade = Duration(milliseconds: 150);

  @override
  Widget build(BuildContext context) {
    final screen = MediaQuery.of(context);
    return IgnorePointer(
      child: ExcludeSemantics(
        child: ValueListenableBuilder(
          valueListenable: hold,
          builder: (context, hold, _) => AnimatedSwitcher(
            duration: screen.disableAnimations ? Duration.zero : _fade,
            layoutBuilder: (current, previous) =>
                Stack(fit: StackFit.expand, children: [...previous, ?current]),
            child: hold == null
                ? const SizedBox.shrink()
                : CustomPaint(
                    // A hold is a new one even at the same place.
                    key: ObjectKey(hold),
                    painter: switch (hold.held) {
                      null => null,
                      final held => HeldOutline(
                        held: held,
                        color: Theme.of(context).colorScheme.error,
                      ),
                    },
                    child: CustomSingleChildLayout(
                      delegate: HoldMessageLayout(
                        hold: hold,
                        covered: screen.padding.copyWith(
                          bottom: max(
                            screen.padding.bottom,
                            screen.viewInsets.bottom,
                          ),
                        ),
                      ),
                      child: _CountingSnackBar(duration: duration),
                    ),
                  ),
          ),
        ),
      ),
    );
  }
}

/// Drawn here and not shown by the [ScaffoldMessenger], which can
/// place one only at the bottom and would queue it behind any other.
class _CountingSnackBar extends StatefulWidget {
  final Duration duration;

  const _CountingSnackBar({required this.duration});

  @override
  State<_CountingSnackBar> createState() => _CountingSnackBarState();
}

class _CountingSnackBarState extends State<_CountingSnackBar>
    with SingleTickerProviderStateMixin {
  /// The bar is the count itself, not decoration, so it takes its full time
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
    final theme = Theme.of(context);
    final style = theme.snackBarTheme;
    // As wide as its words.
    return IntrinsicWidth(
      child: Material(
        color: style.backgroundColor,
        shape: style.shape,
        elevation: style.elevation ?? 0,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 12,
            children: [
              Text(
                L10n.of(context).reportHoldHint,
                textAlign: TextAlign.center,
                // Larger than other snackbars: it is read at a glance, while
                // the finger stays down.
                style: theme.textTheme.titleLarge?.copyWith(
                  fontSize: 20,
                  color: style.contentTextStyle?.color,
                ),
              ),
              // The bar has no width of its own to give IntrinsicWidth.
              SizedBox(
                width: 0,
                child: AnimatedBuilder(
                  animation: _filled,
                  builder: (context, _) => LinearProgressIndicator(
                    value: _filled.value,
                    minHeight: 6,
                    borderRadius: BorderRadius.circular(3),
                    color: theme.colorScheme.primary,
                    backgroundColor: theme.colorScheme.surfaceContainerHighest,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
