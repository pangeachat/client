import 'package:flutter/material.dart';

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shimmer/shimmer.dart';

import 'package:fluffychat/config/themes.dart';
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
      double width = 200,
      MediaQueryData settings = const MediaQueryData(),
    }) async {
      await pump(
        tester,
        MediaQuery(
          data: settings.copyWith(textScaler: TextScaler.linear(scale)),
          child: SizedBox(
            width: width,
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

    /// The icon is drawn inside the title's box, not clipped off its end.
    void expectIconDrawn(WidgetTester tester) {
      final box = tester.getRect(find.byType(TranslatingTitle));
      final mark = tester.getRect(icon);
      expect(box.contains(mark.topLeft), isTrue);
      expect(box.contains(mark.bottomRight), isTrue);
    }

    for (final MapEntry(key: name, value: settings) in {
      'letter spacing': const MediaQueryData(letterSpacingOverride: 6),
      'word spacing': const MediaQueryData(wordSpacingOverride: 40),
    }.entries) {
      testWidgets("the reader's own $name leaves the icon its room", (
        tester,
      ) async {
        // Whole without the setting, so only measuring with it cuts this.
        await pumpTitle(tester, 'ab cd ef gh', maxLines: 1, settings: settings);
        expectIconDrawn(tester);
      });
    }

    testWidgets('right to left, the icon ends a cut title at the left', (
      tester,
    ) async {
      const hebrew = 'להזמין ארוחת בוקר בבית קפה';
      await pump(
        tester,
        const Directionality(
          textDirection: TextDirection.rtl,
          child: SizedBox(
            width: 200,
            child: TranslatingTitle(hebrew, translating: true, maxLines: 1),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));
      expect(shown(tester), endsWith('…'));
      expectIconDrawn(tester);
      expect(
        tester.getCenter(icon).dx,
        lessThan(tester.getCenter(find.byType(TranslatingTitle)).dx),
      );
    });

    testWidgets(
      'right to left, a short title is whole at any fractional size',
      (tester) async {
        const short = 'תה חם';
        for (var size = 10.0; size < 16; size += 0.13) {
          await pump(
            tester,
            Directionality(
              textDirection: TextDirection.rtl,
              child: SizedBox(
                width: 200,
                child: TranslatingTitle(
                  short,
                  translating: true,
                  maxLines: 1,
                  style: TextStyle(fontSize: size, letterSpacing: 0.1),
                ),
              ),
            ),
          );
          await tester.pump(const Duration(milliseconds: 100));
          expect(shown(tester), short, reason: 'at size $size');
        }
      },
    );

    testWidgets('with no room for even an ellipsis the icon stands alone', (
      tester,
    ) async {
      await pumpTitle(tester, title, maxLines: 1, width: 24);
      expect(shown(tester), isEmpty);
      expectIconDrawn(tester);
    });

    testWidgets('a title that just fills one line is cut, not wrapped', (
      tester,
    ) async {
      // Test glyphs are square: fourteen fill 196 of the 200.
      await pumpTitle(tester, 'abcdefg hijklm', maxLines: 2);
      expect(shown(tester), endsWith('…'));
      expect(tester.getSize(find.byType(TranslatingTitle)).height, 20);
    });
  });

  for (final brightness in Brightness.values) {
    testWidgets('the dimmed title stays readable, ${brightness.name}', (
      tester,
    ) async {
      late ColorScheme scheme;
      await tester.pumpWidget(
        Builder(
          builder: (context) {
            final theme = FluffyThemes.buildTheme(context, brightness);
            scheme = theme.colorScheme;
            return MaterialApp(
              theme: theme,
              localizationsDelegates: L10n.localizationsDelegates,
              supportedLocales: L10n.supportedLocales,
              home: const Scaffold(
                body: TranslatingTitle(title, translating: true, maxLines: 2),
              ),
            );
          },
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));

      final dimmed = tester
          .widget<Shimmer>(find.byType(Shimmer))
          .gradient
          .colors
          .first;
      // The activity page's sheet, and the cards.
      for (final behind in [scheme.surface, scheme.surfaceContainer]) {
        final light = [dimmed, behind].map((c) => c.computeLuminance()).toList()
          ..sort();
        expect(
          (light.last + 0.05) / (light.first + 0.05),
          greaterThanOrEqualTo(4.5),
        );
      }
    });
  }
}
