import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/features/quests/activity_family.dart';
import 'package:fluffychat/features/quests/can_do_stars.dart';
import 'package:fluffychat/features/quests/can_do_totals.dart';
import 'package:fluffychat/features/quests/lo_progression.dart';
import 'package:fluffychat/features/quests/quest_progression_resolver.dart';
import 'package:fluffychat/features/quests/session_xp.dart';

/// The learner's one XP total on a Can-Do (#10087): which sessions and words
/// count toward it, and that no course changes it.
void main() {
  CourseLoOutline course(
    String id,
    Map<String, Set<String>> activities, {
    Map<String, Set<String>> words = const {},
  }) => CourseLoOutline(
    courseId: id,
    orderedLoIds: activities.keys.toList(),
    activityIdsByLo: activities,
    lemmasByLo: words,
  );

  SessionXp older(String activityId, String roomId, {int goalXp = 0}) =>
      SessionXp(
        activityId: activityId,
        roomId: roomId,
        goalXp: goalXp,
        goalsAt: null,
      );

  SessionXp saved(
    String activityId,
    String roomId,
    String? canDoId, {
    int goalXp = 0,
  }) => SessionXp(
    activityId: activityId,
    roomId: roomId,
    goalXp: goalXp,
    goalsAt: null,
    hasSavedCanDo: true,
    savedCanDoId: canDoId,
  );

  // Both courses list the same activity under different Can-Dos too.
  final spanish = course('!spanish', {
    'greet': {'market'},
    'order': {'market', 'cafe'},
  });
  final evening = course('!evening', {
    'greet': {'market'},
    'travel': {'station'},
  });

  test('a session counts toward the Can-Do it saved, and no other', () {
    final totals = CanDoTotals.of(
      sessions: [saved('market', '!s', 'order')],
      courses: [spanish, evening],
      chatXpByRoom: {'!s': 300},
    );
    expect(totals.xpOf('order').total, 300);
    expect(totals.xpOf('greet').total, 0);
  });

  test('all of a session\'s XP follows the Can-Do it saved: messages, goals '
      'and the practice done in it', () {
    final totals = CanDoTotals.of(
      sessions: [saved('market', '!s', 'order', goalXp: 100)],
      courses: [spanish, evening],
      chatXpByRoom: {'!s': 300},
      practiceXpByRoom: {'!s': 25},
    );
    final order = totals.xpOf('order');
    expect((order.chat, order.goals, order.practice), (300, 100, 25));
    expect(totals.xpOf('greet').total, 0);
  });

  test('a session of a course\'s copy counts once toward the Can-Do of the '
      'activity it stands for', () {
    final totals = CanDoTotals.of(
      sessions: [
        older('market', '!original', goalXp: 500),
        older('marketCopy', '!copy'),
        older('cafe', '!cafe', goalXp: 100),
      ],
      courses: [
        // The course shows its copy in the original's place.
        CourseLoOutline(
          courseId: '!copied',
          orderedLoIds: const ['order'],
          activityIdsByLo: const {
            'order': {'marketCopy', 'cafe'},
          },
          credit: CourseCredit(
            family: activityFamily(const [
              ListedActivity(
                activityId: 'marketCopy',
                familyIds: ['market', 'marketCopy'],
              ),
              ListedActivity(activityId: 'cafe'),
            ]),
          ),
        ),
        // Another course still shows the original there.
        spanish,
      ],
      chatXpByRoom: {'!original': 700, '!copy': 300},
    );
    final order = totals.xpOf('order');
    expect((order.chat, order.goals), (1000, 600));
  });

  test('a saved Can-Do no joined course has still counts', () {
    final totals = CanDoTotals.of(
      sessions: [saved('market', '!s', 'elsewhere')],
      courses: [spanish],
      chatXpByRoom: {'!s': 300},
    );
    expect(totals.xpOf('elsewhere').total, 300);
    expect(totals.xpOf('order').total, 0);
  });

  test('a session that saved none counts toward none', () {
    final totals = CanDoTotals.of(
      sessions: [saved('market', '!s', null)],
      courses: [spanish],
      chatXpByRoom: {'!s': 300},
    );
    expect(totals.xpOf('greet').total, 0);
    expect(totals.xpOf('order').total, 0);
  });

  test('an older session counts once toward each Can-Do any course lists it '
      'under', () {
    final totals = CanDoTotals.of(
      sessions: [older('market', '!s', goalXp: 100)],
      courses: [spanish, evening],
      chatXpByRoom: {'!s': 300},
    );
    // Two courses list it under "greet", and it is still one session.
    expect(totals.xpOf('greet').total, 400);
    expect(totals.xpOf('order').total, 400);
    expect(totals.xpOf('travel').total, 0);
  });

  test('practice counts on the words any joined course gives the Can-Do', () {
    final totals = CanDoTotals.of(
      sessions: const [],
      courses: [
        course(
          '!a',
          {
            'greet': {'market'},
          },
          words: {
            'greet': {'hola', 'casa'},
          },
        ),
        course(
          '!b',
          {
            'greet': {'station'},
          },
          words: {
            'greet': {'casa', 'tren'},
          },
        ),
      ],
      practiceXpByLemma: {'hola': 10, 'casa': 20, 'tren': 30, 'mesa': 40},
    );
    expect(totals.xpOf('greet').practice, 60);
  });

  test('every course shows the same total against its own number', () {
    final courses = [
      spanish,
      CourseLoOutline(
        courseId: '!hard',
        orderedLoIds: const ['order'],
        activityIdsByLo: const {
          'order': {'hotel'},
        },
        xpToComplete: 2000,
      ),
    ];
    final resolution = resolveProgression(
      outlines: courses,
      totals: CanDoTotals.of(
        sessions: [older('cafe', '!s1'), older('hotel', '!s2')],
        courses: courses,
        chatXpByRoom: {'!s1': 700, '!s2': 500},
      ),
    );
    final here = resolution.forCourse('!spanish')!.rollup['order']!;
    final there = resolution.forCourse('!hard')!.rollup['order']!;
    expect((here.xp, here.satisfied), (1200, true));
    expect((there.xp, there.satisfied), (1200, false));
  });

  test('a star on the learner\'s record counts in every course, though its '
      'XP alone would not give one', () {
    final course = CourseLoOutline(
      courseId: '!spanish',
      orderedLoIds: const ['order'],
      activityIdsByLo: const {
        'order': {'cafe'},
      },
      xpToComplete: 2000,
    );
    final progress = resolveProgression(
      outlines: [course],
      totals: CanDoTotals.of(sessions: const [], courses: [course]),
      stars: const CanDoStars({'order': CanDoBest(bestXp: 500, stars: 1)}),
    ).forCourse('!spanish')!.rollup['order']!;
    expect((progress.starsEarned, progress.starsAsked), (1, 2));
  });

  test('XP from elsewhere is the message and goal XP the course\'s own '
      'sessions don\'t hold', () {
    final totals = CanDoTotals.of(
      sessions: [
        // Listed in this course, and credited to the Can-Do by it.
        older('cafe', '!here'),
        // This course doesn't credit the activity to the Can-Do.
        older('hotel', '!uncredited', goalXp: 50),
        // Played outside this course.
        saved('cafe', '!outside', 'order'),
        // In this course, and saved for the Can-Do whatever it lists.
        saved('hotel', '!savedHere', 'order'),
      ],
      courses: [
        spanish,
        course('!hotel', {
          'order': {'hotel'},
        }),
      ],
      chatXpByRoom: {
        '!here': 1,
        '!uncredited': 20,
        '!outside': 300,
        '!savedHere': 4000,
      },
      practiceXpByRoom: {'!outside': 7},
    );
    expect(totals.xpOf('order').total, 4378);
    expect(
      totals.elsewhereXpOf(
        'order',
        course: spanish,
        courseRoomIds: {'!here', '!uncredited', '!savedHere'},
      ),
      370,
    );
  });
}
