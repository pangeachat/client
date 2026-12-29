import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/features/quests/lo_progression.dart';
import 'package:fluffychat/features/quests/quest_progression_resolver.dart';
import 'package:fluffychat/routes/world/map_context.dart';

/// A joined course's map shows one Mission: the one picked in the URL when it
/// is one of the course's Missions, else the course's current Mission — the
/// same fallback the course page's circles make, so the map is never left
/// empty by a stale or filtered-out `?mission=`.
void main() {
  const progress = QuestProgress(
    courseId: '!course:example.org',
    questId: 'quest-1',
    orderedMissionIds: ['m1', 'm2', 'm3', 'unscored'],
    anchorMissionId: 'm2',
    indexByMission: {'m1': 0, 'm2': 1, 'm3': 2, 'unscored': 3},
    rollup: {
      'm1': MissionProgress(
        breakdown: MissionXpBreakdown(chat: 300),
        threshold: 300,
      ),
      'm2': MissionProgress(
        breakdown: MissionXpBreakdown(chat: 40),
        threshold: 300,
      ),
      'm3': MissionProgress(
        breakdown: MissionXpBreakdown(chat: 0),
        threshold: 300,
      ),
    },
  );

  CourseMapContext scope({String? missionId}) => CourseMapContext(
    'plan-1',
    spaceId: '!course:example.org',
    missionId: missionId,
  );

  test('no picked Mission shows the current one', () {
    expect(scope().selectedMissionIn(progress), 'm2');
  });

  test('a picked Mission of the course is shown', () {
    expect(scope(missionId: 'm3').selectedMissionIn(progress), 'm3');
    expect(scope(missionId: 'm1').selectedMissionIn(progress), 'm1');
  });

  test('an unknown picked Mission falls back to the current one', () {
    expect(scope(missionId: 'stale').selectedMissionIn(progress), 'm2');
  });

  test('a Mission with no activities is not one the map can show', () {
    expect(scope(missionId: 'unscored').selectedMissionIn(progress), 'm2');
  });

  test('nothing is selected before the course progression resolves', () {
    expect(scope(missionId: 'm3').selectedMissionIn(null), isNull);
  });

  group('a course with no progress (another language, #9784)', () {
    CourseLoOutline outline({Map<String, DateTime> dueAtByLo = const {}}) =>
        CourseLoOutline(
          courseId: '!course:example.org',
          orderedLoIds: const ['empty', 'm1', 'm2', 'm3'],
          activityIdsByLo: const {
            'empty': {},
            'm1': {'a1'},
            'm2': {'a2'},
            'm3': {'a3'},
          },
          dueAtByLo: dueAtByLo,
        );

    test('the picked Mission is shown, so the map follows the circles', () {
      expect(
        scope(missionId: 'm3').selectedMissionIn(null, outline: outline()),
        'm3',
      );
      expect(
        scope(missionId: 'm2').selectedMissionIn(null, outline: outline()),
        'm2',
      );
    });

    test('nothing picked shows the first Mission with an activity', () {
      expect(scope().selectedMissionIn(null, outline: outline()), 'm1');
    });

    final now = DateTime(2026, 12, 21);

    test('nothing picked shows the Mission the class is on', () {
      final dated = outline(
        dueAtByLo: {
          'm1': now.subtract(const Duration(days: 7)),
          'm2': now.add(const Duration(days: 7)),
        },
      );
      expect(scope().selectedMissionIn(null, outline: dated, now: now), 'm2');
    });

    test('saved progress opens on the first Mission it leaves unfinished, '
        'as the course page does', () {
      expect(
        scope().selectedMissionIn(
          null,
          outline: outline(),
          savedCompleted: const {'m1'},
        ),
        'm2',
      );
      // Nothing complete, and everything complete, both open on the first.
      expect(
        scope().selectedMissionIn(
          null,
          outline: outline(),
          savedCompleted: const {},
        ),
        'm1',
      );
      expect(
        scope().selectedMissionIn(
          null,
          outline: outline(),
          savedCompleted: const {'m1', 'm2', 'm3'},
        ),
        // A finished course has no next Mission to send the learner back to.
        isNull,
      );
      // A picked Mission still wins.
      expect(
        scope(missionId: 'm3').selectedMissionIn(
          null,
          outline: outline(),
          savedCompleted: const {'m1'},
        ),
        'm3',
      );
    });

    test('saved progress keeps the Mission the class is on until it is '
        'complete', () {
      final dated = outline(
        dueAtByLo: {
          'm1': now.subtract(const Duration(days: 7)),
          'm2': now.add(const Duration(days: 7)),
        },
      );
      expect(
        scope().selectedMissionIn(
          null,
          outline: dated,
          now: now,
          savedCompleted: const {},
        ),
        'm2',
      );
      expect(
        scope().selectedMissionIn(
          null,
          outline: dated,
          now: now,
          savedCompleted: const {'m2'},
        ),
        'm1',
      );
    });

    test('once every due date has passed, the first Mission is shown', () {
      final pastDue = outline(
        dueAtByLo: {
          'm1': now.subtract(const Duration(days: 14)),
          'm2': now.subtract(const Duration(days: 7)),
        },
      );
      expect(scope().selectedMissionIn(null, outline: pastDue, now: now), 'm1');
    });

    test('a course with no Mission that has an activity shows nothing', () {
      const empty = CourseLoOutline(
        courseId: '!course:example.org',
        orderedLoIds: ['empty'],
        activityIdsByLo: {'empty': {}},
      );
      expect(
        scope(missionId: 'empty').selectedMissionIn(null, outline: empty),
        isNull,
      );
    });

    test('a stale or empty picked Mission falls back the same way', () {
      expect(
        scope(missionId: 'stale').selectedMissionIn(null, outline: outline()),
        'm1',
      );
      expect(
        scope(missionId: 'empty').selectedMissionIn(null, outline: outline()),
        'm1',
      );
    });

    test('resolved progress wins over the outline', () {
      expect(scope().selectedMissionIn(progress, outline: outline()), 'm2');
    });
  });
}
