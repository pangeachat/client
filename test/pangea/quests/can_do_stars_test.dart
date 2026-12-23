import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/features/quests/can_do_merges.dart';
import 'package:fluffychat/features/quests/can_do_progress.dart';
import 'package:fluffychat/features/quests/can_do_stars.dart';
import 'package:fluffychat/features/quests/can_do_totals.dart';
import 'package:fluffychat/features/quests/course_progress_event.dart';
import 'package:fluffychat/features/quests/lo_progression.dart';
import 'package:fluffychat/features/quests/quest_progression_resolver.dart';
import 'package:fluffychat/features/quests/session_xp.dart';

/// The learner's own record of their best XP and stars (#10087): what it
/// starts from, and that neither number ever goes down.
void main() {
  const canDo = 'lo-1';

  CanDoTotals totalOf(
    int xp, {
    int xpToComplete = 1000,
    CanDoMerges merges = CanDoMerges.none,
  }) => CanDoTotals.of(
    merges: merges,
    sessions: const [
      SessionXp(
        activityId: 'a1',
        roomId: '!s',
        goalXp: 0,
        goalsAt: null,
        hasSavedCanDo: true,
        savedCanDoId: canDo,
      ),
    ],
    courses: [
      CourseLoOutline(
        courseId: '!course',
        orderedLoIds: const [canDo],
        activityIdsByLo: const {
          canDo: {'a1'},
        },
        xpToComplete: xpToComplete,
      ),
    ],
    chatXpByRoom: {'!s': xp},
  );

  CourseProgressEvent record({
    required int xp,
    int xpToComplete = 1000,
    bool completed = false,
    int? completedAt,
    int? bestXp,
  }) => CourseProgressEvent(
    computedAt: DateTime.utc(2026, 12),
    appVersion: '1',
    xpToComplete: xpToComplete,
    canDos: {
      canDo: CanDoProgress(
        xp: xp,
        breakdown: MissionXpBreakdown(chat: xp),
        completed: completed,
        xpToCompleteAtFirstCompletion: completedAt,
        bestXp: bestXp,
      ),
    },
  );

  (int, int) best(
    int total, {
    CanDoStars? stored,
    List<CourseProgressEvent> records = const [],
    int xpToComplete = 1000,
  }) {
    final stars = CanDoStars.current(
      stored: stored,
      totals: totalOf(total, xpToComplete: xpToComplete),
      courseRecords: records,
    );
    return (stars.bestXpOf(canDo), stars.starsOf(canDo));
  }

  CanDoStars holding(int bestXp, int stars) =>
      CanDoStars({canDo: CanDoBest(bestXp: bestXp, stars: stars)});

  test('one star for every 1,000 XP, whatever a course asks for', () {
    expect(best(999, stored: holding(1, 0)), (999, 0));
    expect(best(2300, stored: holding(1, 0)), (2300, 2));
    expect(best(700, stored: holding(1, 0), xpToComplete: 500), (700, 0));
  });

  test('XP that falls takes no star and no best away', () {
    expect(best(50, stored: holding(2300, 2)), (2300, 2));
  });

  group('the first write', () {
    test('starts from the most any course posted', () {
      expect(best(100, records: [record(xp: 900), record(xp: 400)]), (900, 0));
      expect(best(100, records: [record(xp: 900, bestXp: 1200)]), (1200, 1));
    });

    test('starts from the number a Can-Do was completed at', () {
      // Completed at 1,500; its XP has fallen since, and the number has risen.
      expect(
        best(
          100,
          records: [
            record(
              xp: 100,
              completed: true,
              completedAt: 1500,
              xpToComplete: 3000,
            ),
          ],
          xpToComplete: 3000,
        ),
        (1500, 1),
      );
      // Completed before the record kept that number.
      expect(best(100, records: [record(xp: 100, completed: true)]), (1000, 1));
    });

    test('gives a Can-Do already completed at a lower number its star', () {
      expect(best(600, xpToComplete: 500), (600, 1));
      expect(
        best(
          100,
          records: [record(xp: 100, xpToComplete: 500, completed: true)],
        ),
        (500, 1),
      );
    });
  });

  test('once the record began, only 1,000 XP gives a star', () {
    // Another Can-Do is stored, so this one was not complete that day.
    final begun = CanDoStars(const {'lo-2': CanDoBest(bestXp: 40, stars: 0)});
    expect(best(600, stored: begun, xpToComplete: 500), (600, 0));
  });

  test('Can-Dos merged into one read as one, at the highest of each '
      'number', () {
    const saved = {
      canDo: CanDoBest(bestXp: 1200, stars: 1),
      'lo-old': CanDoBest(bestXp: 900, stars: 2),
      'lo-other': CanDoBest(bestXp: 40, stars: 0),
    };
    const merges = CanDoMerges({canDo: 'lo-new', 'lo-old': 'lo-new'});
    CanDoStars after(int xp) => CanDoStars.current(
      stored: CanDoStars(saved),
      totals: totalOf(xp, merges: merges),
      courseRecords: const [],
    );

    final stars = after(0);
    for (final id in [canDo, 'lo-old', 'lo-new']) {
      expect((stars.bestXpOf(id), stars.starsOf(id)), (1200, 2), reason: id);
    }
    expect(stars.total, 2);
    // Nothing has risen, so there is nothing to write.
    expect(stars.isAbove(CanDoStars(saved, merges: merges)), isFalse);

    // What was saved stays, so a run that can't look the merges up reads each
    // Can-Do no lower than before.
    final written = CanDoStars.fromJson(after(3100).toJson())!;
    expect((written.bestXpOf('lo-new'), written.starsOf('lo-new')), (3100, 3));
    expect(written.bestXpOf(canDo), 1200);
    expect(written.starsOf('lo-old'), 2);
  });

  test('two copies merge to the higher of each number', () {
    final merged = holding(2300, 2).mergedWith(holding(1500, 3));
    expect((merged.bestXpOf(canDo), merged.starsOf(canDo)), (2300, 3));
    expect(merged.isAbove(holding(2300, 2)), isTrue);
    expect(merged.isAbove(merged), isFalse);
    expect(holding(1500, 1).isAbove(null), isTrue);
  });

  test('the record reads back as written, and a broken one as none', () {
    final json = holding(2300, 2).toJson();
    expect(json, {
      'can_dos': {
        canDo: {'best_xp': 2300, 'stars': 2},
      },
    });
    final read = CanDoStars.fromJson(json)!;
    expect((read.bestXpOf(canDo), read.starsOf(canDo)), (2300, 2));
    expect(CanDoStars.fromJson(const {'can_dos': 'x'}), isNull);
  });

  test('a course\'s number decides completion again, by the best ever had', () {
    MissionProgress at(int number) => MissionProgress(
      breakdown: const MissionXpBreakdown(chat: 200),
      threshold: number,
      recordedBest: 1400,
    );
    expect((at(1000).satisfied, at(1000).fraction), (true, 1.0));
    expect((at(2000).satisfied, at(2000).fraction), (false, 0.1));
  });
}
