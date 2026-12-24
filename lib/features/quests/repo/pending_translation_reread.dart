import 'dart:async';

import 'package:async/async.dart';

import 'package:fluffychat/pangea/common/network/rate_limit_pause.dart';
import 'package:fluffychat/pangea/common/utils/suspension_gate.dart';

/// Repeats a page's activity read while the server is still translating some
/// of its cards (`translation_pending`), so they fill in without a restart
/// (pangeachat/2-step-choreographer#3104). One per open page, which cancels it
/// when the learner leaves.
class PendingTranslationReread<T> {
  PendingTranslationReread({
    required this.read,
    required this.isPending,
    required this.onRead,
    this.isShowing,
  });

  /// The same request again. It reports its own failures; a failed one leaves
  /// the page as it is and is tried again at the next interval.
  final Future<Result<T>> Function() read;

  /// Whether any entry of an answer still waits for its translation.
  final bool Function(T answer) isPending;

  /// Shows a fresh answer. Never called after [cancel].
  final void Function(T answer) onRead;

  /// Whether the learner can see the page now; no read goes out while not.
  final bool Function()? isShowing;

  static const Duration interval = Duration(seconds: 15);

  /// How long after the first answer reads may still go out.
  static const Duration maxWait = Duration(minutes: 2);

  /// The clock the rate-limit pause runs on, so the two never disagree.
  static DateTime get _now => RateLimitPause.now();

  Timer? _timer;
  late final DateTime _stopAt;
  bool _cancelled = false;

  /// Starts from the page's own [answer]. Does nothing when it waits for no
  /// translation.
  void follow(T answer) {
    if (!isPending(answer)) return;
    _stopAt = _now.add(maxWait);
    _schedule(interval);
  }

  void cancel() {
    _cancelled = true;
    _timer?.cancel();
  }

  void _schedule(Duration wait) {
    if (_cancelled || _now.add(wait).isAfter(_stopAt)) return;
    _timer = Timer(wait, _readAgain);
  }

  Future<void> _readAgain() async {
    // The device slept past the limit with the timer pending.
    if (_now.isAfter(_stopAt)) return;
    // Every activity read stops while the server has asked us to wait.
    final pause = RateLimitPause.choreoReads.remaining;
    if (pause > Duration.zero) return _schedule(pause);
    if (!SuspensionGate.instance.open.value || isShowing?.call() == false) {
      return _schedule(interval);
    }

    final result = await read();
    if (_cancelled) return;
    if (result case ValueResult(:final value)) {
      onRead(value);
      if (!isPending(value)) return;
    }
    _schedule(interval);
  }
}
