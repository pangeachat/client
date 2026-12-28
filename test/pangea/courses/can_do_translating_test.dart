import 'package:flutter/material.dart';

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shimmer/shimmer.dart';

import 'package:fluffychat/features/quests/models/learning_objective_model.dart';
import 'package:fluffychat/features/quests/quest_progression_resolver.dart';
import 'package:fluffychat/features/quests/repo/quest_repo.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/widgets/translating_title.dart';
import 'package:fluffychat/routes/analytics/activities/mission_tile.dart';
import 'package:fluffychat/routes/analytics/activities/objective_hero.dart';
import 'package:fluffychat/routes/courses/course_objectives/mission_card.dart';
import 'package:fluffychat/routes/courses/course_objectives/objective_section.dart';
import 'package:fluffychat/routes/courses/course_objectives/objective_star.dart';
import 'package:fluffychat/routes/courses/course_objectives/objective_star_row.dart';
import '../audio_players_stub.dart';

/// A Can-Do whose statement is still the original shows it is being translated,
/// wherever the statement is drawn (pangeachat/2-step-choreographer#3104).
void main() {
  setUpAll(() {
    AudioPlayersStub.install();
    dotenv.testLoad(mergeWith: {'CMS_API': 'https://cms.test.invalid'});
  });
  tearDownAll(AudioPlayersStub.uninstall);

  const statement =
      'Can order breakfast at a busy café by the old harbour and ask what the '
      'dish of the day is.';
  const progress = MissionProgress(
    breakdown: MissionXpBreakdown(chat: 200),
    threshold: 1000,
  );

  QuestObjectiveGroup group(bool translating) => QuestObjectiveGroup(
    objective: const LearningObjective(id: 'lo-1', objective: statement),
    activities: const [],
    translating: translating,
  );

  Widget section(bool translating, {bool badges = false}) => ObjectiveSection(
    courseId: null,
    index: 1,
    missionCount: 1,
    group: group(translating),
    onTap: (_) {},
    xpByActivity: (_) => 0,
    liveStateByActivity: (_) => (
      state: null,
      openSessions: 0,
      participants: const <String>[],
      openSlots: 0,
    ),
    availableParticipants: 10,
    progress: progress,
    collapsed: true,
    onToggleCollapsed: () {},
    isUpNext: badges,
    isClassLocation: badges,
  );

  final places = <String, Widget Function(bool translating)>{
    'the Can-Do card': (t) => MissionCard(group: group(t), progress: progress),
    'the full course plan': section,
    'the full course plan, with its badges': (t) => section(t, badges: true),
    "the learner's Can-Do list": (t) => MissionTile(
      group: group(t),
      progress: progress,
      stars: 0,
      courseId: '!a:test',
      selected: false,
    ),
    'the collapsed course header': (t) => ObjectiveStarRow(
      collapsed: true,
      items: [
        ObjectiveStarData(
          index: 1,
          statement: statement,
          translating: t,
          selected: true,
          state: ObjectiveStarState.current,
        ),
      ],
    ),
    "a Can-Do's page": (t) => ObjectiveHero(
      statement: statement,
      translating: t,
      progress: progress,
      stars: 0,
      skillXp: const {},
    ),
  };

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

  final titled = find.byType(TranslatingTitle);
  final sign = find.descendant(
    of: find.descendant(of: titled, matching: find.byType(Shimmer)),
    matching: find.byIcon(Icons.translate),
  );

  for (final MapEntry(key: name, value: build) in places.entries) {
    for (final width in [390.0, 1280.0]) {
      testWidgets('$name shimmers the statement behind an icon while pending, '
          'adding no line (${width.toInt()} wide)', (tester) async {
        await pump(tester, build(true), width: width);
        expect(tester.takeException(), isNull);
        expect(sign, findsOneWidget);
        expect(find.bySemanticsLabel(RegExp('Translating…')), findsOneWidget);
        final box = tester.getRect(titled);
        expect(box.contains(tester.getCenter(sign)), isTrue);

        await pump(tester, build(false), width: width);
        expect(find.byIcon(Icons.translate), findsNothing);
        expect(find.bySemanticsLabel(RegExp('Translating…')), findsNothing);
        if (!name.endsWith('badges')) {
          expect(tester.getSize(titled).height, box.height);
        }
      });
    }
  }

  testWidgets('the Can-Do card keeps a pending statement where the settled '
      'one sits: at the start of its line', (tester) async {
    Future<List<TextAlign>> alignments(bool translating) async {
      await pump(tester, places['the Can-Do card']!(translating));
      final lines = tester
          .widgetList<RichText>(
            find.descendant(of: titled, matching: find.byType(RichText)),
          )
          .where((t) => t.text.toPlainText().startsWith('Can order'))
          .toList();
      expect(lines, isNotEmpty);
      return [for (final line in lines) line.textAlign];
    }

    final settled = await alignments(false);
    final pending = await alignments(true);
    expect(settled, everyElement(TextAlign.start));
    expect(pending, everyElement(TextAlign.start));
  });

  testWidgets('the badges after a pending statement do not shimmer', (
    tester,
  ) async {
    await pump(tester, section(true, badges: true));
    for (final label in ['Current Can-Do', 'Class location']) {
      final shown = find.text(label).hitTestable();
      expect(shown, findsOneWidget);
      expect(
        find.ancestor(of: shown, matching: find.byType(Shimmer)),
        findsNothing,
      );
      expect(find.bySemanticsLabel(RegExp(label)), findsOneWidget);
    }
  });

  testWidgets('a star says it to a screen reader, and its tooltip is the '
      'original', (tester) async {
    await pump(
      tester,
      const ObjectiveStar(
        count: 1,
        onTap: null,
        item: ObjectiveStarData(
          index: 1,
          statement: statement,
          translating: true,
          state: ObjectiveStarState.current,
        ),
      ),
    );
    expect(
      find.bySemanticsLabel(RegExp(RegExp.escape('$statement, Translating…'))),
      findsOneWidget,
    );
    expect(find.byTooltip(statement), findsOneWidget);
  });
}
