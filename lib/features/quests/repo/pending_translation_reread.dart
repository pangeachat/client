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
    required this.pendingCount,
    required this.onRead,
    this.isShowing,
    this.every = interval,
  });

  /// The same request again. It reports its own failures; a failed one leaves
  /// the page as it is and is tried again at the next interval.
  final Future<Result<T>> Function() read;

  /// How many entries of an answer still wait for their translation.
  final int Function(T answer) pendingCount;

  /// Shows an answer: each fresh one, and the last one again if the reads
  /// stop with entries still waiting, so that its cards stop saying they are
  /// being translated ([isActive]). Never called after [cancel].
  final void Function(T answer) onRead;

  /// Whether the learner can see the page now; no read goes out while not.
  final bool Function()? isShowing;

  /// How long between reads.
  final Duration every;

  static const Duration interval = Duration(seconds: 15);

  /// How long reads go on without a translation arriving: counted from the
  /// first answer, and again from each one with fewer entries waiting than any
  /// before it. The server translates a large course a part at a time, so a
  /// limit on the whole wait would leave the rest in the original.
  static const Duration maxWait = Duration(minutes: 2);

  /// The clock the rate-limit pause runs on, so the two never disagree.
  static DateTime get _now => RateLimitPause.now();

  Timer? _timer;

  /// Ends it at [_stopAt] even while a read hangs.
  Timer? _limit;
  late T _lastAnswer;
  late DateTime _stopAt;

  /// The fewest entries any answer so far left waiting.
  late int _fewestPending;
  bool _cancelled = false;

  /// Whether another read is coming or under way: only then may a card say it
  /// is being translated.
  bool get isActive => _active;
  bool _active = false;

  /// Starts from the page's own [answer]. Does nothing when it waits for no
  /// translation.
  void follow(T answer) {
    _fewestPending = pendingCount(answer);
    if (_fewestPending == 0) return;
    _active = true;
    _lastAnswer = answer;
    _restartLimit();
    _schedule(every);
  }

  void _restartLimit() {
    _stopAt = _now.add(maxWait);
    _limit?.cancel();
    _limit = Timer(maxWait, _giveUp);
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
      final pending = pendingCount(value);
      if (pending == 0) {
        _stop();
      } else if (_active && pending < _fewestPending) {
        _fewestPending = pending;
        _restartLimit();
      }
      // An answer that lands after the limit is still shown, without starting
      // the wait again.
      onRead(value);
    }
    if (_active) _schedule(every);
  }
}
