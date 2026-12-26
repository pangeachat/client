import 'dart:async';

import 'package:async/async.dart';

import 'package:fluffychat/pangea/common/network/rate_limit_pause.dart';
import 'package:fluffychat/pangea/common/utils/suspension_gate.dart';

/// Repeats a page's activity read while the server is still translating it, or
/// some of its cards (`translation_pending`), so they fill in without a restart
/// (pangeachat/2-step-choreographer#3104). One per open page, which cancels it
/// when the learner leaves.
class PendingTranslationReread<T> {
  PendingTranslationReread({
    required this.read,
    required this.isPending,
    required this.onRead,
    this.isShowing,
    this.every = interval,
  });

  /// The same request again. It reports its own failures; a failed one leaves
  /// the page as it is and is tried again at the next interval.
  final Future<Result<T>> Function() read;

  /// Whether any entry of an answer still waits for its translation.
  final bool Function(T answer) isPending;

  /// Shows an answer: each fresh one, and the last one again if the reads
  /// stop with entries still waiting, so that its cards stop saying they are
  /// being translated ([isActive]). Never called after [cancel].
  final void Function(T answer) onRead;

  /// Whether the learner can see the page now; no read goes out while not.
  final bool Function()? isShowing;

  /// How long between reads.
  final Duration every;

  static const Duration interval = Duration(seconds: 15);

  /// How long after the first answer reads may still go out.
  static const Duration maxWait = Duration(minutes: 2);

  /// The clock the rate-limit pause runs on, so the two never disagree.
  static DateTime get _now => RateLimitPause.now();

  Timer? _timer;

  /// Ends it at [maxWait] even while a read hangs.
  Timer? _limit;
  late T _lastAnswer;
  late final DateTime _stopAt;
  bool _cancelled = false;

  /// Whether another read is coming or under way: only then may a card say it
  /// is being translated.
  bool get isActive => _active;
  bool _active = false;

  /// Starts from the page's own [answer]. Does nothing when it waits for no
  /// translation.
  void follow(T answer) {
    if (!isPending(answer)) return;
    _stopAt = _now.add(maxWait);
    _active = true;
    _lastAnswer = answer;
    _limit = Timer(maxWait, _giveUp);
    _schedule(every);
  }

  void cancel() {
    _cancelled = true;
    _stop();
  }

  void _stop() {
    _active = false;
    _timer?.cancel();
    _limit?.cancel();
  }

  void _schedule(Duration wait) {
    if (_now.add(wait).isAfter(_stopAt)) return _giveUp();
    _timer = Timer(wait, _readAgain);
  }

  void _giveUp() {
    _stop();
    onRead(_lastAnswer);
  }

  Future<void> _readAgain() async {
    // The device slept past the limit with the timer pending.
    if (_now.isAfter(_stopAt)) return _giveUp();
    // Every activity read stops while the server has asked us to wait.
    final pause = RateLimitPause.choreoReads.remaining;
    if (pause > Duration.zero) return _schedule(pause);
    if (!SuspensionGate.instance.open.value || isShowing?.call() == false) {
      return _schedule(every);
    }

    final result = await read();
    if (_cancelled) return;
    if (result case ValueResult(:final value)) {
      _lastAnswer = value;
      if (!isPending(value)) _stop();
      // An answer that lands after the limit is still shown, without starting
      // the wait again.
      onRead(value);
    }
    if (_active) _schedule(every);
  }
}
