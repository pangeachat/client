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

/// One target for each of [items], ranked best first, up to [limit]: that of
/// the first of its [candidatesOf] that no better-ranked item has tried and
/// that [lookUp] finds. An item with none is passed over.
///
/// The answer is what looking up one at a time would give. The look-ups each
/// item will need if the ones before it succeed run [_atOnce] at a time; only
/// one that turns out to be needed after a failure is waited for alone.
Future<List<T>> lookUpRankedTargets<S, C, T>(
  List<S> items, {
  required int limit,
  required Iterable<C> Function(S item) candidatesOf,
  required Future<T?> Function(S item, C candidate) lookUp,
}) async {
  final targets = <T>[];
  final tried = <C>{};
  for (
    var start = 0;
    start < items.length && targets.length < limit;
    start += _atOnce
  ) {
    final group = items.sublist(start, min(start + _atOnce, items.length));

    final expected = {...tried};
    final early = await Future.wait(
      group.map((item) async {
        for (final candidate in candidatesOf(item)) {
          if (!expected.add(candidate)) continue;
          return (candidate: candidate, found: await lookUp(item, candidate));
        }
        return null;
      }),
    );

    for (final (i, item) in group.indexed) {
      if (targets.length >= limit) break;
      for (final candidate in candidatesOf(item)) {
        if (!tried.add(candidate)) continue;
        final ready = early[i];
        final found = ready != null && ready.candidate == candidate
            ? ready.found
            : await lookUp(item, candidate);
        if (found == null) continue;
        targets.add(found);
        break;
      }
    }
  }
  return targets;
}

const int _atOnce = 10;
