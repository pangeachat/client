import 'package:flutter_test/flutter_test.dart';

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

  CanDoTotals totalOf(int xp, {int xpToComplete = 1000}) => CanDoTotals.of(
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

  test('a Can-Do\'s stars in a course: the learner\'s own on it, out of those '
      'the course asks for', () {
    (int, int) starsAt(int xp, int threshold, {int best = 0, int kept = 0}) {
      final progress = MissionProgress(
        breakdown: MissionXpBreakdown(chat: xp),
        threshold: threshold,
        recordedBest: best,
        recordedStars: kept,
      );
      return (progress.starsEarned, progress.starsAsked);
    }

    expect(starsAt(21, 1000), (0, 1));
    expect(starsAt(999, 1000), (0, 1));
    expect(starsAt(1000, 1000), (1, 1));
    expect(starsAt(21, 4000), (0, 4));
    expect(starsAt(3999, 4000), (3, 4));
    // Not capped at what the course asks, and kept when the XP drops.
    expect(starsAt(2655, 1000), (2, 1));
    expect(starsAt(200, 3000, best: 2100), (2, 3));
    // One on the record from completing an older course stays when the course
    // asks for more.
    expect(starsAt(500, 1000, kept: 1), (1, 1));
    // An older course can ask for part of a star, which counts as one asked.
    // A star is still 1,000 XP, so finishing it earns no more than that.
    expect(starsAt(300, 300), (0, 1));
    expect(starsAt(1500, 1500), (1, 2));
  });
}
