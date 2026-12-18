import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/features/activity_sessions/activity_media_enum.dart';
import 'package:fluffychat/features/activity_sessions/activity_plan_model.dart';
import 'package:fluffychat/features/activity_sessions/activity_plan_request.dart';
import 'package:fluffychat/features/course_plans/courses/course_missions_event.dart';
import 'package:fluffychat/features/quests/activity_family.dart';
import 'package:fluffychat/features/quests/models/learning_objective_model.dart';
import 'package:fluffychat/features/quests/models/quest_plan_model.dart';
import 'package:fluffychat/features/quests/quest_progression_resolver.dart';
import 'package:fluffychat/features/quests/repo/quest_repo.dart';
import 'package:fluffychat/routes/settings/settings_learning/language_level_type_enum.dart';
import '../courses/course_missions_fixtures.dart';

/// Per-course activity pinning (client#7748): [QuestOutline.restrictedTo] is a
/// PURE COPY transform — the quest-outline cache is shared across courses that
/// pin the same quest, so restriction must never mutate the cached object. A
/// pin filters a Mission's activities to the pinned set; every fail-open rule
/// exists so a pin can never make a Mission unsatisfiable (org quests doc).
void main() {
  ActivityPlanModel plan(String id, {List<String> vocab = const []}) =>
      ActivityPlanModel(
        req: ActivityPlanRequest(
          topic: '',
          mode: '',
          objective: '',
          media: MediaEnum.nan,
          cefrLevel: LanguageLevelTypeEnum.a2,
          languageOfInstructions: 'en',
          targetLanguage: 'es',
          numberOfParticipants: 2,
        ),
        title: '',
        learningObjective: '',
        instructions: '',
        vocab: [for (final lemma in vocab) Vocab(lemma: lemma, pos: 'NOUN')],
        activityId: id,
      );

  QuestActivity activity(String id, {List<String> vocab = const []}) =>
      QuestActivity(
        activityId: id,
        plan: plan(id, vocab: vocab),
      );

  QuestOutline outline(Map<String, List<QuestActivity>> activitiesByLo) =>
      QuestOutline(
        quest: QuestPlan(
          id: 'q1',
          name: '',
          description: '',
          targetLanguage: 'es',
          sequence: [
            for (final loId in activitiesByLo.keys)
              QuestObjectiveStep(
                objective: LearningObjective(id: loId, objective: loId),
                wasMinted: false,
              ),
          ],
        ),
        groups: [
          for (final entry in activitiesByLo.entries)
            QuestObjectiveGroup(
              objective: LearningObjective(id: entry.key, objective: entry.key),
              activities: entry.value,
            ),
        ],
      );

  Set<String> idsOf(QuestOutline o, String loId) => o.groups
      .firstWhere((g) => g.objective.id == loId)
      .activities
      .map((a) => a.activityId)
      .toSet();

  group('QuestOutline.restrictedTo', () {
    test('null pins leaves every group unfiltered', () {
      final o = outline({
        'lo-1': [activity('a1'), activity('a2')],
      });
      final restricted = o.restrictedTo(null);
      expect(idsOf(restricted, 'lo-1'), {'a1', 'a2'});
    });

    test('filters a pinned Mission to the pinned set', () {
      final o = outline({
        'lo-1': [activity('a1'), activity('a2'), activity('a3')],
        'lo-2': [activity('b1'), activity('b2')],
      });
      final restricted = o.restrictedTo({
        'lo-1': ['a1', 'a3'],
      });
      expect(idsOf(restricted, 'lo-1'), {'a1', 'a3'});
      // lo-2 has no pin entry — unchanged.
      expect(idsOf(restricted, 'lo-2'), {'b1', 'b2'});
    });

    test('drops stale pinned ids not in the Mission', () {
      final o = outline({
        'lo-1': [activity('a1'), activity('a2')],
      });
      final restricted = o.restrictedTo({
        'lo-1': ['a1', 'gone-activity'],
      });
      expect(idsOf(restricted, 'lo-1'), {'a1'});
    });

    test('fails open when the pin intersects to nothing', () {
      final o = outline({
        'lo-1': [activity('a1'), activity('a2')],
      });
      final restricted = o.restrictedTo({
        'lo-1': ['gone-1', 'gone-2'],
      });
      expect(idsOf(restricted, 'lo-1'), {'a1', 'a2'});
    });

    test('fails open on an empty pinned list', () {
      final o = outline({
        'lo-1': [activity('a1'), activity('a2')],
      });
      final restricted = o.restrictedTo({'lo-1': []});
      expect(idsOf(restricted, 'lo-1'), {'a1', 'a2'});
    });

    test('never mutates the source outline (shared cache safety)', () {
      final o = outline({
        'lo-1': [activity('a1'), activity('a2')],
      });
      o.restrictedTo({
        'lo-1': ['a1'],
      });
      expect(idsOf(o, 'lo-1'), {'a1', 'a2'});
    });

    test('projection derives filtered activity and vocab maps', () {
      final o = outline({
        'lo-1': [
          activity('a1', vocab: ['Hola']),
          activity('a2', vocab: ['adiós']),
        ],
      });
      final projected = o
          .restrictedTo({
            'lo-1': ['a1'],
          })
          .toCourseLoOutline(xpToComplete: 500);
      expect(projected.activityIdsByLo['lo-1'], {'a1'});
      // The word list practice credits the Mission by follows the same
      // restriction, case-folded (#9420).
      expect(projected.lemmasByLo['lo-1'], {'hola'});
      expect(projected.xpToComplete, 500);
    });
  });

  group('restricted outline through resolveProgression', () {
    test('XP on an off-pin activity does not count toward the Mission', () {
      final o = outline({
        'lo-1': [activity('a1'), activity('a2')],
      });
      final resolution = resolveProgression(
        outlines: [
          o.restrictedTo({
            'lo-1': ['a1'],
          }).toCourseLoOutline(),
        ],
        xpByActivity: {'a1': 80, 'a2': 500},
      );
      expect(resolution.forCourse('q1')!.rollup['lo-1']!.xp, 80);
    });
  });

  /// The course's own Can-Do list (content-studio): one pure transform every
  /// reader goes through. With a Can-Do list the course reads only it — its
  /// Can-Dos, its order, its activities; without one, behaviour is today's pin
  /// rule.
  group('QuestOutline.forRules (course Can-Do list)', () {
    CourseListRules withCopy(
      Map<String, List<String>> missions, {
      Map<String, String> notes = const {},
      Map<String, String> dueAt = const {},
      String? timeZone,
    }) => CourseListRules(
      missions: CourseMissionsEvent.tryParse(
        copyContent(missions, notes: notes, dueAt: dueAt, timeZone: timeZone),
      ),
    );

    QuestOutline threeMissions() => outline({
      'lo-1': [activity('a1'), activity('a2')],
      'lo-2': [activity('b1'), activity('b2')],
      'lo-3': [activity('c1')],
    });

    test('reorders and restricts to the copy, and orderedLoIds follows it', () {
      final shown = threeMissions().forRules(
        withCopy({
          'lo-3': ['c1'],
          'lo-1': ['a2'],
        }),
      );
      expect(shown.groups.map((g) => g.objective.id), ['lo-3', 'lo-1']);
      expect(idsOf(shown, 'lo-1'), {'a2'});
      // The trap: toCourseLoOutline orders by the quest's sequence, so the
      // sequence must follow the copy too.
      expect(shown.quest.learningObjectiveIds, ['lo-3', 'lo-1']);
      final projected = shown.toCourseLoOutline();
      expect(projected.orderedLoIds, ['lo-3', 'lo-1']);
      expect(projected.activityIdsByLo, {
        'lo-3': {'c1'},
        'lo-1': {'a2'},
      });
    });

    test('an activity the library no longer returns drops; a Can-Do the quest '
        'no longer carries drops', () {
      final shown = threeMissions().forRules(
        withCopy({
          'lo-gone': ['x1'],
          'lo-2': ['b2', 'withdrawn'],
        }),
      );
      expect(shown.groups.map((g) => g.objective.id), ['lo-2']);
      expect(idsOf(shown, 'lo-2'), {'b2'});
    });

    group('a Can-Do left with nothing shows its quest entry\'s (#9988)', () {
      // The quest entry selects b2 for lo-2 and nothing for lo-3.
      QuestOutline withEntrySelection({
        Map<String, List<String>> familyIdsByActivity = const {},
        List<QuestActivity> extraLo2 = const [],
      }) {
        final source = outline({
          'lo-1': [activity('a1'), activity('a2')],
          'lo-2': [activity('b1'), activity('b2'), ...extraLo2],
          'lo-3': [activity('c1'), activity('c2')],
        });
        return QuestOutline(
          quest: source.quest.withSequence([
            for (final step in source.quest.sequence)
              QuestObjectiveStep(
                objective: step.objective,
                wasMinted: false,
                activityIds: step.objective.id == 'lo-2' ? ['b2'] : null,
              ),
          ]),
          groups: source.groups,
          familyIdsByActivity: familyIdsByActivity,
        );
      }

      CourseListRules copyWithRemoved(
        Map<String, List<String>> missions,
        Map<String, List<String>> removed,
      ) => CourseListRules(
        missions: CourseMissionsEvent.tryParse({
          ...copyContent(missions),
          'missions': [
            for (final e in missions.entries)
              {
                'lo_id': e.key,
                'activity_ids': e.value,
                'removed_activity_ids': removed[e.key] ?? const <String>[],
              },
          ],
        }),
      );

      test('an empty selection shows the entry\'s selection, else every '
          'activity of the Can-Do', () {
        final shown = withEntrySelection().forRules(
          withCopy({
            'lo-1': ['a1'],
            'lo-2': [],
            'lo-3': [],
          }),
        );
        expect(idsOf(shown, 'lo-1'), {'a1'});
        expect(idsOf(shown, 'lo-2'), {'b2'});
        expect(idsOf(shown, 'lo-3'), {'c1', 'c2'});
        expect(shown.toCourseLoOutline().activityIdsByLo['lo-3'], {'c1', 'c2'});
      });

      test('so does a selection whose every activity is hidden or deleted', () {
        final shown = withEntrySelection().forRules(
          withCopy({
            'lo-2': ['withdrawn', 'deleted'],
          }),
        );
        expect(idsOf(shown, 'lo-2'), {'b2'});
      });

      test('with no entry selection left, the fallback shows at most '
          '$questEntryFallbackLimit, in listing order', () {
        final many = [for (var i = 1; i <= 8; i++) activity('c$i')];
        final source = outline({'lo-3': many});
        final shown = source.forRules(withCopy({'lo-3': []}));
        expect(idsOf(shown, 'lo-3'), {'c1', 'c2', 'c3', 'c4', 'c5'});
      });

      test('the fallback\'s activities past the shown $questEntryFallbackLimit '
          'are still credited, unseen', () {
        final many = [for (var i = 1; i <= 8; i++) activity('c$i')];
        final shown = outline({'lo-3': many}).forRules(withCopy({'lo-3': []}));
        final group = shown.groups.single;
        expect(group.credit.removedByLo['lo-3'], ['c6', 'c7', 'c8']);
        expect(group.credit.family.keys, containsAll(['c6', 'c7', 'c8']));
        expect(group.hiddenActivities.map((a) => a.activityId), [
          'c6',
          'c7',
          'c8',
        ]);
        // A session on an unseen one counts toward the Can-Do.
        final credited = group.credit.creditedBy({'c7': 120, 'c2': 30});
        expect(
          creditedForMission(
            shownIds: [for (final a in group.activities) a.activityId],
            loId: 'lo-3',
            credit: group.credit,
            credited: credited,
          ),
          150,
        );
      });

      test('the entry\'s own selection is shown whole, not cut', () {
        final many = [for (var i = 1; i <= 8; i++) activity('c$i')];
        final source = outline({'lo-3': many});
        final withSelection = QuestOutline(
          quest: source.quest.withSequence([
            for (final step in source.quest.sequence)
              QuestObjectiveStep(
                objective: step.objective,
                wasMinted: false,
                activityIds: [for (var i = 8; i >= 2; i--) 'c$i'],
              ),
          ]),
          groups: source.groups,
        );
        final shown = withSelection.forRules(withCopy({'lo-3': []}));
        expect(shown.groups.single.activities.map((a) => a.activityId), [
          'c8',
          'c7',
          'c6',
          'c5',
          'c4',
          'c3',
          'c2',
        ]);
      });

      test('a selection with one available activity shows only that one', () {
        final shown = withEntrySelection().forRules(
          withCopy({
            'lo-2': ['withdrawn', 'b1'],
          }),
        );
        expect(idsOf(shown, 'lo-2'), {'b1'});
      });

      test('an activity the teacher removed stays out, family and all', () {
        final shown =
            withEntrySelection(
              // b3 is a copy of b2 made in another course.
              familyIdsByActivity: {
                'b2': ['b2', 'b3'],
                'b3': ['b2', 'b3'],
              },
              extraLo2: [activity('b3')],
            ).forRules(
              copyWithRemoved(
                {'lo-2': [], 'lo-3': []},
                {
                  'lo-2': ['b3'],
                  'lo-3': ['c1'],
                },
              ),
            );
        // The entry's selection (b2) is removed with its copy, so every
        // other activity of the Can-Do shows.
        expect(idsOf(shown, 'lo-2'), {'b1'});
        expect(idsOf(shown, 'lo-3'), {'c2'});
      });

      test('the course\'s own activity copies are not the quest\'s', () {
        final shown = withEntrySelection(
          familyIdsByActivity: {
            'b1': ['b1', 'b1-copy'],
            'b1-copy': ['b1', 'b1-copy'],
          },
          extraLo2: [activity('b1-copy')],
        ).forRules(withCopy({'lo-3': [], 'lo-2': []}));
        expect(idsOf(shown, 'lo-2'), {'b2'});
        final noSelection = withEntrySelection(
          familyIdsByActivity: {
            'c1': ['c1', 'c1-copy'],
            'c1-copy': ['c1', 'c1-copy'],
          },
        );
        final withCopyListed = QuestOutline(
          quest: noSelection.quest,
          groups: [
            for (final g in noSelection.groups)
              g.objective.id == 'lo-3'
                  ? QuestObjectiveGroup(
                      objective: g.objective,
                      activities: [...g.activities, activity('c1-copy')],
                    )
                  : g,
          ],
          familyIdsByActivity: noSelection.familyIdsByActivity,
        );
        expect(idsOf(withCopyListed.forRules(withCopy({'lo-3': []})), 'lo-3'), {
          'c1',
          'c2',
        });
      });

      test('the entry\'s selection keeps its own order', () {
        final source = withEntrySelection(extraLo2: [activity('b3')]);
        final reordered = QuestOutline(
          quest: source.quest.withSequence([
            for (final step in source.quest.sequence)
              QuestObjectiveStep(
                objective: step.objective,
                wasMinted: false,
                activityIds: step.objective.id == 'lo-2' ? ['b3', 'b1'] : null,
              ),
          ]),
          groups: source.groups,
        );
        final shown = reordered.forRules(withCopy({'lo-2': []}));
        expect(shown.groups.single.activities.map((a) => a.activityId), [
          'b3',
          'b1',
        ]);
      });

      test('course copies show when nothing else is left; a Can-Do with '
          'everything removed shows none', () {
        final copiesOnly = QuestOutline(
          quest: withEntrySelection().quest,
          groups: [
            QuestObjectiveGroup(
              objective: const LearningObjective(id: 'lo-3', objective: 'lo-3'),
              activities: [activity('c1'), activity('c1-copy')],
            ),
          ],
          familyIdsByActivity: const {
            'c1': ['c1', 'c1-copy'],
            'c1-copy': ['c1', 'c1-copy'],
          },
        );
        // With the original listed, the course's copy stays out...
        expect(
          idsOf(copiesOnly.forRules(copyWithRemoved({'lo-3': []}, {})), 'lo-3'),
          {'c1'},
        );
        // ...with only the copy listed, it shows rather than nothing...
        final onlyCopyListed = QuestOutline(
          quest: copiesOnly.quest,
          groups: [
            QuestObjectiveGroup(
              objective: const LearningObjective(id: 'lo-3', objective: 'lo-3'),
              activities: [activity('c1-copy')],
            ),
          ],
          familyIdsByActivity: copiesOnly.familyIdsByActivity,
        );
        expect(idsOf(onlyCopyListed.forRules(withCopy({'lo-3': []})), 'lo-3'), {
          'c1-copy',
        });
        expect(
          idsOf(
            // ...and removing the copy removes its family, original included.
            copiesOnly.forRules(
              copyWithRemoved(
                {'lo-3': []},
                {
                  'lo-3': ['c1-copy'],
                },
              ),
            ),
            'lo-3',
          ),
          isEmpty,
        );
      });

      test('the fallback is credited as shown, so its stars count', () {
        final shown = withEntrySelection(
          familyIdsByActivity: {
            'c1': ['c1', 'c1-copy'],
          },
        ).forRules(withCopy({'lo-3': []}));
        expect(shown.groups.single.credit.shownIds, {'c1', 'c2'});
        expect(shown.groups.single.hiddenActivities, isEmpty);
      });
    });

    test(
      'a Can-Do\'s activities follow the order the record lists them in',
      () {
        // A teacher can reorder a Can-Do's activities (Content Studio v2).
        final shown = threeMissions().forRules(
          withCopy({
            'lo-1': ['a2', 'a1'],
          }),
        );
        expect(
          shown.groups.single.activities.map((a) => a.activityId).toList(),
          ['a2', 'a1'],
        );
      },
    );

    test('a record written in listing order reads as the listing does', () {
      final source = threeMissions();
      final listing = source.groups.first.activities
          .map((a) => a.activityId)
          .toList();
      final shown = source.forRules(withCopy({'lo-1': listing}));
      expect(
        shown.groups.single.activities.map((a) => a.activityId).toList(),
        listing,
      );
    });

    test(
      'a listed id the library no longer returns is dropped, order kept',
      () {
        final shown = threeMissions().forRules(
          withCopy({
            'lo-1': ['a2', 'gone', 'a1'],
          }),
        );
        expect(
          shown.groups.single.activities.map((a) => a.activityId).toList(),
          ['a2', 'a1'],
        );
      },
    );

    test('ignores the pins when a copy exists', () {
      final shown = threeMissions().forRules(
        CourseListRules(
          missions: withCopy({
            'lo-1': ['a1', 'a2'],
          }).missions,
          pins: {
            'lo-1': ['a1'],
          },
        ),
      );
      expect(idsOf(shown, 'lo-1'), {'a1', 'a2'});
    });

    test('carries the note, due date and course time zone', () {
      final shown = threeMissions().forRules(
        withCopy(
          {
            'lo-1': ['a1'],
            'lo-2': ['b1'],
          },
          notes: {'lo-1': 'Lesson 6'},
          dueAt: {'lo-1': '2026-10-20T21:00:00Z'},
          timeZone: 'America/New_York',
        ),
      );
      final pacing = shown.groups.first.pacing!;
      expect(pacing.note, 'Lesson 6');
      expect(pacing.dueAt, DateTime.utc(2026, 10, 20, 21));
      expect(pacing.timeZone, 'America/New_York');
      expect(shown.groups.last.pacing, isNull);
    });

    test('never mutates the shared source outline', () {
      final source = threeMissions();
      source.forRules(
        withCopy({
          'lo-2': ['b1'],
        }),
      );
      expect(source.groups.map((g) => g.objective.id), [
        'lo-1',
        'lo-2',
        'lo-3',
      ]);
      expect(source.quest.learningObjectiveIds, ['lo-1', 'lo-2', 'lo-3']);
      expect(idsOf(source, 'lo-2'), {'b1', 'b2'});
    });

    test('no copy is identical to today: restrictedTo(pins)', () {
      final source = threeMissions();
      const pins = {
        'lo-1': ['a1'],
        'lo-3': ['stale'],
      };
      final today = source.restrictedTo(pins).toCourseLoOutline();
      final shown = source
          .forRules(const CourseListRules(pins: pins))
          .toCourseLoOutline();
      expect(shown.orderedLoIds, today.orderedLoIds);
      expect(shown.activityIdsByLo, today.activityIdsByLo);
      expect(shown.lemmasByLo, today.lemmasByLo);
      expect(identical(source.forRules(CourseListRules.none), source), isTrue);
    });

    test('the next Mission follows the copy order', () {
      final resolution = resolveProgression(
        outlines: [
          threeMissions()
              .forRules(
                withCopy({
                  'lo-3': ['c1'],
                  'lo-1': ['a1'],
                }),
              )
              .toCourseLoOutline(),
        ],
        xpByActivity: const {},
      );
      expect(resolution.forCourse('q1')!.anchorMissionId, 'lo-3');
      expect(resolution.forCourse('q1')!.rollup.keys, {'lo-3', 'lo-1'});
    });
  });
}
