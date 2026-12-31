import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/features/activity_sessions/activity_media_enum.dart';
import 'package:fluffychat/features/activity_sessions/activity_plan_model.dart';
import 'package:fluffychat/features/activity_sessions/activity_plan_request.dart';
import 'package:fluffychat/features/quests/repo/quest_repo.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/widgets/pulsing_glow.dart';
import 'package:fluffychat/routes/chat/chat_details/activity_suggestion_card.dart';
import 'package:fluffychat/routes/courses/course_objectives/activity_carousel.dart';
import 'package:fluffychat/routes/courses/course_objectives/objective_section_scroll_arrow.dart';
import 'package:fluffychat/routes/settings/settings_learning/language_level_type_enum.dart';

/// The course page's activity row as the Can-Do's place to act: Practice is
/// its first card, one card pulses as the suggested next step, the cards
/// sink under a press, and round arrows that fade at the row's ends scroll
/// it.
void main() {
  setUp(() {
    // The card's image widget reads Environment.cmsApi before deciding whether
    // to fetch, so dotenv has to be loaded even with no real image in play.
    dotenv.testLoad(mergeWith: {'CMS_API': 'https://cms.test.invalid'});
  });

  ActivityPlanModel plan(String id, String title) => ActivityPlanModel(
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
    title: title,
    learningObjective: 'Can introduce self.',
    instructions: '',
    vocab: const [],
    activityId: id,
    // A host outside AppConfig's image allowlist, so the card renders its
    // no-image fallback instead of reaching for the network.
    imageURL: 'https://images.test.invalid/$id.png',
  );

  List<QuestActivity> activities(int count) => [
    for (var i = 0; i < count; i++)
      QuestActivity(activityId: 'a$i', plan: plan('a$i', 'Activity $i')),
  ];

  late List<String> opened;
  late int practices;

  setUp(() {
    opened = [];
    practices = 0;
  });

  Future<void> pump(
    WidgetTester tester, {
    int count = 3,
    bool practice = true,
    bool glowPractice = false,
    String? glowActivityId,
    double width = 900.0,
    bool stillMotion = true,
    bool interactive = true,
    double edgeBleed = ActivityCarousel.defaultEdgeBleed,
    TextDirection textDirection = TextDirection.ltr,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        // Reduced motion stills the pulse, which would otherwise keep a frame
        // scheduled forever.
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: stillMotion),
          child: Directionality(textDirection: textDirection, child: child!),
        ),
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: width,
              child: ActivityCarousel(
                courseId: null,
                activities: activities(count),
                onTap: (a) => opened.add(a.activityId),
                onPractice: practice ? () => practices++ : null,
                practiceWordCount: 3,
                glowPractice: glowPractice,
                glowActivityId: glowActivityId,
                xpByActivity: (_) => 0,
                liveStateByActivity: (_) => (
                  state: null,
                  openSessions: 0,
                  participants: const <String>[],
                  openSlots: 0,
                ),
                availableParticipants: 10,
                cardWidth: 160.0,
                cardHeight: 220.0,
                interactive: interactive,
                edgeBleed: edgeBleed,
              ),
            ),
          ),
        ),
      ),
    );
    // The localizations' load, the row's first metrics, then the arrows'
    // fade.
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));
  }

  Finder practiceCard() => find.bySemanticsLabel('Practice, 3 words');

  List<PulsingGlow> pulsing(WidgetTester tester) => tester
      .widgetList<PulsingGlow>(find.byType(PulsingGlow))
      .where((glow) => glow.enabled)
      .toList();

  testWidgets('Practice leads the row as a card the size of an activity '
      'card', (tester) async {
    await pump(tester);
    final practice = tester.getRect(practiceCard());
    final first = tester.getRect(find.byType(ActivitySuggestionCard).first);
    expect(practice.right, lessThanOrEqualTo(first.left));
    expect(practice.width, first.width);
    expect(practice.top, first.top);
    expect(find.text('Practice'), findsOneWidget);

    await tester.tap(practiceCard());
    expect(practices, 1);
    expect(opened, isEmpty);
  });

  testWidgets('with no practice to offer, the row is its activities alone', (
    tester,
  ) async {
    await pump(tester, practice: false);
    expect(find.text('Practice'), findsNothing);
    expect(find.byType(ActivitySuggestionCard), findsNWidgets(3));
  });

  testWidgets('a screen reader presses Practice, which says how many words '
      'it drills', (tester) async {
    final semantics = tester.ensureSemantics();
    await pump(tester);
    final data = tester.getSemantics(practiceCard()).getSemanticsData();
    expect(data.flagsCollection.isButton, isTrue);
    expect(data.hasAction(SemanticsAction.tap), isTrue);
    tester.semantics.tap(find.semantics.byLabel('Practice, 3 words'));
    expect(practices, 1);
    semantics.dispose();
  });

  testWidgets('Practice is the row\'s first keyboard stop, and Enter opens '
      'it', (tester) async {
    await pump(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(practices, 1);

    // The arrow keys move on to the activities.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(opened, ['a0']);
  });

  testWidgets('exactly the card it is told to pulses', (tester) async {
    await pump(tester, glowActivityId: 'a1');
    expect(pulsing(tester), hasLength(1));
    expect(
      find.descendant(
        of: find.byWidget(pulsing(tester).single),
        matching: find.text('Activity 1'),
      ),
      findsOneWidget,
    );

    await pump(tester, glowPractice: true);
    expect(pulsing(tester), hasLength(1));
    expect(
      find.descendant(
        of: find.byWidget(pulsing(tester).single),
        matching: find.text('Practice'),
      ),
      findsOneWidget,
    );

    await pump(tester);
    expect(pulsing(tester), isEmpty);
  });

  group('the suggested next step', () {
    ActivityRowSuggestion step({
      bool interactive = true,
      bool canPractice = true,
      String? lead = 'a0',
      bool leadPlayed = false,
    }) => ActivityCarousel.suggestedStep(
      interactive: interactive,
      canPractice: canPractice,
      leadActivityId: lead,
      leadPlayed: leadPlayed,
    );

    test('is the lead activity while it is still to do or under way', () {
      final suggestion = step();
      expect(suggestion.activityId, 'a0');
      expect(suggestion.practice, isFalse);
    });

    test('is Practice once the lead activity has been played', () {
      final suggestion = step(leadPlayed: true);
      expect(suggestion.practice, isTrue);
      expect(suggestion.activityId, isNull);
    });

    test('is Practice when the Can-Do has no activity', () {
      final suggestion = step(lead: null);
      expect(suggestion.practice, isTrue);
      expect(suggestion.activityId, isNull);
    });

    test('is the played lead activity again where Practice is not offered', () {
      final suggestion = step(leadPlayed: true, canPractice: false);
      expect(suggestion.activityId, 'a0');
      expect(suggestion.practice, isFalse);
    });

    test('is nothing where nothing can be pressed', () {
      for (final suggestion in [
        step(interactive: false),
        step(interactive: false, leadPlayed: true),
        step(lead: null, canPractice: false),
      ]) {
        expect(suggestion.practice, isFalse);
        expect(suggestion.activityId, isNull);
      }
    });

    test('is never two cards at once', () {
      for (final interactive in [true, false]) {
        for (final canPractice in [true, false]) {
          for (final lead in ['a0', null]) {
            for (final leadPlayed in [true, false]) {
              final suggestion = step(
                interactive: interactive,
                canPractice: canPractice,
                lead: lead,
                leadPlayed: leadPlayed,
              );
              expect(
                suggestion.practice && suggestion.activityId != null,
                isFalse,
              );
            }
          }
        }
      }
    });
  });

  testWidgets('a card sinks onto its lip while pressed and springs back', (
    tester,
  ) async {
    await pump(tester);
    final card = find.byType(ActivitySuggestionCard).first;
    final rest = tester.getTopLeft(card).dy;

    final gesture = await tester.startGesture(tester.getCenter(card));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 150));
    expect(tester.getTopLeft(card).dy, greaterThan(rest));

    await gesture.up();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 150));
    expect(tester.getTopLeft(card).dy, rest);
    expect(opened, ['a0']);
  });

  group('hovering a card', () {
    /// The wash drawn over [card], as its opacity.
    double washOver(WidgetTester tester, Finder card) {
      final container = tester.widget<AnimatedContainer>(
        find.ancestor(of: card, matching: find.byType(AnimatedContainer)).first,
      );
      return (container.foregroundDecoration! as BoxDecoration).color!.a;
    }

    Future<TestGesture> hover(WidgetTester tester, Finder card) async {
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.addPointer(location: Offset.zero);
      await mouse.moveTo(tester.getCenter(card));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      return mouse;
    }

    testWidgets('washes over that card alone, and clears when the pointer '
        'leaves', (tester) async {
      await pump(tester);
      final first = find.byType(ActivitySuggestionCard).first;
      final second = find.byType(ActivitySuggestionCard).at(1);
      expect(washOver(tester, first), 0.0);

      final mouse = await hover(tester, first);
      expect(washOver(tester, first), greaterThan(0.0));
      expect(washOver(tester, second), 0.0);
      expect(washOver(tester, find.text('Practice')), 0.0);
      // Hovering moves nothing: the card sinks only under a press.
      final rest = tester.getTopLeft(first).dy;

      await mouse.moveTo(tester.getCenter(find.text('Practice')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(washOver(tester, first), 0.0);
      expect(washOver(tester, find.text('Practice')), greaterThan(0.0));
      expect(tester.getTopLeft(first).dy, rest);
    });

    testWidgets('leaves the card\'s focus, name and tap as they were', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await pump(tester);
      final before = tester
          .getSemantics(practiceCard())
          .getSemanticsData()
          .toString();
      await hover(tester, find.text('Practice'));
      expect(
        tester.getSemantics(practiceCard()).getSemanticsData().toString(),
        before,
      );
      await tester.tap(find.text('Practice'));
      expect(practices, 1);
      semantics.dispose();
    });

    testWidgets('a card that opens nothing has no wash to show', (
      tester,
    ) async {
      await pump(tester, interactive: false, practice: false);
      final first = find.byType(ActivitySuggestionCard).first;
      await hover(tester, first);
      expect(
        find.ancestor(of: first, matching: find.byType(AnimatedContainer)),
        findsNothing,
      );
    });
  });

  testWidgets('the first card rests at the row\'s own edge, and the row '
      'scrolls out into its holder\'s margin', (tester) async {
    await pump(tester, count: 12, edgeBleed: 24.0);
    final row = tester.getRect(find.byType(ActivityCarousel));
    expect(tester.getRect(practiceCard()).left, row.left);
    // The clip reaches the holder's edge, 24 beyond the row's own.
    final clip = tester.widget<ClipRect>(
      find
          .descendant(
            of: find.byType(ActivityCarousel),
            matching: find.byType(ClipRect),
          )
          .first,
    );
    expect(
      clip.clipper!.getClip(row.size),
      (Offset.zero & row.size).inflate(24.0),
    );

    await pump(tester, count: 12, textDirection: TextDirection.rtl);
    expect(
      tester.getRect(practiceCard()).right,
      tester.getRect(find.byType(ActivityCarousel)).right,
    );
  });

  group('the scroll arrows', () {
    Finder arrow(ArrowDirection direction) => find.byWidgetPredicate(
      (w) => w is ObjectiveSectionScrollArrow && w.direction == direction,
    );

    double opacityOf(WidgetTester tester, ArrowDirection direction) => tester
        .widget<FadeTransition>(
          find
              .ancestor(
                of: arrow(direction),
                matching: find.byType(FadeTransition),
              )
              .first,
        )
        .opacity
        .value;

    ScrollPosition position(WidgetTester tester) => tester
        .state<ScrollableState>(
          find.descendant(
            of: find.byType(ActivityCarousel),
            matching: find.byType(Scrollable),
          ),
        )
        .position;

    /// Scrolls to the row's end and lets both arrows settle there. The row
    /// builds its cards lazily, so its end is only known once it is reached.
    Future<void> settleAtEnd(WidgetTester tester) async {
      for (var i = 0; i < 4; i++) {
        position(tester).jumpTo(position(tester).maxScrollExtent);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pump(const Duration(milliseconds: 300));
      }
    }

    testWidgets('are round buttons floating over the row, shown only where '
        'there is more of it', (tester) async {
      await pump(tester, count: 12);
      expect(arrow(ArrowDirection.back), findsNothing);
      expect(arrow(ArrowDirection.forward), findsOneWidget);
      final forward = tester.widget<ObjectiveSectionScrollArrow>(
        arrow(ArrowDirection.forward),
      );
      expect(forward.floating, isTrue);
      final size = tester.getSize(
        find.descendant(
          of: arrow(ArrowDirection.forward),
          matching: find.byType(Container),
        ),
      );
      expect(size.width, size.height);
    });

    testWidgets('a row that fits shows none', (tester) async {
      await pump(tester, count: 2);
      expect(find.byType(ObjectiveSectionScrollArrow), findsNothing);
    });

    testWidgets('fade in as the row leaves an end and out as it reaches '
        'one', (tester) async {
      await pump(tester, count: 12);

      // Off the start: the back arrow fades in.
      await tester.tap(arrow(ArrowDirection.forward));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 320));
      await tester.pump(const Duration(milliseconds: 80));
      final rising = opacityOf(tester, ArrowDirection.back);
      expect(rising, greaterThan(0.0));
      expect(rising, lessThan(1.0));
      await tester.pump(const Duration(milliseconds: 300));
      expect(opacityOf(tester, ArrowDirection.back), 1.0);

      // To the end: the forward arrow fades out, then leaves the row.
      await settleAtEnd(tester);
      expect(arrow(ArrowDirection.forward), findsNothing);
      expect(arrow(ArrowDirection.back), findsOneWidget);

      // Off the end again: it is still fading out a moment after the row
      // comes back to it.
      position(tester).jumpTo(position(tester).pixels - 40.0);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 300));
      expect(opacityOf(tester, ArrowDirection.forward), 1.0);
      position(tester).jumpTo(position(tester).maxScrollExtent);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 80));
      final falling = opacityOf(tester, ArrowDirection.forward);
      expect(falling, greaterThan(0.0));
      expect(falling, lessThan(1.0));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 300));
      expect(arrow(ArrowDirection.forward), findsNothing);
    });

    testWidgets('a fading-out arrow takes no taps, so it never scrolls the '
        'row from under the card it covered', (tester) async {
      await pump(tester, count: 12);
      await settleAtEnd(tester);
      // The back arrow fades out as the row returns to its start.
      position(tester).jumpTo(0.0);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 80));
      expect(opacityOf(tester, ArrowDirection.back), lessThan(1.0));
      await tester.tap(arrow(ArrowDirection.back), warnIfMissed: false);
      await tester.pump(const Duration(milliseconds: 80));
      // The tap went through it to Practice, the card beneath.
      expect(practices, 1);
    });

    testWidgets('each scrolls the row by one card', (tester) async {
      await pump(tester, count: 12);
      await tester.tap(arrow(ArrowDirection.forward));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      expect(position(tester).pixels, 160.0 + 16.0);
      await tester.tap(arrow(ArrowDirection.back));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      expect(position(tester).pixels, 0.0);
    });
  });
}
