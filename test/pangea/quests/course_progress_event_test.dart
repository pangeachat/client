import 'dart:math';

import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/features/quests/can_do_progress.dart';
import 'package:fluffychat/features/quests/course_progress_event.dart';
import 'package:fluffychat/features/quests/quest_progression_resolver.dart';

/// The course progress record the teacher dashboard reads (client#9643):
/// written only when a figure changed, with a completion date that belongs to
/// the number the course asks for and is never guessed.
void main() {
  final t0 = DateTime.utc(2026, 10, 20, 15);
  final t1 = DateTime.utc(2026, 10, 26, 14);
  final t2 = DateTime.utc(2026, 10, 27, 9);

  /// An entry at [xp], which is the learner's best unless [best] says more.
  CanDoProgress canDo(int xp, {bool completed = false, int? best}) =>
      CanDoProgress(
        xp: xp,
        breakdown: MissionXpBreakdown(chat: xp),
        bestXp: best ?? xp,
        completed: completed,
      );

  /// An entry as the versions before the best XP wrote it.
  CanDoProgress olderEntry(
    int xp, {
    DateTime? firstCompletedAt,
    int? completedAtNumber,
  }) => CanDoProgress(
    xp: xp,
    breakdown: MissionXpBreakdown(chat: xp),
    completed: firstCompletedAt != null,
    firstCompletedAt: firstCompletedAt,
    xpToCompleteAtFirstCompletion: completedAtNumber,
  );

  /// The record the writer stores after [stored], or null when it writes
  /// nothing.
  CourseProgressEvent? write(
    CourseProgressEvent? stored,
    Map<String, CanDoProgress> canDos, {
    required DateTime now,
    int xpToComplete = 1000,
    String appVersion = '5.0.14+1',
    Map<String, DateTime> replayed = const {},
  }) {
    final next = CourseProgressEvent.after(
      stored: stored,
      xpToComplete: xpToComplete,
      canDos: canDos,
      now: now,
      appVersion: appVersion,
    ).withReplayedDates(replayed);
    return next.changedSince(stored) ? next : null;
  }

  group('replayed dates', () {
    test('fill a missing date and keep the before-tracking mark', () {
      final first = write(null, {
        'lo1': canDo(1200, completed: true),
      }, now: t1)!;
      expect(first.awaitingReplay, ['lo1']);
      final replayed = write(
        first,
        {'lo1': canDo(1200, completed: true)},
        now: t2,
        replayed: {'lo1': t0},
      )!;
      expect(replayed.canDos['lo1']!.firstCompletedAt, t0);
      expect(replayed.canDos['lo1']!.completedBeforeTracking, isTrue);
      expect(replayed.awaitingReplay, isEmpty);
    });

    test('are written in the first record when the replay runs at once', () {
      final first = write(
        null,
        {'lo1': canDo(1200, completed: true)},
        now: t1,
        replayed: {'lo1': t0},
      )!;
      expect(first.toJson()['can_dos'], {
        'lo1': {
          'xp': 1200,
          'chat': 1200,
          'speaking': 0,
          'goals': 0,
          'practice': 0,
          'best_xp': 1200,
          'completed': true,
          'first_completed_at': '2026-10-20T15:00:00.000Z',
          'completed_before_tracking': true,
        },
      });
    });

    test('are kept by later writes, mark and all', () {
      final first = write(
        null,
        {'lo1': canDo(1200, completed: true)},
        now: t1,
        replayed: {'lo1': t0},
      )!;
      final read = CourseProgressEvent.fromJson(first.toJson())!;
      final later = write(read, {
        'lo1': canDo(1300, completed: true),
      }, now: t2)!;
      expect(later.canDos['lo1']!.firstCompletedAt, t0);
      expect(later.canDos['lo1']!.completedBeforeTracking, isTrue);
      expect(later.awaitingReplay, isEmpty);
    });

    test('never replace a date the app saw', () {
      final first = write(null, {'lo1': canDo(300)}, now: t0)!;
      final done = write(first, {
        'lo1': canDo(1100, completed: true),
      }, now: t1)!;
      expect(
        done.withReplayedDates({'lo1': t0}).canDos['lo1']!.firstCompletedAt,
        t1,
      );
    });

    test('are not asked for a Mission that is not complete now', () {
      final first = write(null, {
        'lo1': canDo(1200, completed: true),
      }, now: t0)!;
      final raised = write(first, {'lo1': canDo(1200)}, now: t1)!;
      expect(raised.awaitingReplay, isEmpty);
    });
  });

  group('completion dates', () {
    test('a Mission complete at the first write gets no date', () {
      final first = write(null, {
        'lo1': canDo(1200, completed: true),
        'lo2': canDo(300),
      }, now: t1)!;
      expect(first.canDos['lo1']!.firstCompletedAt, isNull);
      expect(first.canDos['lo1']!.completedBeforeTracking, isTrue);
      expect(first.canDos['lo2']!.firstCompletedAt, isNull);
      expect(first.canDos['lo2']!.completedBeforeTracking, isFalse);
    });

    test('a Mission seen to become complete is dated then', () {
      final first = write(null, {'lo1': canDo(300)}, now: t0)!;
      final second = write(first, {
        'lo1': canDo(1100, completed: true),
      }, now: t1)!;
      expect(second.canDos['lo1']!.firstCompletedAt, t1);
      expect(second.canDos['lo1']!.completedBeforeTracking, isFalse);
    });

    test('a date is kept when XP falls below the threshold', () {
      final first = write(null, {'lo1': canDo(300)}, now: t0)!;
      final done = write(first, {
        'lo1': canDo(1100, completed: true),
      }, now: t1)!;
      final fell = write(done, {
        'lo1': canDo(900, best: 1100, completed: true),
      }, now: t2)!;
      expect(fell.canDos['lo1']!.firstCompletedAt, t1);
      expect(fell.canDos['lo1']!.completedBeforeTracking, isFalse);
    });

    // client#10086: the course's number decides completion again.
    test('a raised number clears the date; what it was completed at stays', () {
      final first = write(null, {'lo1': canDo(300)}, now: t0)!;
      final done = write(first, {
        'lo1': canDo(1100, completed: true),
      }, now: t1)!;
      expect(done.canDos['lo1']!.xpToCompleteAtFirstCompletion, 1000);
      final read = CourseProgressEvent.fromJson(done.toJson())!;
      final raised = write(
        read,
        {'lo1': canDo(1100)},
        now: t2,
        xpToComplete: 2000,
      )!;
      expect((raised.toJson()['can_dos'] as Map)['lo1'], {
        'xp': 1100,
        'chat': 1100,
        'speaking': 0,
        'goals': 0,
        'practice': 0,
        'best_xp': 1100,
        'completed': false,
        'xp_to_complete_at_first_completion': 1000,
      });

      // Reached again under the app's eyes, it is dated then.
      final t3 = t2.add(const Duration(days: 1));
      final again = write(
        raised,
        {'lo1': canDo(2050, completed: true)},
        now: t3,
        xpToComplete: 2000,
      )!;
      expect(again.canDos['lo1']!.firstCompletedAt, t3);
      expect(again.canDos['lo1']!.xpToCompleteAtFirstCompletion, 1000);
    });

    test('a completion by a changed number is dated from history, not now', () {
      final open = write(null, {'lo1': canDo(700)}, now: t0)!;
      final lowered = write(
        open,
        {'lo1': canDo(700, completed: true)},
        now: t1,
        xpToComplete: 500,
      )!;
      expect(lowered.awaitingReplay, ['lo1']);
      expect(lowered.canDos['lo1']!.xpToCompleteAtFirstCompletion, isNull);

      // Complete at both numbers, but not from the same day.
      final done = write(open, {'lo1': canDo(2100, completed: true)}, now: t1)!;
      final raised = write(
        done,
        {'lo1': canDo(2100, completed: true)},
        now: t2,
        xpToComplete: 2000,
      )!;
      expect(raised.awaitingReplay, ['lo1']);
    });

    test('an older version\'s date is kept for the number it was for', () {
      CourseProgressEvent older(CanDoProgress entry) => CourseProgressEvent(
        computedAt: t1,
        appVersion: '5.1.1+1',
        xpToComplete: 1000,
        canDos: {'lo1': entry},
      );
      final now = {'lo1': canDo(1100, completed: true)};
      final kept = write(
        older(olderEntry(1100, firstCompletedAt: t0, completedAtNumber: 1000)),
        now,
        now: t2,
      )!;
      expect(kept.canDos['lo1']!.firstCompletedAt, t0);

      // First completed at 500, before the course asked for 1,000.
      final moved = write(
        older(olderEntry(1100, firstCompletedAt: t0, completedAtNumber: 500)),
        now,
        now: t2,
      )!;
      expect(moved.awaitingReplay, ['lo1']);
      expect(moved.canDos['lo1']!.xpToCompleteAtFirstCompletion, 500);

      // It counted only its own course's sessions, so the learner may have
      // been there long before this version counts them all.
      final counted = write(older(olderEntry(300)), now, now: t2)!;
      expect(counted.awaitingReplay, ['lo1']);
    });

    test('a Mission complete at the first write, or replayed, has none', () {
      final first = write(null, {
        'lo1': canDo(1200, completed: true),
      }, now: t1)!;
      expect(first.canDos['lo1']!.xpToCompleteAtFirstCompletion, isNull);
      final replayed = first.withReplayedDates({'lo1': t0});
      expect(replayed.canDos['lo1']!.xpToCompleteAtFirstCompletion, isNull);
      expect(
        replayed.toJson()['can_dos'],
        isNot(
          containsPair('lo1', contains('xp_to_complete_at_first_completion')),
        ),
      );
    });

    test('a Mission added to the course already complete gets no date', () {
      final first = write(null, {'lo1': canDo(300)}, now: t0)!;
      final added = write(first, {
        'lo1': canDo(300),
        'lo2': canDo(1500, completed: true),
      }, now: t1)!;
      expect(added.canDos['lo2']!.firstCompletedAt, isNull);
      expect(added.canDos['lo2']!.completedBeforeTracking, isTrue);
    });
  });

  group('when to write', () {
    test('nothing changed: no write, whatever the time or version', () {
      final first = write(null, {'lo1': canDo(300)}, now: t0)!;
      expect(
        write(first, {'lo1': canDo(300)}, now: t1, appVersion: '5.1.0+7'),
        isNull,
      );
    });

    test('a dated completion with nothing new is not rewritten', () {
      final first = write(null, {'lo1': canDo(300)}, now: t0)!;
      final done = write(first, {
        'lo1': canDo(1100, completed: true),
      }, now: t1)!;
      expect(
        write(done, {'lo1': canDo(1100, completed: true)}, now: t2),
        isNull,
      );
    });

    test('a new threshold is a change', () {
      final first = write(null, {'lo1': canDo(300)}, now: t0)!;
      expect(
        write(first, {'lo1': canDo(300)}, now: t1, xpToComplete: 500),
        isNotNull,
      );
    });

    test('a Mission the course no longer carries is a change', () {
      final first = write(null, {'lo1': canDo(300), 'lo2': canDo(0)}, now: t0)!;
      final next = write(first, {'lo1': canDo(300)}, now: t1)!;
      expect(next.canDos.keys, ['lo1']);
    });
  });

  group('lowering a Mission\'s XP', () {
    CourseProgressEvent record(
      Map<String, int> xp, {
      int xpToComplete = 1000,
    }) => write(
      null,
      {for (final entry in xp.entries) entry.key: canDo(entry.value)},
      now: t0,
      xpToComplete: xpToComplete,
    )!;

    test('a lower XP at the same threshold lowers it', () {
      final stored = record({'lo1': 391, 'lo2': 50});
      expect(record({'lo1': 91, 'lo2': 50}).lowersXpOf(stored), isTrue);
    });

    test('the same or more XP, or a Mission added or dropped, does not', () {
      final stored = record({'lo1': 391});
      expect(record({'lo1': 391}).lowersXpOf(stored), isFalse);
      expect(record({'lo1': 480}).lowersXpOf(stored), isFalse);
      expect(record({'lo1': 391, 'lo2': 0}).lowersXpOf(stored), isFalse);
      expect(record({'lo2': 0}).lowersXpOf(stored), isFalse);
    });

    test('nothing stored, or a new threshold, is not a regression', () {
      expect(record({'lo1': 91}).lowersXpOf(null), isFalse);
      expect(
        record({'lo1': 91}, xpToComplete: 500).lowersXpOf(record({'lo1': 391})),
        isFalse,
      );
    });
  });

  group('two copies of the app at once (client#9985)', () {
    test('a copy with less activity keeps a completed Can-Do complete', () {
      // The phone completes it; a web copy with far less of the learner's
      // activity on its device checks later.
      final phone = _Copy('5.0.20+26111101');
      final room = _Room();
      room.write(phone.check(room.record, {'lo1': 900}, now: t0));
      room.write(phone.check(room.record, {'lo1': 1001}, now: t1));
      final web = _Copy('5.0.20+111523');
      room.write(
        web.check(room.record, {
          'lo1': 303,
        }, now: t1.add(const Duration(minutes: 30))),
      );
      expect(room.record!.canDos['lo1']!.xp, 1001);
      expect(room.writes, 2);
      // Days later its lower XP is written, but the Can-Do stays complete.
      room.write(web.check(room.record, {'lo1': 303}, now: t2));
      final kept = room.record!.canDos['lo1']!;
      expect(kept.completed, isTrue);
      expect(kept.firstCompletedAt, t1);
      expect(kept.xp, 303);
    });

    test('a copy whose own older write looks newer keeps it complete', () {
      // The web copy wrote first, by a clock running ahead, so its own
      // write looks newer than the phone's completion.
      final phone = _Copy('5.0.20+26111101');
      final web = _Copy('5.0.20+111523');
      final room = _Room();
      final ahead = t2.add(const Duration(days: 1));
      room.write(web.check(room.record, {'lo1': 300}, now: ahead));
      room.write(phone.check(room.record, {'lo1': 1001}, now: t1));
      room.write(web.check(room.record, {'lo1': 303}, now: ahead));
      final kept = room.record!.canDos['lo1']!;
      expect(kept.completed, isTrue);
      expect(kept.firstCompletedAt, t1);
    });

    for (final secondEarlier in [false, true]) {
      test('two copies dating one completion keep the stored date'
          '${secondEarlier ? ', its time earlier' : ''}', () {
        final a = _Copy('5.0.20+1');
        final b = _Copy('5.0.20+2');
        final room = _Room();
        room.write(a.check(room.record, {'lo1': 900}, now: t0));
        final at = t1;
        final bt = secondEarlier
            ? t1.subtract(const Duration(milliseconds: 20))
            : t1.add(const Duration(milliseconds: 1400));
        // Both check before either write syncs back.
        final before = room.record;
        final fromA = a.check(before, {'lo1': 1001}, now: at);
        final fromB = b.check(before, {'lo1': 1001}, now: bt);
        room.write(fromA);
        room.write(fromB);
        expect(room.record!.canDos['lo1']!.firstCompletedAt, bt);
        final later = t2;
        room.write(a.check(room.record, {'lo1': 1001}, now: later));
        room.write(b.check(room.record, {'lo1': 1001}, now: later));
        expect(room.record!.canDos['lo1']!.firstCompletedAt, bt);
        expect(room.writes, 3);
      });
    }

    test('two copies with different XP stop overwriting each other', () {
      final a = _Copy('5.0.20+1');
      final b = _Copy('5.0.20+2');
      final room = _Room();
      room.write(b.check(room.record, {'lo1': 1021, 'lo2': 40}, now: t1));
      var now = t1;
      for (var i = 0; i < 6; i++) {
        now = now.add(const Duration(minutes: 8));
        room.write(a.check(room.record, {'lo1': 1120, 'lo2': 10}, now: now));
        room.write(b.check(room.record, {'lo1': 1021, 'lo2': 40}, now: now));
      }
      expect(room.writes, 2);
      expect(room.record!.canDos['lo1']!.xp, 1120);
      expect(room.record!.canDos['lo2']!.xp, 40);
      // New XP on either copy is still written.
      room.write(b.check(room.record, {'lo1': 1200, 'lo2': 40}, now: t2));
      expect(room.record!.canDos['lo1']!.xp, 1200);
    });

    test('an older version\'s entry gains the fields it lacked', () {
      // A 5.0.20 entry has no skills or practice by use; a copy of the new
      // version at the same XP writes them.
      final old = CourseProgressEvent(
        computedAt: t0,
        appVersion: '5.0.20+1',
        xpToComplete: 1000,
        canDos: {'lo1': canDo(400)},
      );
      final next = CourseProgressEvent.after(
        stored: old,
        byAnotherCopy: {'lo1': t0},
        xpToComplete: 1000,
        canDos: {
          'lo1': CanDoProgress(
            xp: 400,
            breakdown: MissionXpBreakdown(chat: 400),
            completed: false,
            skills: const {'writing': 400},
            practiceByUse: const {},
          ),
        },
        now: t1,
        appVersion: '5.1.1+1',
      );
      expect(next.changedSince(old), isTrue);
      expect(next.canDos['lo1']!.skills, {'writing': 400});
      expect(next.keptFromAnotherCopy, isEmpty);
    });

    test('an entry without the speaking split gains it at the same XP', () {
      // An entry written before the speaking split existed has speaking XP
      // and no split; a copy of the new version at the same XP writes it.
      CanDoProgress spoken({Map<String, int>? speakingByUse}) => CanDoProgress(
        xp: 400,
        breakdown: MissionXpBreakdown(speaking: 400),
        completed: false,
        skills: const {'speaking': 400},
        practiceByUse: const {},
        speakingByUse: speakingByUse,
      );
      final old = CourseProgressEvent(
        computedAt: t0,
        appVersion: '5.1.1+1',
        xpToComplete: 1000,
        canDos: {'lo1': spoken()},
      );
      final next = CourseProgressEvent.after(
        stored: old,
        byAnotherCopy: {'lo1': t0},
        xpToComplete: 1000,
        canDos: {
          'lo1': spoken(speakingByUse: const {'pvc': 400}),
        },
        now: t1,
        appVersion: '5.1.2+1',
      );
      expect(next.canDos['lo1']!.speakingByUse, {'pvc': 400});
      expect(next.keptFromAnotherCopy, isEmpty);
    });

    test('a kept entry awaiting a replay is dated by it', () {
      final room = _Room();
      room.write(_Copy('5.0.20+1').check(room.record, {'lo1': 1200}, now: t1));
      expect(room.record!.awaitingReplay, ['lo1']);
      final (record: stored, :byAnotherCopy) = CourseProgressEvent.storedFor(
        synced: room.record,
        ownLast: null,
        now: t1.add(const Duration(minutes: 5)),
      );
      final next = CourseProgressEvent.after(
        stored: stored,
        byAnotherCopy: byAnotherCopy,
        xpToComplete: 1000,
        canDos: {'lo1': canDo(900, best: 1200, completed: true)},
        now: t1.add(const Duration(minutes: 5)),
        appVersion: '5.0.20+2',
      ).withReplayedDates({'lo1': t0});
      expect(next.keptFromAnotherCopy, {'lo1': t1});
      expect(next.canDos['lo1']!.xp, 1200);
      expect(next.canDos['lo1']!.firstCompletedAt, t0);
      expect(next.canDos['lo1']!.completedBeforeTracking, isTrue);
    });

    test('a copy still lowers its own record', () {
      final a = _Copy('5.0.20+1');
      final room = _Room();
      room.write(a.check(room.record, {'lo1': 400}, now: t0));
      room.write(a.check(room.record, {'lo1': 300}, now: t1));
      expect(room.record!.canDos['lo1']!.xp, 300);
    });

    test('a restarted copy keeps a higher record for an hour', () {
      final room = _Room();
      room.write(_Copy('5.0.20+1').check(room.record, {'lo1': 400}, now: t0));
      final restarted = _Copy('5.0.20+1');
      room.write(
        restarted.check(room.record, {
          'lo1': 300,
        }, now: t0.add(const Duration(minutes: 59))),
      );
      expect(room.record!.canDos['lo1']!.xp, 400);
      room.write(
        restarted.check(room.record, {
          'lo1': 300,
        }, now: t0.add(CourseProgressEvent.anotherCopyHoldsFor)),
      );
      expect(room.record!.canDos['lo1']!.xp, 300);
    });

    test('this copy\'s own writes do not extend the hour', () {
      final room = _Room();
      room.write(
        _Copy('5.0.20+1').check(room.record, {'lo1': 400, 'lo2': 0}, now: t0),
      );
      // A restarted copy shows lo1 lower and earns on lo2 every 10 minutes.
      final restarted = _Copy('5.0.20+1');
      for (var minutes = 10; minutes <= 50; minutes += 10) {
        room.write(
          restarted.check(room.record, {
            'lo1': 250,
            'lo2': minutes,
          }, now: t0.add(Duration(minutes: minutes))),
        );
      }
      expect(room.record!.canDos['lo1']!.xp, 400);
      room.write(
        restarted.check(room.record, {
          'lo1': 250,
          'lo2': 60,
        }, now: t0.add(const Duration(minutes: 60))),
      );
      expect(room.record!.canDos['lo1']!.xp, 250);
      expect(room.record!.canDos['lo2']!.xp, 60);
    });

    test('two copies open at once swap figures at most once an hour', () {
      final a = _Copy('5.0.20+1');
      final b = _Copy('5.0.20+2');
      final room = _Room();
      room.write(a.check(room.record, {'lo1': 1120}, now: t1));
      // Both copies check every 8 minutes for three hours.
      for (var minutes = 8; minutes <= 180; minutes += 8) {
        final now = t1.add(Duration(minutes: minutes));
        room.write(b.check(room.record, {'lo1': 1021}, now: now));
        room.write(a.check(room.record, {'lo1': 1120}, now: now));
      }
      // The first write, then a lower and a higher one each hour at most.
      expect(room.writes, lessThanOrEqualTo(1 + 2 * 3));
      expect(room.record!.canDos['lo1']!.xp, 1120);
    });

    test('a new threshold is written from this copy\'s figures', () {
      final room = _Room();
      room.write(_Copy('5.0.20+1').check(room.record, {'lo1': 400}, now: t0));
      room.write(
        _Copy(
          '5.0.20+2',
        ).check(room.record, {'lo1': 300}, now: t1, xpToComplete: 500),
      );
      expect(room.record!.canDos['lo1']!.xp, 300);
    });
  });

  group('stored as JSON', () {
    test('uses the dashboard\'s names', () {
      final record = write(null, {
        'lo1': CanDoProgress(
          xp: 1240,
          breakdown: const MissionXpBreakdown(
            chat: 610,
            speaking: 120,
            goals: 300,
            practice: 210,
          ),
          bestXp: 1300,
          elsewhereXp: 80,
          completed: true,
        ),
      }, now: t1)!;
      expect(record.toJson(), {
        'computed_at': '2026-10-26T14:00:00.000Z',
        'app_version': '5.0.14+1',
        'xp_to_complete': 1000,
        'can_dos': {
          'lo1': {
            'xp': 1240,
            'chat': 610,
            'speaking': 120,
            'goals': 300,
            'practice': 210,
            'best_xp': 1300,
            'elsewhere_xp': 80,
            'completed': true,
            'completed_before_tracking': true,
          },
        },
      });
    });

    test('reads back what it wrote', () {
      final first = write(null, {'lo1': canDo(300)}, now: t0)!;
      final done = write(first, {
        'lo1': canDo(1100, completed: true),
      }, now: t1)!;
      final read = CourseProgressEvent.fromJson(done.toJson())!;
      expect(read.canDos['lo1']!.firstCompletedAt, t1);
      expect(
        write(read, {'lo1': canDo(1100, completed: true)}, now: t2),
        isNull,
      );
    });

    test('skills read back as written; an old entry has none', () {
      const skills = {
        'writing': 40,
        'speaking': 30,
        'listening': 20,
        'reading': 10,
      };
      CanDoProgress entry(Map<String, int>? skills) => CanDoProgress(
        xp: 100,
        breakdown: const MissionXpBreakdown(chat: 100),
        completed: false,
        skills: skills,
      );
      final record = write(null, {'lo1': entry(skills)}, now: t0)!;
      final read = CourseProgressEvent.fromJson(record.toJson())!;
      expect(read.canDos['lo1']!.skills, skills);
      expect(write(read, {'lo1': entry(skills)}, now: t1), isNull);
      expect(
        write(read, {
          'lo1': entry({...skills, 'writing': 30, 'reading': 20}),
        }, now: t1),
        isNotNull,
      );

      final old = write(null, {'lo1': canDo(300)}, now: t0)!;
      expect(
        CourseProgressEvent.fromJson(old.toJson())!.canDos['lo1']!.skills,
        isNull,
      );
    });

    test('practice by use reads back as written; an old entry has none', () {
      const byUse = {'corLM': 30, 'incLM': -2, 'corRA': 20};
      CanDoProgress entry(Map<String, int>? byUse) => CanDoProgress(
        xp: 48,
        breakdown: const MissionXpBreakdown(practice: 48),
        completed: false,
        practiceByUse: byUse,
      );
      final record = write(null, {'lo1': entry(byUse)}, now: t0)!;
      expect(record.toJson()['can_dos'], {
        'lo1': containsPair('practice_by_use', byUse),
      });
      final read = CourseProgressEvent.fromJson(record.toJson())!;
      expect(read.canDos['lo1']!.practiceByUse, byUse);
      expect(write(read, {'lo1': entry(byUse)}, now: t1), isNull);
      expect(
        write(read, {
          'lo1': entry({...byUse, 'corLM': 20, 'corGC': 10}),
        }, now: t1),
        isNotNull,
      );

      final old = write(null, {'lo1': canDo(300)}, now: t0)!;
      expect(
        (old.toJson()['can_dos'] as Map)['lo1'],
        isNot(contains('practice_by_use')),
      );
      expect(
        CourseProgressEvent.fromJson(
          old.toJson(),
        )!.canDos['lo1']!.practiceByUse,
        isNull,
      );
    });

    test('speaking by use reads back as written; an old entry has none', () {
      final read = CanDoProgress.fromJson({
        'xp': 32,
        'speaking': 32,
        'completed': false,
        'speaking_by_use': {'pvm': 20, 'pvc': 12},
      })!;
      expect(read.speakingByUse, {'pvm': 20, 'pvc': 12});
      expect(read.toJson()['speaking_by_use'], {'pvm': 20, 'pvc': 12});
      final old = CanDoProgress.fromJson({
        'xp': 32,
        'speaking': 32,
        'completed': false,
      })!;
      expect(old.breakdown.speaking, 32);
      expect(old.speakingByUse, isNull);
      expect(old.toJson(), isNot(contains('speaking_by_use')));
    });

    test('practice by use keeps only whole figures by name', () {
      final read = CanDoProgress.fromJson({
        'xp': 10,
        'practice': 10,
        'completed': false,
        'practice_by_use': {'corLM': 10, 'corGC': 'x', 'incLM': 1.0},
      })!;
      expect(read.practiceByUse, {'corLM': 10, 'incLM': 1});
      expect(
        CanDoProgress.fromJson({
          'xp': 10,
          'completed': false,
          'practice_by_use': 'nope',
        })!.practiceByUse,
        isNull,
      );
    });

    test('a completion date carries the practice by use along', () {
      const byUse = {'corLM': 30};
      final first = write(null, {
        'lo1': const CanDoProgress(
          xp: 30,
          breakdown: MissionXpBreakdown(practice: 30),
          bestXp: 30,
          completed: false,
          practiceByUse: byUse,
        ),
      }, now: t0)!;
      final done = write(first, {
        'lo1': const CanDoProgress(
          xp: 1030,
          breakdown: MissionXpBreakdown(chat: 1000, practice: 30),
          bestXp: 1030,
          completed: true,
          practiceByUse: byUse,
        ),
      }, now: t1)!;
      expect(done.canDos['lo1']!.firstCompletedAt, t1);
      expect(done.canDos['lo1']!.practiceByUse, byUse);
    });

    test('a record that is not one reads as none', () {
      expect(CourseProgressEvent.fromJson({'can_dos': 'nope'}), isNull);
      expect(CourseProgressEvent.fromJson({}), isNull);
    });

    test('an entry that is not one is left out', () {
      final read = CourseProgressEvent.fromJson({
        'computed_at': '2026-10-26T14:00:00.000Z',
        'app_version': '5.0.14+1',
        'xp_to_complete': 1000,
        'can_dos': {
          'lo1': {'xp': 10, 'chat': 10, 'completed': false},
          'lo2': 'nope',
        },
      })!;
      expect(read.canDos.keys, ['lo1']);
      expect(read.canDos['lo1']!.xp, 10);
    });
  });
}

