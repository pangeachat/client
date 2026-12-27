import 'package:flutter/material.dart';

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shimmer/shimmer.dart';

import 'package:fluffychat/features/activity_sessions/activity_media_enum.dart';
import 'package:fluffychat/features/activity_sessions/activity_plan_model.dart';
import 'package:fluffychat/features/activity_sessions/activity_plan_request.dart';
import 'package:fluffychat/features/discussions/discussion_standing.dart';
import 'package:fluffychat/features/quests/models/quest_activity_card.dart';
import 'package:fluffychat/features/quests/repo/quest_repo.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/widgets/translating_title.dart';
import 'package:fluffychat/routes/courses/course_objectives/activity_carousel.dart';
import 'package:fluffychat/routes/courses/course_objectives/discussion_card.dart';
import 'package:fluffychat/routes/settings/settings_learning/language_level_type_enum.dart';
import 'package:fluffychat/routes/world/world_map_activity_card.dart';
import 'package:fluffychat/routes/world/world_map_ranking.dart';

/// An activity card whose text is still the original shows it is being
/// translated, on its title: on the map, on the course page, and on a
/// discussion's card (pangeachat/2-step-choreographer#3104).
void main() {
  // The card's photo reads the CMS origin out of the environment.
  setUpAll(() => dotenv.testLoad(mergeWith: {}));

  // Two lines on every card.
  const title = 'Ordering breakfast at a busy café by the old harbour';

  ActivityPlanModel planTitled(String title) => ActivityPlanModel(
    req: ActivityPlanRequest(
      topic: 'food',
      mode: 'Roleplay',
      objective: 'order a coffee',
      media: MediaEnum.nan,
      cefrLevel: LanguageLevelTypeEnum.a1,
      languageOfInstructions: 'en',
      targetLanguage: 'es',
      numberOfParticipants: 2,
    ),
    title: title,
    learningObjective: 'order a coffee',
    instructions: 'i',
    vocab: const [],
    activityId: 'a1',
    roles: const {},
    // A host outside AppConfig's image allowlist, so the card draws its
    // no-image fallback instead of reaching for the network.
    imageURL: 'https://images.test.invalid/a1.png',
  );
  final plan = planTitled(title);

  Widget mapCard({required bool translating, ActivityPlanModel? plan}) =>
      WorldMapActivityCard(
        card: const QuestActivityCard(
          activityId: 'a1',
          title: title,
          l2: 'es',
          coordinates: [0, 0],
          learningObjectiveRefs: [],
        ),
        state: ActivityPinState.available,
        plan: plan,
        participants: const [],
        openSlots: 0,
        played: false,
        translating: translating,
        onTap: () {},
      );

  Widget courseRow({required bool translating}) => ActivityCarousel(
    courseId: null,
    activities: [
      QuestActivity(activityId: 'a1', plan: plan, translating: translating),
    ],
    onTap: (_) {},
    xpByActivity: (_) => 0,
    liveStateByActivity: (_) => (
      state: null,
      openSessions: 0,
      participants: const <String>[],
      openSlots: 0,
    ),
    availableParticipants: 10,
  );

  Widget discussionCard({required bool translating}) => DiscussionCard(
    plan: plan,
    standing: const DiscussionStanding(),
    width: 160.0,
    height: 280.0,
    translating: translating,
  );

  final cards = <String, Widget Function(bool translating)>{
    'a map card': (t) => mapCard(translating: t, plan: plan),
    'a map card before its plan loads': (t) => mapCard(translating: t),
    'a course page card': (t) => courseRow(translating: t),
    'a discussion card': (t) => discussionCard(translating: t),
  };

  Future<void> pump(WidgetTester tester, Widget card, {double width = 390}) {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = Size(width, 800);
    addTearDown(tester.view.reset);
    return tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: Scaffold(body: Center(child: card)),
      ),
    );
  }

  /// The title beside its icon, where it may be cut short.
  final titled = find.textContaining('Ordering');
  final icon = find.byIcon(Icons.translate);

  Future<void> clear(WidgetTester tester) async {
    // Let the photo's failed load run out its retry timer.
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 30));
  }

  for (final MapEntry(key: name, value: build) in cards.entries) {
    for (final width in [390.0, 1280.0]) {
      testWidgets('$name shimmers its title behind an icon while pending, and '
          'not after (${width.toInt()} wide)', (tester) async {
        await pump(tester, build(true), width: width);
        await tester.pump(const Duration(milliseconds: 100));

        expect(titled, findsOneWidget);
        expect(icon, findsOneWidget);
        expect(
          find.ancestor(of: titled, matching: find.byType(Shimmer)),
          findsOneWidget,
        );
        expect(
          find.bySemanticsLabel(RegExp(RegExp.escape('$title, Translating…'))),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
        // The icon is drawn on the title's last line, and adds no line.
        final box = tester.getRect(titled);
        final mark = tester.getRect(icon);
        expect(box.contains(mark.center), isTrue);

        await pump(tester, build(false), width: width);
        await tester.pump(const Duration(milliseconds: 100));
        expect(tester.getSize(find.text(title)).height, box.height);
        expect(icon, findsNothing);
        expect(find.byType(Shimmer), findsNothing);
        expect(find.text(title), findsOneWidget);

        await clear(tester);
      });
    }
  }

  testWidgets('reduced motion keeps the icon and stills the text', (
    tester,
  ) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(reduceMotion: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await pump(tester, mapCard(translating: true, plan: plan));
    await tester.pump(const Duration(milliseconds: 100));

    expect(icon, findsOneWidget);
    expect(find.byType(Shimmer), findsNothing);

    await clear(tester);
  });

  group('beside the icon', () {
    Future<void> pumpTitle(
      WidgetTester tester,
      String text, {
      required int maxLines,
      bool translating = true,
      double scale = 1,
    }) async {
      await pump(
        tester,
        MediaQuery(
          data: MediaQueryData(textScaler: TextScaler.linear(scale)),
          child: SizedBox(
            width: 200,
            child: TranslatingTitle(
              text,
              translating: translating,
              maxLines: maxLines,
            ),
          ),
        ),
      );
      // The strings load a frame later.
      await tester.pump(const Duration(milliseconds: 100));
    }

    String shown(WidgetTester tester) => tester
        .widget<Text>(
          find.descendant(
            of: find.byType(TranslatingTitle),
            matching: find.byType(Text),
          ),
        )
        .textSpan!
        .toPlainText(includePlaceholders: false);

    testWidgets('a title with room is whole', (tester) async {
      await pumpTitle(tester, 'Tea', maxLines: 1);
      expect(shown(tester), 'Tea');
      expect(
        tester.getTopLeft(icon).dx,
        greaterThan(tester.getTopLeft(find.byType(TranslatingTitle)).dx),
      );
    });

    for (final maxLines in [1, 2]) {
      for (final scale in [1.0, 2.0]) {
        testWidgets('a long title is cut to keep the icon on its last line '
            '($maxLines lines, text x$scale)', (tester) async {
          await pumpTitle(tester, title, maxLines: maxLines, scale: scale);
          expect(shown(tester), endsWith('…'));
          final box = tester.getRect(find.byType(TranslatingTitle));
          final mark = tester.getRect(icon);
          expect(box.contains(mark.topLeft), isTrue);
          expect(box.contains(mark.bottomRight), isTrue);

          await pumpTitle(
            tester,
            title,
            maxLines: maxLines,
            scale: scale,
            translating: false,
          );
          expect(tester.getSize(find.text(title)).height, box.height);
        });
      }
    }

    testWidgets('a title that just fills one line is cut, not wrapped', (
      tester,
    ) async {
      // Test glyphs are square: fourteen fill 196 of the 200.
      await pumpTitle(tester, 'abcdefg hijklm', maxLines: 2);
      expect(shown(tester), endsWith('…'));
      expect(tester.getSize(find.byType(TranslatingTitle)).height, 20);
    });
  });
}
