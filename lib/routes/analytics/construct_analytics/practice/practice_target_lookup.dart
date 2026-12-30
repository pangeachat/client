import 'dart:math';

/// The targets [targetsOf] finds for each of [items], in the order of [items],
/// up to [limit].
///
/// Each look-up can wait on the server, so they run [_atOnce] at a time: one
/// by one, a full list held up the start page. No more are started once there
/// are enough.
Future<List<T>> lookUpPracticeTargets<S, T>(
  List<S> items, {
  required int limit,
  required Future<List<T>> Function(S item) targetsOf,
}) async {
  final targets = <T>[];
  for (
    var start = 0;
    start < items.length && targets.length < limit;
    start += _atOnce
  ) {
    final found = await Future.wait(
      items.sublist(start, min(start + _atOnce, items.length)).map(targetsOf),
    );
    targets.addAll(found.expand((t) => t));
  }
  return targets.take(limit).toList();
}

const int _atOnce = 10;
