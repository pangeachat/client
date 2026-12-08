import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/features/quests/can_do_progress.dart';
import 'package:fluffychat/features/quests/course_progress_event.dart';
import 'package:fluffychat/features/quests/quest_progression_resolver.dart';

/// The course progress record the teacher dashboard reads (client#9643):
/// written only when a figure changed, with a completion date that is never
/// cleared or moved and never guessed.
void main() {
  final t0 = DateTime.utc(2026, 10, 20, 15);
  final t1 = DateTime.utc(2026, 10, 26, 14);
  final t2 = DateTime.utc(2026, 10, 27, 9);

  CanDoProgress canDo(int xp, {bool completed = false}) => CanDoProgress(
    xp: xp,
    breakdown: MissionXpBreakdown(chat: xp),
    completed: completed,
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
      final raised = write(done, {'lo1': canDo(1100)}, now: t2)!;
      expect(raised.canDos['lo1']!.completed, isFalse);
      expect(raised.canDos['lo1']!.firstCompletedAt, t1);
      final again = write(raised, {
        'lo1': canDo(1600, completed: true),
      }, now: t2.add(const Duration(days: 1)))!;
      expect(again.canDos['lo1']!.firstCompletedAt, t1);
    });

    test('a Mission marked complete before tracking stays undated', () {
      final first = write(null, {
        'lo1': canDo(1200, completed: true),
      }, now: t0)!;
      final raised = write(first, {'lo1': canDo(1200)}, now: t1)!;
      final again = write(raised, {
        'lo1': canDo(2000, completed: true),
      }, now: t2)!;
      expect(again.canDos['lo1']!.firstCompletedAt, isNull);
      expect(again.canDos['lo1']!.completedBeforeTracking, isTrue);
    });

    test('a Mission seen to become complete keeps the threshold it met', () {
      final first = write(
        null,
        {'lo1': canDo(300)},
        now: t0,
        xpToComplete: 500,
      )!;
      final done = write(
        first,
        {'lo1': canDo(600, completed: true)},
        now: t1,
        xpToComplete: 500,
      )!;
      expect(done.canDos['lo1']!.xpToCompleteAtFirstCompletion, 500);
      expect(
        done.toJson()['can_dos'],
        containsPair(
          'lo1',
          containsPair('xp_to_complete_at_first_completion', 500),
        ),
      );
      final read = CourseProgressEvent.fromJson(done.toJson())!;
      final raised = write(
        read,
        {'lo1': canDo(600, completed: true)},
        now: t2,
        xpToComplete: 1500,
      )!;
      expect(raised.canDos['lo1']!.xpToCompleteAtFirstCompletion, 500);
      expect(raised.canDos['lo1']!.firstCompletedAt, t1);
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
            'completed': true,
            'first_completed_at': null,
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
          completed: false,
          practiceByUse: byUse,
        ),
      }, now: t0)!;
      final done = write(first, {
        'lo1': const CanDoProgress(
          xp: 1030,
          breakdown: MissionXpBreakdown(chat: 1000, practice: 30),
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
