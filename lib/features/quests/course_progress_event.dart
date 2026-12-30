import 'package:collection/collection.dart';

import 'package:fluffychat/features/quests/can_do_progress.dart';

/// One course's Mission figures as the learner's app shows them, stored in
/// their analytics room for the teacher dashboard so it reads the app's
/// numbers instead of rebuilding them (client#9643). A `pangea.course_progress`
/// state event whose state key is the course room id.
class CourseProgressEvent {
  final DateTime computedAt;
  final String appVersion;

  /// The XP that completes a Mission in the course when this was written, so
  /// the dashboard can tell when a [CanDoProgress.completed] is out of date.
  final int xpToComplete;

  /// Every Mission the course carries, by Mission id.
  final Map<String, CanDoProgress> canDos;

  /// The Missions whose entry this copy of the app kept from another copy's
  /// record when it wrote this one ([after]), each with when that copy wrote
  /// it, which starts its hold ([storedFor]). Known only to the copy that
  /// wrote this; not stored.
  final Map<String, DateTime> keptFromAnotherCopy;

  const CourseProgressEvent({
    required this.computedAt,
    required this.appVersion,
    required this.xpToComplete,
    required this.canDos,
    this.keptFromAnotherCopy = const {},
  });

  static const _computedAtKey = 'computed_at';
  static const _appVersionKey = 'app_version';
  static const _xpToCompleteKey = 'xp_to_complete';
  static const _canDosKey = 'can_dos';

  /// Null when [json] isn't a record: it is read from room state another
  /// device may have written. An entry that can't be read is left out.
  static CourseProgressEvent? fromJson(Map<String, Object?> json) {
    final canDos = json[_canDosKey];
    final computedAt = json[_computedAtKey];
    final xpToComplete = json[_xpToCompleteKey];
    if (canDos is! Map || computedAt is! String || xpToComplete is! num) {
      return null;
    }
    final at = DateTime.tryParse(computedAt);
    if (at == null) return null;
    final appVersion = json[_appVersionKey];
    return CourseProgressEvent(
      computedAt: at.toUtc(),
      appVersion: appVersion is String ? appVersion : '',
      xpToComplete: xpToComplete.toInt(),
      canDos: {
        for (final entry in canDos.entries)
          if (entry.key is String)
            entry.key as String: ?CanDoProgress.fromJson(entry.value),
      },
    );
  }

  Map<String, Object?> toJson() => {
    _computedAtKey: computedAt.toUtc().toIso8601String(),
    _appVersionKey: appVersion,
    ..._figures,
  };

  /// Everything but when and by which version it was written.
  Map<String, Object?> get _figures => {
    _xpToCompleteKey: xpToComplete,
    _canDosKey: {
      for (final entry in canDos.entries) entry.key: entry.value.toJson(),
    },
  };

  /// Whether [other] is this very write: the same time and version.
  bool isSameWrite(CourseProgressEvent other) =>
      computedAt == other.computedAt && appVersion == other.appVersion;

  /// How long an entry another copy of the app set holds against a lower
  /// figure from this copy, counted from when that copy wrote it
  /// ([storedFor]). That time is by the other device's clock, so a clock
  /// far off shortens or lengthens the hold by as much.
  static const anotherCopyHoldsFor = Duration(hours: 1);

  /// The record one copy of the app writes after, from the room's record
  /// ([synced]) and this copy's own last write ([ownLast]), and the Missions
  /// whose entry in it another copy set, each with when it did.
  ///
  /// One account can be open in several copies at once (web and a phone, or
  /// two tabs), each reading its own device's data (client#9985). The record
  /// is this copy's own write while it hasn't synced back, else the room's,
  /// with the room's completion dates and any higher best XP kept
  /// ([CanDoProgress.keepingFrom]), so neither is dropped. An entry another
  /// copy set can't be lowered ([after])
  /// until [anotherCopyHoldsFor] after that copy wrote it, by [now]; this
  /// copy's own writes keep that time. After a restart this copy can't tell
  /// its own earlier write from another's, and a real fall in XP has to
  /// reach the record, so the hold ends. Two copies open at once can then
  /// swap a figure at most once an hour.
  static ({CourseProgressEvent? record, Map<String, DateTime> byAnotherCopy})
  storedFor({
    required CourseProgressEvent? synced,
    required CourseProgressEvent? ownLast,
    required DateTime now,
  }) {
    final (:record, :byAnotherCopy) = _storedFor(
      synced: synced,
      ownLast: ownLast,
    );
    return (
      record: record,
      byAnotherCopy: {
        for (final MapEntry(key: id, value: since) in byAnotherCopy.entries)
          if (now.difference(since) < anotherCopyHoldsFor) id: since,
      },
    );
  }

  static ({CourseProgressEvent? record, Map<String, DateTime> byAnotherCopy})
  _storedFor({
    required CourseProgressEvent? synced,
    required CourseProgressEvent? ownLast,
  }) {
    if (synced == null) {
      return (
        record: ownLast,
        byAnotherCopy: ownLast?.keptFromAnotherCopy ?? const {},
      );
    }
    if (ownLast == null) {
      return (record: synced, byAnotherCopy: synced._allSetNow);
    }
    if (ownLast.isSameWrite(synced)) {
      return (record: synced, byAnotherCopy: ownLast.keptFromAnotherCopy);
    }
    // Times are each device's own clock, so this can misjudge which is newer;
    // the dates are taken from [synced] either way.
    if (synced.computedAt.isBefore(ownLast.computedAt)) {
      return (
        record: ownLast._keepingFrom(winning: synced),
        byAnotherCopy: ownLast.keptFromAnotherCopy,
      );
    }
    return (
      record: synced._keepingFrom(winning: synced, filling: ownLast),
      byAnotherCopy: synced._allSetNow,
    );
  }

