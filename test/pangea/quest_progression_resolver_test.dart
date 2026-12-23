import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/features/quests/lo_progression.dart';
import 'package:fluffychat/features/quests/quest_progression_resolver.dart';
import 'quests/can_do_totals_fixture.dart';

void main() {
  CourseLoOutline outline(
    List<String> seq,
    Map<String, Set<String>> acts, {
    String courseId = 'c1',
    // The scenarios are sized to a 300 XP threshold; the shipped default
    // (the Standard preset) is not what they test.
    int xpToComplete = 300,
    Map<String, DateTime> dueAtByLo = const {},
  }) => CourseLoOutline(
    courseId: courseId,
    orderedLoIds: seq,
    activityIdsByLo: acts,
    xpToComplete: xpToComplete,
    dueAtByLo: dueAtByLo,
  );

  /// Rollups are per course (#7771); these single-course cases read 'c1'.
  Map<String, MissionProgress> rollupOf(
    ProgressionResolution r, [
    String courseId = 'c1',
  ]) => r.forCourse(courseId)!.rollup;

  group('resolveProgression — rollup', () {
    test("sums a Mission's XP across its activities", () {
      final r = resolveFor(
        outlines: [
          outline(
            ['m1'],
            {
              'm1': {'a', 'b'},
            },
          ),
        ],
        xpByActivity: {'a': 120, 'b': 150},
      );
      expect(rollupOf(r)['m1']!.xp, 270);
      expect(rollupOf(r)['m1']!.threshold, 300);
      expect(rollupOf(r)['m1']!.satisfied, isFalse);
    });

    test('an activity serving two Missions counts toward each', () {
      final r = resolveFor(
        outlines: [
          outline(
            ['m1', 'm2'],
            {
              'm1': {'a'},
              'm2': {'a'},
            },
          ),
        ],
        xpByActivity: {'a': 50},
      );
      expect(rollupOf(r)['m1']!.xp, 50);
      expect(rollupOf(r)['m2']!.xp, 50);
    });

    test('an activity shared by two quests is never double-counted', () {
      final r = resolveFor(
        outlines: [
          outline(
            ['m1'],
            {
              'm1': {'a'},
            },
            courseId: 'c1',
          ),
          outline(
            ['m1'],
            {
              'm1': {'a'},
            },
            courseId: 'c2',
          ),
        ],
        xpByActivity: {'a': 60},
      );
      // Each course counts the shared activity once, in its own rollup — 60,
      // never 120. Per-course resolution gets this without a union (#7771).
      expect(rollupOf(r, 'c1')['m1']!.xp, 60);
      expect(rollupOf(r, 'c2')['m1']!.xp, 60);
    });

    test('the threshold is the outline\'s, with surplus XP shown raw', () {
      final r = resolveFor(
        outlines: [
          outline(
            ['m1'],
            {
              'm1': {'a'},
            },
            xpToComplete: 200,
          ),
        ],
        xpByActivity: {'a': 340},
      );
      expect(rollupOf(r)['m1']!.threshold, 200);
      expect(rollupOf(r)['m1']!.xp, 340);
      expect(rollupOf(r)['m1']!.satisfied, isTrue);
      expect(rollupOf(r)['m1']!.fraction, 1.0);
    });
  });

  group('resolveProgression — anchor', () {
    test('the first below-threshold Mission is the anchor', () {
      final r = resolveFor(
        outlines: [
          outline(
            ['m1', 'm2', 'm3'],
            {
              'm1': {'a'},
              'm2': {'b'},
              'm3': {'c'},
            },
          ),
        ],
        xpByActivity: {'a': 300}, // m1 satisfied -> m2 is next
      );
      expect(r.quests.single.anchorMissionId, 'm2');
      expect(r.quests.single.anchorProgress?.xp, 0);
      expect(r.quests.single.anchorProgress?.threshold, 300);
    });

    test('a fully satisfied quest has no anchor — nothing is Up next', () {
      // #8997: the anchor used to fall back to the weakest Mission, so a
      // learner who had completed every Mission still saw "Up next" on work
      // done.
      final r = resolveFor(
        outlines: [
          outline(
            ['m1', 'm2', 'm3'],
            {
              'm1': {'a'},
              'm2': {'b'},
              'm3': {'c'},
            },
          ),
        ],
        xpByActivity: {'a': 450, 'b': 300, 'c': 300}, // all >= 300
      );
      expect(r.quests.single.anchorMissionId, isNull);
      expect(r.quests.single.anchorProgress, isNull);
    });

    test('an empty sequence yields no quest entry', () {
      final r = resolveFor(outlines: [outline([], {})], xpByActivity: {});
      expect(r.quests, isEmpty);
    });
  });

  group('missionGradient', () {
    final r = resolveFor(
      outlines: [
        outline(
          ['m1', 'm2', 'm3', 'm4', 'm5'],
          {
            'm1': {'a1'},
            'm2': {'a2'},
            'm3': {'a3'},
            'm4': {'a4'},
            'm5': {'a5'},
          },
        ),
      ],
      xpByActivity: {}, // nothing satisfied -> anchor = m1
    );

    test('peaks at the anchor and decays linearly to zero', () {
      expect(r.missionGradient(['m1']), closeTo(1.0, 1e-9)); // anchor
      expect(r.missionGradient(['m2']), closeTo(1 - 1 / 3, 1e-9));
      expect(r.missionGradient(['m3']), closeTo(1 - 2 / 3, 1e-9));
      expect(r.missionGradient(['m4']), 0); // 3 Missions past the anchor
      expect(r.missionGradient(['m5']), 0);
    });

    test('a satisfied Mission contributes ~0', () {
      final r2 = resolveFor(
        outlines: [
          outline(
            ['m1', 'm2'],
            {
              'm1': {'a1'},
              'm2': {'a2'},
            },
          ),
        ],
        xpByActivity: {'a1': 300}, // m1 satisfied -> anchor = m2
      );
      expect(r2.missionGradient(['m1']), 0); // satisfied
      expect(r2.missionGradient(['m2']), closeTo(1.0, 1e-9)); // anchor
    });

    test('contributions sum across quests and saturate at the ceiling', () {
      final multi = resolveFor(
        outlines: [
          outline(
            ['q1m1'],
            {
              'q1m1': {'x'},
            },
            courseId: 'c1',
          ),
          outline(
            ['q2m1'],
            {
              'q2m1': {'y'},
            },
            courseId: 'c2',
          ),
          outline(
            ['q3m1'],
            {
              'q3m1': {'z'},
            },
            courseId: 'c3',
          ),
        ],
        xpByActivity: {},
      );
      // one activity carrying all three anchors: 1+1+1 = 3, saturated to 2
      expect(multi.missionGradient(['q1m1', 'q2m1', 'q3m1']), kBandCeiling);
    });

    test('refs outside any quest -> 0 (consumer falls back to plain fit)', () {
      expect(r.missionGradient(['unknown']), 0);
    });

    test('the empty resolution is fail-soft (always 0)', () {
      expect(ProgressionResolution.empty.missionGradient(['m1']), 0);
    });
  });

  // The teacher's due dates put the class on m3 of m1 to m5 (#9504).
  group('resolveProgression — due dates', () {
    final now = DateTime.utc(2026, 12, 16, 12);
    DateTime inDays(int days) => now.add(Duration(days: days));

    final classOnM3 = {
      'm1': inDays(-9),
      'm2': inDays(-2),
      'm3': inDays(2),
      'm4': inDays(9),
      'm5': inDays(16),
    };

    /// The learner has completed [done]; [unplayable] has no activities.
    QuestProgress resolve(
      List<String> done, {
      Map<String, DateTime>? dueAtByLo,
      String? unplayable,
    }) {
      const seq = ['m1', 'm2', 'm3', 'm4', 'm5'];
      return resolveFor(
        outlines: [
          outline(seq, {
            for (final id in seq) id: {if (id != unplayable) 'a-$id'},
          }, dueAtByLo: dueAtByLo ?? classOnM3),
        ],
        xpByActivity: {for (final id in done) 'a-$id': 300},
        now: now,
      ).quests.single;
    }

    test('the next Mission is the class\'s, ahead of one the learner '
        'missed', () {
      expect(resolve(['m1']).anchorMissionId, 'm3');
    });

    test('once the class\'s is complete, the missed one is next, then the '
        'course goes on', () {
      expect(resolve(['m1', 'm3']).anchorMissionId, 'm2');
      expect(resolve(['m1', 'm2', 'm3']).anchorMissionId, 'm4');
    });

    test('after the last due date, course order decides again', () {
      final ended = {
        for (final entry in classOnM3.entries)
          entry.key: entry.value.subtract(const Duration(days: 30)),
      };
      expect(resolve(['m1'], dueAtByLo: ended).anchorMissionId, 'm2');
    });

    test('a Mission with nothing to play is never the class\'s', () {
      expect(resolve(['m1'], unplayable: 'm3').anchorMissionId, 'm4');
    });

    test('a finished course has no next Mission, dates ahead or not', () {
      final done = ['m1', 'm2', 'm3', 'm4', 'm5'];
      expect(resolve(done).anchorMissionId, isNull);
    });

    test('the gradient ranks the missed Mission right after the class\'s, '
        'ahead of later ones', () {
      final quest = resolve(['m1']);
      expect(quest.missionGradient({'m3'}), closeTo(1.0, 1e-9));
      expect(quest.missionGradient({'m2'}), closeTo(1 - 1 / 3, 1e-9));
      expect(quest.missionGradient({'m4'}), closeTo(1 - 2 / 3, 1e-9));
      expect(quest.missionGradient({'m5'}), 0);
      expect(quest.missionGradient({'m1'}), 0); // complete
    });

    test('a learner in step with the class, or done with its Mission, gets '
        'the ranking of an undated course', () {
      for (final done in [
        ['m1', 'm2'],
        ['m1', 'm3'],
      ]) {
        final dated = resolve(done);
        final undated = resolve(done, dueAtByLo: const {});
        for (final id in dated.orderedMissionIds) {
          expect(
            dated.missionGradient({id}),
            undated.missionGradient({id}),
            reason: '$id with $done complete',
          );
        }
      }
    });
  });
}
