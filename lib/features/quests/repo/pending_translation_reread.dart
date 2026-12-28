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
  /// limit on the whole wait would leave the rest in the original. Time the
  /// learner is away does not count ([_checkAway]).
  static const Duration maxWait = Duration(minutes: 2);

  /// The clock the rate-limit pause runs on, so the two never disagree.
  static DateTime get _now => RateLimitPause.now();

  Timer? _timer;

  /// Ends it at [_stopAt] even while a read hangs.
  Timer? _limit;
  late T _lastAnswer;
  late DateTime _stopAt;

  /// When the read under way or coming next is due.
  late DateTime _readDue;

  /// What was left until [_stopAt] when the learner went away; null while
  /// they are here.
  Duration? _heldTime;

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

  void _restartLimit([Duration wait = maxWait]) {
    _heldTime = null;
    _stopAt = _now.add(wait);
    _limit?.cancel();
    _limit = Timer(wait, _onLimit);
  }

  void _onLimit() {
    final away = _checkAway(due: _stopAt, since: _stopAt);
    final left = _stopAt.difference(_now);
    if (!away && left <= Duration.zero) return _giveUp();
    _limit?.cancel();
    _limit = Timer(away ? every : left, _onLimit);
  }

  /// Whether the learner is away: another page covers this one, or the OS may
  /// suspend the app. Holds the time left while they are, and gives it back
  /// once they return, with enough for one more read at least.
  ///
  /// A device or browser tab that slept cannot say so, but shows it: the clock
  /// is then well past [due]. The time left is what it was at [since].
  bool _checkAway({required DateTime due, required DateTime since}) {
    final now = _now;
    final isAway =
        !SuspensionGate.instance.open.value || isShowing?.call() == false;
    final slept = now.isAfter(due.add(interval));
    if (_heldTime == null && (isAway || slept)) {
      final left = _stopAt.difference(slept ? since : now);
      _heldTime = left < interval ? interval : left;
    }
    if (isAway) return true;
    if (_heldTime case final held?) {
      _restartLimit(held);
      // So that a read overdue from before is not taken for another sleep.
      _readDue = now;
    }
    return false;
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
    _readDue = _now.add(wait);
    if (_heldTime == null && _readDue.isAfter(_stopAt)) return _giveUp();
    _timer = Timer(wait, _readAgain);
  }

  void _giveUp() {
    _stop();
    onRead(_lastAnswer);
  }

  Future<void> _readAgain() async {
    if (_checkAway(due: _readDue, since: _readDue)) return _schedule(every);
    // Every activity read stops while the server has asked us to wait.
    final pause = RateLimitPause.choreoReads.remaining;
    if (pause > Duration.zero) return _schedule(pause);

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
    if (!_active) return;
    // The device may have slept while it read.
    _checkAway(due: _stopAt, since: _readDue);
    _schedule(every);
  }
}
