import 'dart:math';

import 'package:fluffychat/features/analytics/xp_values.dart';
import 'package:fluffychat/features/quests/can_do_merges.dart';
import 'package:fluffychat/features/quests/can_do_totals.dart';
import 'package:fluffychat/features/quests/course_progress_event.dart';

/// A learner's best on one Can-Do: the most XP they have ever had on it, and
/// their stars for it. Neither ever goes down.
class CanDoBest {
  final int bestXp;
  final int stars;

  const CanDoBest({required this.bestXp, required this.stars});

  CanDoBest _raisedTo(CanDoBest other) => CanDoBest(
    bestXp: max(bestXp, other.bestXp),
    stars: max(stars, other.stars),
  );
}

/// The learner's own record of their best on every Can-Do in one language
/// (#10087): the `pangea.can_do_stars` state event of that language's
/// analytics room. A course's Can-Do is complete once the best XP here
/// reaches the number the course asks for now (#10086), and stars are counted
/// from it whatever any course asks for.
///
/// Can-Dos merged into one ([merges]) read as that one, at the highest of each
/// number any of them holds. Their own entries stay as they were saved, so
/// without the merges none reads lower than it did.
class CanDoStars {
  /// Each entry by the id it was saved under.
  final Map<String, CanDoBest> canDos;

  final CanDoMerges merges;

  /// [canDos] read through [merges].
  final Map<String, CanDoBest> _current;

  const CanDoStars._(this.canDos, this.merges, this._current);

  factory CanDoStars(
    Map<String, CanDoBest> canDos, {
    CanDoMerges merges = CanDoMerges.none,
  }) {
    final current = <String, CanDoBest>{};
    for (final MapEntry(:key, :value) in canDos.entries) {
      final id = merges.currentOf(key);
      current[id] = current[id]?._raisedTo(value) ?? value;
    }
    return CanDoStars._(canDos, merges, current);
  }

  static const CanDoStars none = CanDoStars._({}, CanDoMerges.none, {});

  static const _canDosKey = 'can_dos';
  static const _bestXpKey = 'best_xp';
  static const _starsKey = 'stars';

  /// Null when [json] isn't a record: it is read from room state another
  /// device may have written. An entry that can't be read is left out.
  static CanDoStars? fromJson(
    Map<String, Object?> json, {
    CanDoMerges merges = CanDoMerges.none,
  }) {
    final canDos = json[_canDosKey];
    if (canDos is! Map) return null;
    return CanDoStars({
      for (final MapEntry(:key, :value) in canDos.entries)
        if (key is String && value is Map)
          key: CanDoBest(
            bestXp: _intOf(value[_bestXpKey]),
            stars: _intOf(value[_starsKey]),
          ),
    }, merges: merges);
  }

  static int _intOf(Object? value) => value is num ? value.toInt() : 0;

  Map<String, Object?> toJson() => {
    _canDosKey: {
      for (final MapEntry(:key, :value) in canDos.entries)
        key: {_bestXpKey: value.bestXp, _starsKey: value.stars},
    },
  };

  int bestXpOf(String canDoId) => _bestOf(canDoId)?.bestXp ?? 0;

  int starsOf(String canDoId) => _bestOf(canDoId)?.stars ?? 0;

  CanDoBest? _bestOf(String canDoId) => _current[merges.currentOf(canDoId)];

  /// The learner's stars in the language: every Can-Do's together.
  int get total => _current.values.fold(0, (sum, best) => sum + best.stars);

  /// This record and [other] taking the higher of each number.
  CanDoStars mergedWith(CanDoStars? other) => other == null
      ? this
      : CanDoStars({
          ...canDos,
          for (final MapEntry(:key, :value) in other.canDos.entries)
            key: canDos[key]?._raisedTo(value) ?? value,
        }, merges: merges);

  /// Whether any number here is higher than [other]'s.
  bool isAbove(CanDoStars? other) => canDos.entries.any(
    (entry) =>
        entry.value.bestXp > (other?.bestXpOf(entry.key) ?? 0) ||
        entry.value.stars > (other?.starsOf(entry.key) ?? 0),
  );

  /// The learner's best on each Can-Do now: what the record holds ([stored],
  /// null before the first write), raised to [totals].
  ///
  /// A Can-Do the record has no entry for starts from the learner's
  /// [courseRecords] as well, so nothing they had reached before the record
  /// began is lost: the XP a course last posted for it, and the number it was
  /// completed at. One already completed when the record begins has a star,
  /// whatever number its course asked for.
  factory CanDoStars.current({
    required CanDoStars? stored,
    required CanDoTotals totals,
    required Iterable<CourseProgressEvent> courseRecords,
  }) {
    final merges = totals.merges;
    final held = stored == null
        ? null
        : CanDoStars(stored.canDos, merges: merges);
    final ids = {
      ...?held?._current.keys,
      ...totals.canDoIds,
      for (final record in courseRecords)
        ...record.canDos.keys.map(merges.currentOf),
    };
    return CanDoStars({
      ...?held?.canDos,
      for (final id in ids) id: ?_bestNow(id, held, totals, courseRecords),
    }, merges: merges);
  }

  static CanDoBest? _bestNow(
    String id,
    CanDoStars? stored,
    CanDoTotals totals,
    Iterable<CourseProgressEvent> courseRecords,
  ) {
    final merges = totals.merges;
    final kept = stored?._bestOf(id);
    var bestXp = max(totals.xpOf(id).total, kept?.bestXp ?? 0);
    var completed = false;
    for (final (record, entry) in [
      for (final record in courseRecords)
        for (final MapEntry(:key, :value) in record.canDos.entries)
          if (merges.currentOf(key) == id) (record, value),
    ]) {
      bestXp = max(bestXp, entry.bestXp ?? 0);
      if (kept != null) continue;
      final completedAt =
          entry.xpToCompleteAtFirstCompletion ??
          (entry.completed ? record.xpToComplete : null);
      bestXp = max(bestXp, max(entry.xp, completedAt ?? 0));
      completed |= completedAt != null;
    }
    if (kept == null && bestXp <= 0) return null;
    completed |= totals.courses.any(
      (course) =>
          bestXp >= course.xpToComplete &&
          course.orderedLoIds.any((loId) => merges.currentOf(loId) == id),
    );
    return CanDoBest(
      bestXp: bestXp,
      stars: max(
        kept?.stars ?? 0,
        max(bestXp ~/ kXpPerStar, stored == null && completed ? 1 : 0),
      ),
    );
  }
}
