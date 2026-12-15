import 'dart:async';

import 'package:collection/collection.dart';

/// Runs at most [maxRunning] reads at once. The rest wait, and the one asked
/// for last runs next, so what the learner just opened never sits behind the
/// reads the app started in the background.
class ConcurrentReadLimit {
  ConcurrentReadLimit({required this.maxRunning, required this.maxHold});

  final int maxRunning;

  /// How long a read keeps its place. A read can hang with no timeout of its
  /// own; past this it carries on, but stops holding up the ones waiting.
  final Duration maxHold;

  int _running = 0;
  final List<_WaitingRead> _waiting = [];

  /// Runs [read] now if there is room, else once there is. [key] names it for
  /// [moveToFront].
  Future<T> run<T>(String key, Future<T> Function() read) async {
    if (_running >= maxRunning) {
      final waiting = _WaitingRead(key);
      _waiting.add(waiting);
      await waiting.turn.future;
    } else {
      _running++;
    }

    final hold = Timer(maxHold, _release);
    try {
      return await read();
    } finally {
      if (hold.isActive) {
        hold.cancel();
        _release();
      }
    }
  }

  /// Makes the waiting read named [key] the next to run. Does nothing when it
  /// is already running.
  void moveToFront(String key) {
    final waiting = _waiting.lastWhereOrNull((read) => read.key == key);
    if (waiting == null) return;
    _waiting
      ..remove(waiting)
      ..add(waiting);
  }

  /// Hands this place to the next waiting read, else frees it.
  void _release() {
    if (_waiting.isEmpty) {
      _running--;
    } else {
      _waiting.removeLast().turn.complete();
    }
  }
}

class _WaitingRead {
  _WaitingRead(this.key);

  final String key;
  final Completer<void> turn = Completer<void>();
}