  /// Every entry, as set when this record was written.
  Map<String, DateTime> get _allSetNow => {
    for (final id in canDos.keys) id: computedAt,
  };

  /// This record with what [winning] and [filling] hold that must not be lost
  /// ([CanDoProgress.keepingFrom]), [winning] over [filling].
  CourseProgressEvent _keepingFrom({
    required CourseProgressEvent winning,
    CourseProgressEvent? filling,
  }) => CourseProgressEvent(
    computedAt: computedAt,
    appVersion: appVersion,
    xpToComplete: xpToComplete,
    keptFromAnotherCopy: keptFromAnotherCopy,
    canDos: {
      for (final MapEntry(key: id, value: entry) in canDos.entries)
        id: [?filling, winning].fold(
          entry,
          (kept, other) => kept.keepingFrom(
            other.canDos[id],
            number: xpToComplete,
            otherNumber: other.xpToComplete,
          ),
        ),
    },
  );

  /// The record that follows [stored], from [canDos] as the app shows them
  /// now with no dates set. Completion dates carry over from [stored]
  /// ([CanDoProgress.datedAfter]).
  ///
  /// A Mission whose entry in [stored] another copy of the app set
  /// ([byAnotherCopy]) keeps that entry when this copy shows less XP, or the
  /// same XP and no field an older version left out, or shows it not
  /// complete: a copy with less of the learner's activity on
  /// its device would otherwise lower it, and two copies would overwrite
  /// each other's figures back and forth (client#9985). An older version's
  /// entry is never kept: it counts only what its own course credits.
  static CourseProgressEvent after({
    required CourseProgressEvent? stored,
    required int xpToComplete,
    required Map<String, CanDoProgress> canDos,
    required DateTime now,
    required String appVersion,
    Map<String, DateTime> byAnotherCopy = const {},
  }) {
    final sameThreshold = stored?.xpToComplete == xpToComplete;
    final kept = <String, DateTime>{};
    final next = <String, CanDoProgress>{};
    for (final MapEntry(key: id, value: canDo) in canDos.entries) {
      final before = stored?.canDos[id];
      if (before != null &&
          before.bestXp != null &&
          sameThreshold &&
          byAnotherCopy.containsKey(id) &&
          (canDo.xp < before.xp ||
              (canDo.xp == before.xp && !canDo.fillsFieldsOf(before))) &&
          (before.completed || !canDo.completed)) {
        kept[id] = byAnotherCopy[id]!;
        next[id] = before.raisedTo(canDo.bestXp ?? 0, number: xpToComplete);
      } else {
        next[id] = canDo.datedAfter(
          before,
          numberBefore: stored?.xpToComplete,
          number: xpToComplete,
          now: now,
        );
      }
    }
    return CourseProgressEvent(
      computedAt: now,
      appVersion: appVersion,
      xpToComplete: xpToComplete,
      canDos: next,
      keptFromAnotherCopy: kept,
    );
  }

  /// Whether any figure differs from [stored]'s, when and by which version
  /// each was written aside — a record that doesn't is not written.
  bool changedSince(CourseProgressEvent? stored) =>
      stored == null ||
      !const DeepCollectionEquality().equals(stored._figures, _figures);

  /// Whether this record lowers a Mission's XP below [stored]'s while the XP
  /// that completes one is unchanged, which the teacher dashboard reports as
  /// a regression (ADMIN-DASH-API-1W).
  bool lowersXpOf(CourseProgressEvent? stored) {
    if (stored == null || stored.xpToComplete != xpToComplete) return false;
    return canDos.entries.any(
      (entry) => entry.value.xp < (stored.canDos[entry.key]?.xp ?? 0),
    );
  }

  /// Whether this record shows a Mission complete that [stored] does not.
  bool completesMoreThan(CourseProgressEvent? stored) => canDos.entries.any(
    (entry) =>
        entry.value.completed &&
        !(stored?.canDos[entry.key]?.completed ?? false),
  );

  /// The Missions whose date is to be replayed from history
  /// ([CanDoProgress.awaitsReplay]).
  List<String> get awaitingReplay => [
    for (final entry in canDos.entries)
      if (entry.value.awaitsReplay) entry.key,
  ];

  /// This record with the replayed [dates] filled in, by Mission id. Only a
  /// missing date is filled; a date already set is never replaced.
  CourseProgressEvent withReplayedDates(Map<String, DateTime> dates) =>
      CourseProgressEvent(
        computedAt: computedAt,
        appVersion: appVersion,
        xpToComplete: xpToComplete,
        keptFromAnotherCopy: keptFromAnotherCopy,
        canDos: {
          for (final entry in canDos.entries)
            entry.key: switch (dates[entry.key]) {
              final at? when entry.value.awaitsReplay =>
                entry.value.withReplayedDate(at),
              _ => entry.value,
            },
        },
      );
}