/// One copy of the app, writing the way [CourseProgressWriter] does: a Mission
/// is complete once the best XP this copy or the room's record has for it
/// reaches the threshold.
class _Copy {
  final String appVersion;
  CourseProgressEvent? _written;

  _Copy(this.appVersion);

  /// What this copy writes after [synced], the room's record, or null.
  CourseProgressEvent? check(
    CourseProgressEvent? synced,
    Map<String, int> xp, {
    required DateTime now,
    int xpToComplete = 1000,
  }) {
    final (record: stored, :byAnotherCopy) = CourseProgressEvent.storedFor(
      synced: synced,
      ownLast: _written,
      now: now,
    );
    CanDoProgress entryOf(String id, int xp) {
      final best = [
        xp,
        for (final record in [synced, _written])
          record?.canDos[id]?.bestXp ?? 0,
      ].reduce(max);
      return CanDoProgress(
        xp: xp,
        breakdown: MissionXpBreakdown(chat: xp),
        bestXp: best,
        completed: best >= xpToComplete,
      );
    }

    final next = CourseProgressEvent.after(
      stored: stored,
      byAnotherCopy: byAnotherCopy,
      xpToComplete: xpToComplete,
      canDos: {
        for (final MapEntry(:key, :value) in xp.entries)
          key: entryOf(key, value),
      },
      now: now,
      appVersion: appVersion,
    );
    if (!next.changedSince(stored)) return null;
    return _written = next;
  }
}

/// The analytics room's record, as read back from its JSON.
class _Room {
  CourseProgressEvent? record;
  int writes = 0;

  void write(CourseProgressEvent? next) {
    if (next == null) return;
    writes++;
    record = CourseProgressEvent.fromJson(next.toJson());
  }
}
