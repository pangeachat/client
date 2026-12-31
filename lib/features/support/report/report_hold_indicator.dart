import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'package:fluffychat/l10n/l10n.dart';

/// Shows that a hold is counting toward a report: a snackbar that says what
/// will happen, with a bar that fills until it does. It is at the end of the
/// screen the finger is not near, so it never covers what the user holds on.
class ReportHoldIndicator extends StatelessWidget {
  /// The finger's position, or null while no hold is counting.
  final ValueListenable<Offset?> at;

  /// How long the bar takes to fill.
  final Duration duration;

  const ReportHoldIndicator({
    required this.at,
    required this.duration,
    super.key,
  });

  static const Duration _fade = Duration(milliseconds: 150);

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: ExcludeSemantics(
      child: LayoutBuilder(
        builder: (context, screen) => ValueListenableBuilder(
          valueListenable: at,
          builder: (context, finger, _) => AnimatedSwitcher(
            duration: MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : _fade,
            layoutBuilder: (current, previous) =>
                Stack(fit: StackFit.expand, children: [...previous, ?current]),
            child: finger == null
                ? const SizedBox.shrink()
                : Align(
                    // A hold is a new one even at the same place.
                    key: ObjectKey(finger),
                    alignment: finger.dy > screen.maxHeight / 2
                        ? Alignment.topCenter
                        : Alignment.bottomCenter,
                    child: _CountingSnackBar(duration: duration),
                  ),
          ),
        ),
      ),
    ),
  );
}

/// Drawn here and not shown by the [ScaffoldMessenger], which has no place for
/// one at the top and would queue it behind any other.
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
    return SafeArea(
      child: Container(
        width: style.width ?? double.infinity,
        margin: const EdgeInsets.all(16),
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
                  style: style.contentTextStyle,
                ),
                AnimatedBuilder(
                  animation: _filled,
                  builder: (context, _) => LinearProgressIndicator(
                    value: _filled.value,
                    minHeight: 6,
                    borderRadius: BorderRadius.circular(3),
                    color: theme.colorScheme.primary,
                    backgroundColor: theme.colorScheme.surfaceContainerHighest,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
