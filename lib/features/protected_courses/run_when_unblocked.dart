import 'package:flutter/foundation.dart';

/// Runs [run] once, the first time [blocked] reads false: at [start], or on a
/// later [retry] notification. The Protected course prompt gives way to the
/// world-map tour this way and still shows once the tour ends, in the same
/// session, with no timer.
class RunWhenUnblocked {
  final bool Function() blocked;
  final Listenable retry;
  final VoidCallback run;

  RunWhenUnblocked({
    required this.blocked,
    required this.retry,
    required this.run,
  });

  void start() {
    retry.addListener(_check);
    _check();
  }

  void dispose() => retry.removeListener(_check);

  void _check() {
    if (blocked()) return;
    // Removed before running, so it runs once only.
    retry.removeListener(_check);
    run();
  }
}
