import 'package:flutter/material.dart';

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/features/activity_sessions/activity_media_enum.dart';
import 'package:fluffychat/features/activity_sessions/activity_plan_model.dart';
import 'package:fluffychat/features/activity_sessions/activity_plan_request.dart';
import 'package:fluffychat/features/discussions/discussion_standing.dart';
import 'package:fluffychat/features/quests/models/quest_activity_card.dart';
import 'package:fluffychat/features/quests/repo/quest_repo.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/widgets/translating_label.dart';
import 'package:fluffychat/routes/courses/course_objectives/activity_carousel.dart';
import 'package:fluffychat/routes/courses/course_objectives/discussion_card.dart';
import 'package:fluffychat/routes/settings/settings_learning/language_level_type_enum.dart';
import 'package:fluffychat/routes/world/world_map_activity_card.dart';
import 'package:fluffychat/routes/world/world_map_ranking.dart';

/// An activity card whose text is still the original says it is being
/// translated, under its title: on the map, on the course page, and on a
/// discussion's card (pangeachat/2-step-choreographer#3104).
void main() {
  // The card's photo reads the CMS origin out of the environment.
  setUpAll(() => dotenv.testLoad(mergeWith: {}));

  // Two lines on every card, the least room the label ever has.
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

  for (final MapEntry(key: name, value: build) in cards.entries) {
    for (final width in [390.0, 1280.0]) {
      testWidgets('$name says so while pending, under its title, and not after '
          '(${width.toInt()} wide)', (tester) async {
        await pump(tester, build(true), width: width);
        await tester.pump(const Duration(milliseconds: 100));

        final label = find.byType(TranslatingLabel);
        expect(label, findsOneWidget);
        expect(find.text('Translating…'), findsOneWidget);
        expect(
          find.descendant(
            of: label,
            matching: find.byType(CircularProgressIndicator),
          ),
          findsOneWidget,
        );
        // The original title stays, whole, with the label clear of it.
        final titleBox = tester.renderObject<RenderBox>(find.text(title));
        expect(
          titleBox.size.height,
          titleBox.getMaxIntrinsicHeight(titleBox.size.width),
        );
        expect(
          tester.getTopLeft(label).dy,
          greaterThanOrEqualTo(tester.getBottomLeft(find.text(title)).dy),
        );
        expect(tester.takeException(), isNull);

        await pump(tester, build(false), width: width);
        await tester.pump(const Duration(milliseconds: 100));
        expect(label, findsNothing);
        expect(find.text(title), findsOneWidget);

        // Let the photo's failed load run out its retry timer.
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(seconds: 30));
      });
    }
  }

  testWidgets('the label sits right under a one-line title too', (
    tester,
  ) async {
    const short = 'Asking the way';
    await pump(tester, mapCard(translating: true, plan: planTitled(short)));
    await tester.pump(const Duration(milliseconds: 100));

    expect(
      tester.getTopLeft(find.byType(TranslatingLabel)).dy,
      tester.getBottomLeft(find.text(short)).dy,
    );

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 30));
  });
}
