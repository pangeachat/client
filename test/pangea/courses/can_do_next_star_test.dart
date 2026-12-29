import 'package:flutter/material.dart';

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/features/quests/models/learning_objective_model.dart';
import 'package:fluffychat/features/quests/quest_progression_resolver.dart';
import 'package:fluffychat/features/quests/repo/quest_repo.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/analytics/activities/mission_tile.dart';
import 'package:fluffychat/routes/analytics/activities/objective_hero.dart';
import 'package:fluffychat/routes/courses/course_objectives/mission_card_skeleton.dart';
import 'package:fluffychat/routes/courses/course_objectives/mission_pacing.dart';
import 'package:fluffychat/routes/courses/course_objectives/mission_xp_ring.dart';
import 'package:fluffychat/widgets/expandable_text.dart';
import '../audio_players_stub.dart';

/// A Can-Do earns a star every 1,000 XP and its ring starts over, so the
/// learner's own list and a Can-Do's page count toward the next star, not
/// toward what one course asks for: the same Can-Do can be in several courses.
void main() {
  setUpAll(() {
    AudioPlayersStub.install();
    dotenv.testLoad(mergeWith: {'CMS_API': 'https://cms.test.invalid'});
  });
  tearDownAll(AudioPlayersStub.uninstall);

  // One line in the test font, as the loading row draws it.
  const statement = 'Can greet.';
  const progress = MissionProgress(
    breakdown: MissionXpBreakdown(chat: 200),
    threshold: 1000,
  );
  const group = QuestObjectiveGroup(
    objective: LearningObjective(id: 'lo-1', objective: statement),
    activities: [],
  );

  Future<void> pump(WidgetTester tester, Widget child, {double width = 390}) {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = Size(width, 1600);
    addTearDown(tester.view.reset);
    return tester
        .pumpWidget(
          MaterialApp(
            localizationsDelegates: L10n.localizationsDelegates,
            supportedLocales: L10n.supportedLocales,
            home: Scaffold(body: SingleChildScrollView(child: child)),
          ),
        )
        // The strings load a frame later.
        .then((_) => tester.pump(const Duration(milliseconds: 100)));
  }

  double ringFraction(WidgetTester tester) => tester
      .widget<MissionXpRing>(find.byType(MissionXpRing))
      .segments
      .fold(0.0, (sum, segment) => sum + segment.fraction);

  Widget tile({required int stars, required int bestXp}) => MissionTile(
    group: group,
    progress: progress,
    stars: stars,
    bestXp: bestXp,
    courseId: '!a:test',
    selected: false,
  );

  Widget hero({required int stars, required int bestXp}) => ObjectiveHero(
    statement: statement,
    translating: false,
    progress: progress,
    stars: stars,
    bestXp: bestXp,
    skillXp: const {},
  );

  for (final (name, build) in [
    ("the learner's Can-Do list", tile),
    ("a Can-Do's page", hero),
  ]) {
    testWidgets('$name counts toward the next star, whatever a course asks '
        'for', (tester) async {
      await pump(tester, build(stars: 4, bestXp: 4254));
      expect(find.text('254 / 1,000 XP to next star'), findsOneWidget);
      expect(ringFraction(tester), moreOrLessEquals(0.254, epsilon: 0.001));
      // The stars so far, on the star in the ring.
      expect(find.text('4'), findsOneWidget);
      // Complete is one course's word: the Can-Do may be in several.
      expect(find.text('Completed'), findsNothing);
    });

    testWidgets('$name starts the ring over at a new star', (tester) async {
      await pump(tester, build(stars: 2, bestXp: 2000));
      expect(find.text('0 / 1,000 XP to next star'), findsOneWidget);
      expect(ringFraction(tester), 0.0);
    });
  }

  testWidgets("a Can-Do's page shows the XP by kind and by skill, and no "
      'total or leftover tile', (tester) async {
    await pump(tester, hero(stars: 0, bestXp: 200));
    for (final name in [
      'Conversation',
      'Practice',
      'Speaking',
      'Listening',
      'Writing',
      'Reading',
    ]) {
      expect(find.text(name), findsOneWidget, reason: name);
    }
    expect(find.text('Other'), findsNothing);
    expect(find.textContaining('Total'), findsNothing);
  });

  testWidgets('the Can-Do list loads as rows of its own size', (tester) async {
    await pump(tester, const MissionTileSkeleton());
    final skeleton = tester.getSize(find.byType(MissionTileSkeleton));
    await pump(tester, tile(stars: 0, bestXp: 0));
    expect(
      skeleton.height,
      moreOrLessEquals(
        tester.getSize(find.byType(MissionTile)).height,
        epsilon: 4.0,
      ),
    );
  });

  testWidgets('the low panel loads as the Can-Do card down to its bar', (
    tester,
  ) async {
    await pump(tester, const MissionCardSkeleton());
    final whole = tester.getSize(find.byType(MissionCardSkeleton)).height;
    await pump(tester, const MissionCardSkeleton(activities: false));
    final toBar = tester.getSize(find.byType(MissionCardSkeleton)).height;
    expect(toBar, lessThan(whole));
    expect(tester.takeException(), isNull);
  });

  testWidgets("a Can-Do's summary shows the teacher's whole note; the card "
      'keeps it behind Show more', (tester) async {
    final note = List.filled(30, 'Bring your own example to class.').join(' ');
    await pump(tester, MissionNoteLine(note: note, full: true));
    expect(find.byType(ExpandableText), findsNothing);
    expect(tester.widget<Text>(find.text(note)).maxLines, isNull);

    await pump(tester, MissionNoteLine(note: note));
    expect(find.byType(ExpandableText), findsOneWidget);
  });
}
