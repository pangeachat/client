import 'dart:ui' show PointerDeviceKind, Tristate;

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:shimmer/shimmer.dart';

import 'package:fluffychat/features/activity_sessions/activity_media_enum.dart';
import 'package:fluffychat/features/activity_sessions/activity_plan_model.dart';
import 'package:fluffychat/features/activity_sessions/activity_plan_request.dart';
import 'package:fluffychat/features/analytics/construct_use_type_enum.dart';
import 'package:fluffychat/features/quests/models/learning_objective_model.dart';
import 'package:fluffychat/features/quests/quest_progression_resolver.dart';
import 'package:fluffychat/features/quests/repo/quest_repo.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/widgets/focus_ring_tap_target.dart';
import 'package:fluffychat/routes/courses/course_objectives/mission_card.dart';
import 'package:fluffychat/routes/courses/course_objectives/mission_card_skeleton.dart';
import 'package:fluffychat/routes/courses/course_objectives/mission_pacing.dart';
import 'package:fluffychat/routes/courses/course_objectives/mission_xp_bar.dart';
import 'package:fluffychat/routes/courses/course_objectives/mission_xp_kinds_card.dart';
import 'package:fluffychat/routes/courses/course_objectives/rounded_mark.dart';
import 'package:fluffychat/routes/settings/settings_learning/language_level_type_enum.dart';
import 'package:fluffychat/widgets/goal_diamond.dart';
import '../audio_players_stub.dart';

/// The course page's Can-Do card (#9420, #9559): its statement, the dates it
/// runs at the line's end and one thin XP bar, which together are one button
/// that opens the Can-Do's summary (the teacher's note, the dates in full, the
/// bar and its XP by kind), and the Can-Do's activities.
void main() {
  setUpAll(AudioPlayersStub.install);
  tearDownAll(AudioPlayersStub.uninstall);

  ActivityPlanModel plan(String id, List<String> words) => ActivityPlanModel(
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
    title: id,
    learningObjective: '',
    instructions: '',
    vocab: [for (final w in words) Vocab(lemma: w, pos: 'NOUN')],
    activityId: id,
  );

  // "Casa" and "casa" are one word: the count is per lemma, case-folded.
  final group = QuestObjectiveGroup(
    objective: const LearningObjective(id: 'lo-1', objective: 'Can greet.'),
    activities: [
      QuestActivity(activityId: 'a1', plan: plan('a1', ['casa', 'hola'])),
      QuestActivity(activityId: 'a2', plan: plan('a2', ['Casa', 'adiós'])),
    ],
  );

  Future<void> pump(
    WidgetTester tester, {
    VoidCallback? onDetails,
    MissionPacing? pacing,
    Widget? activities,
    bool loading = false,
    String? languageTargetId,
    MissionProgress? progress = const MissionProgress(
      breakdown: MissionXpBreakdown(chat: 200, goals: 200),
      threshold: 1000,
    ),
    TextDirection textDirection = TextDirection.ltr,
    double width = 800.0,
  }) async {
    tester.view.physicalSize = Size(width, 600.0);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: true),
          child: Directionality(textDirection: textDirection, child: child!),
        ),
        home: Scaffold(
          body: SingleChildScrollView(
            child: MissionCard(
              group: QuestObjectiveGroup(
                objective: group.objective,
                activities: group.activities,
                pacing: pacing,
              ),
              onDetails: onDetails,
              progress: progress,
              activities: activities,
              loading: loading,
              languageTargetId: languageTargetId,
            ),
          ),
        ),
      ),
    );
    // The shimmer runs until progress lands, so a loading card never
    // settles: pump past the localizations' load instead.
    loading
        ? await tester.pump(const Duration(milliseconds: 100))
        : await tester.pumpAndSettle();
  }

  /// The summary button's accessible name, for 400 conversation XP.
  const summaryLabel = 'Can greet., 400 of 1,000 XP toward this Can-Do';

  /// The card's own bar: the summary draws a second one.
  Finder cardBar() => find.descendant(
    of: find.byType(MissionCard),
    matching: find.byType(MissionXpBar),
  );

  /// The bar's one fill.
  Finder fill() =>
      find.descendant(of: cardBar(), matching: find.byType(DecoratedBox));

  /// The one button the statement, its dates and the bar make.
  Finder summaryButton() => find.descendant(
    of: find.byType(MissionCard),
    matching: find.byType(FocusRingTapTarget),
  );

  /// The Can-Do's summary, open as a dialog.
  final summary = find.byType(MissionXpKindsCard);
  Finder inSummary(Finder finder) =>
      find.descendant(of: summary, matching: finder);

  Future<void> openSummary(WidgetTester tester) async {
    await tester.tap(summaryButton());
    await tester.pumpAndSettle();
  }

  Future<void> closeSummary(WidgetTester tester) async {
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
  }

  final pacing = MissionPacing(
    note: 'Lesson 6',
    startAt: DateTime.utc(2026, 12, 28, 17),
    dueAt: DateTime.utc(2027, 1, 8, 22),
    timeZone: 'America/New_York',
  );

  testWidgets('names the Can-Do, with no number on the page', (tester) async {
    await pump(tester);
    expect(find.text('Can greet.'), findsOneWidget);
    expect(find.textContaining(RegExp(r'\d')), findsNothing);
  });

  testWidgets('the statement, its dates and the bar are one button named by '
      'the Can-Do and its XP, and its summary leads to the detail page', (
    tester,
  ) async {
    var opened = 0;
    await pump(tester, onDetails: () => opened++);
    expect(find.bySemanticsLabel(summaryLabel), findsOneWidget);
    expect(summary, findsNothing);

    // A press anywhere on it opens the summary, not the detail page.
    for (final part in [find.text('Can greet.'), cardBar()]) {
      await tester.tapAt(tester.getCenter(part));
      await tester.pumpAndSettle();
      expect(opened, 0);
      expect(summary, findsOneWidget);
      await closeSummary(tester);
      expect(summary, findsNothing);
    }

    await openSummary(tester);
    // No wider than the dialog's width.
    expect(
      tester.getSize(summary).width,
      lessThanOrEqualTo(MissionXpKindsCard.dialogWidth),
    );
    // The header: close at the start, the Can-Do in the middle, its own page
    // at the end.
    final close = tester.getRect(find.byTooltip('Close'));
    final title = tester.getRect(inSummary(find.text('Can greet.')));
    final expand = tester.getRect(find.byTooltip('Open Can-Do page'));
    expect(close.right, lessThanOrEqualTo(title.left));
    expect(title.right, lessThanOrEqualTo(expand.left));
    expect(inSummary(find.byIcon(Icons.open_in_full)), findsOneWidget);
    expect(inSummary(find.text('Conversation')), findsOneWidget);
    expect(inSummary(find.text('Practice exercises')), findsOneWidget);
    expect(inSummary(find.text('Communicative goals')), findsOneWidget);
    expect(inSummary(find.text('400 / 1,000 XP')), findsOneWidget);
    // The summary's own bar, as far along as the card's.
    expect(
      tester
          .widget<MissionXpBar>(inSummary(find.byType(MissionXpBar)))
          .fraction,
      tester.widget<MissionXpBar>(cardBar()).fraction,
    );

    await tester.tap(find.byTooltip('Open Can-Do page'));
    await tester.pumpAndSettle();
    expect(opened, 1);
    expect(summary, findsNothing);
  });

  testWidgets('the summary closes by its X or a press outside it without '
      'opening the detail page, and offers no way on where there is none', (
    tester,
  ) async {
    var opened = 0;
    await pump(tester, onDetails: () => opened++);
    await openSummary(tester);
    await closeSummary(tester);
    expect(summary, findsNothing);
    expect(opened, 0);

    await openSummary(tester);
    expect(summary, findsOneWidget);
    await tester.tapAt(const Offset(5.0, 5.0));
    await tester.pumpAndSettle();
    expect(summary, findsNothing);
    expect(opened, 0);

    // A course whose detail page can't be opened still shows its summary.
    await pump(tester);
    await openSummary(tester);
    expect(summary, findsOneWidget);
    expect(find.byTooltip('Open Can-Do page'), findsNothing);
    expect(find.byIcon(Icons.open_in_full), findsNothing);
    expect(find.byTooltip('Close'), findsOneWidget);
  });

  testWidgets('the summary\'s last line is the XP over the XP asked for, '
      'finished or not, read aloud as a sentence, and this Can-Do\'s stars', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    Future<void> open(MissionProgress progress) async {
      await pump(tester, progress: progress);
      await openSummary(tester);
    }

    await open(
      const MissionProgress(
        breakdown: MissionXpBreakdown(chat: 13),
        threshold: 1000,
      ),
    );
    expect(inSummary(find.text('13 / 1,000 XP')), findsOneWidget);
    // A screen reader hears the sentence in place of the slash.
    final spoken = tester.widget<Semantics>(
      find
          .ancestor(
            of: find.text('13 / 1,000 XP'),
            matching: find.byType(Semantics),
          )
          .first,
    );
    expect(spoken.properties.label, '13 of 1,000 XP toward this Can-Do');
    expect(spoken.excludeSemantics, isTrue);
    expect(inSummary(find.textContaining('toward')), findsNothing);
    // The stars close the same line, with a star after the count.
    final xp = tester.getRect(inSummary(find.text('13 / 1,000 XP')));
    final stars = tester.getRect(inSummary(find.text('0 / 1')));
    final star = tester.getRect(inSummary(find.byType(RoundedMark)));
    expect(stars.center.dy, closeTo(xp.center.dy, 4.0));
    expect(xp.right, lessThanOrEqualTo(stars.left));
    expect(stars.right, lessThanOrEqualTo(star.left));
    // It is the last line: under every kind of XP.
    expect(
      xp.top,
      greaterThanOrEqualTo(
        tester.getRect(inSummary(find.text('Grammar'))).bottom,
      ),
    );
    await closeSummary(tester);

    // Finished: thousands separators kept, and no "Completed" before it.
    await open(
      const MissionProgress(
        breakdown: MissionXpBreakdown(chat: 2000, practice: 655),
        threshold: 1000,
      ),
    );
    expect(inSummary(find.text('2,655 / 1,000 XP')), findsOneWidget);
    expect(inSummary(find.textContaining('Completed')), findsNothing);
    expect(inSummary(find.textContaining('toward')), findsNothing);
    await closeSummary(tester);

    semantics.dispose();
  });

  testWidgets('the summary counts this Can-Do\'s stars out of those its '
      'course asks for', (tester) async {
    for (final (:xp, :asked, :best, :saved, :xpText, :starsText, :spoken) in [
      (
        xp: 21,
        asked: 1000,
        best: 0,
        saved: false,
        xpText: '21 / 1,000 XP',
        starsText: '0 / 1',
        spoken: '0 of 1 stars earned',
      ),
      (
        xp: 1000,
        asked: 1000,
        best: 0,
        saved: false,
        xpText: '1,000 / 1,000 XP',
        starsText: '1 / 1',
        spoken: '1 of 1 stars earned',
      ),
      (
        xp: 21,
        asked: 4000,
        best: 0,
        saved: false,
        xpText: '21 / 4,000 XP',
        starsText: '0 / 4',
        spoken: '0 of 4 stars earned',
      ),
      // Past what the course asks, both numbers keep counting.
      (
        xp: 2655,
        asked: 1000,
        best: 0,
        saved: false,
        xpText: '2,655 / 1,000 XP',
        starsText: '2 / 1',
        spoken: '2 of 1 stars earned',
      ),
      // An earned star is kept when the XP drops.
      (
        xp: 900,
        asked: 2000,
        best: 1100,
        saved: false,
        xpText: '900 / 2,000 XP',
        starsText: '1 / 2',
        spoken: '1 of 2 stars earned',
      ),
      (
        xp: 1200,
        asked: 3000,
        best: 2100,
        saved: true,
        xpText: '1,200 / 3,000 XP',
        starsText: '2 / 3',
        spoken: '2 of 3 stars earned',
      ),
    ]) {
      await pump(
        tester,
        progress: MissionProgress(
          breakdown: MissionXpBreakdown(chat: xp),
          threshold: asked,
          recordedBest: best,
          saved: saved,
        ),
      );
      await openSummary(tester);
      expect(inSummary(find.text(xpText)), findsOneWidget);
      final stars = inSummary(find.text(starsText));
      expect(stars, findsOneWidget, reason: xpText);
      expect(tester.widget<Text>(stars).semanticsLabel, spoken);
      await closeSummary(tester);
    }
  });

  testWidgets('progress saved for a course in another language shows its '
      'own totals and none of the current language\'s finer splits', (
    tester,
  ) async {
    await pump(
      tester,
      progress: const MissionProgress(
        breakdown: MissionXpBreakdown(chat: 100, speaking: 40, practice: 60),
        threshold: 1000,
        saved: true,
      ),
    );
    await openSummary(tester);
    // Spoken XP is one row, and practice is its heading alone.
    expect(inSummary(find.text('Speaking')), findsOneWidget);
    for (final split in [
      'Voice messages',
      'Voice/video calls',
      'Listening',
      'Vocab',
      'Grammar',
    ]) {
      expect(inSummary(find.text(split)), findsNothing, reason: split);
    }
    expect(inSummary(find.text('200 / 1,000 XP')), findsOneWidget);
  });

  testWidgets('each kind of XP is led by the level page\'s mark for it, not '
      'a coloured dot', (tester) async {
    await pump(tester);
    await openSummary(tester);
    final card = summary;

    /// The mark leading the row named [name].
    Finder markOf(String name) => find.descendant(
      of: find.ancestor(of: find.text(name), matching: find.byType(Row)).first,
      matching: find.byWidgetPredicate((w) => w is Icon || w is GoalDiamond),
    );

    final icons = {
      'Text messaging': ConstructUseTypeEnum.wa.icon,
      'Voice messages': ConstructUseTypeEnum.pvm.icon,
      'Voice/video calls': ConstructUseTypeEnum.pvc.icon,
      'Speaking': ConstructUseTypeEnum.corRA.icon,
      'Listening': ConstructUseTypeEnum.corWL.icon,
      'Vocab': ConstructUseTypeEnum.corL.icon,
      'Grammar': ConstructUseTypeEnum.corM.icon,
    };
    final context = tester.element(card);
    final iconColor = Theme.of(context).colorScheme.onSurfaceVariant;
    final lefts = <double>{};
    for (final MapEntry(key: name, value: icon) in icons.entries) {
      final mark = markOf(name);
      expect(mark, findsOneWidget, reason: name);
      final drawn = tester.widget<Icon>(mark);
      expect(drawn.icon, icon, reason: name);
      // One size and the usual icon colour down the column.
      expect(drawn.size, 16.0, reason: name);
      expect(drawn.color, iconColor, reason: name);
      lefts.add(tester.getRect(mark).left);
    }
    // A goal met is the level page's diamond.
    final goal = markOf('Communicative goals');
    expect(tester.widget(goal), isA<GoalDiamond>());
    expect(tester.getSize(goal), const Size.square(16.0));
    lefts.add(tester.getRect(goal).left);
    // One column, where the dots were.
    expect(lefts, hasLength(1));

    // No dot is left.
    expect(
      find.descendant(
        of: card,
        matching: find.byWidgetPredicate(
          (w) =>
              w is Container &&
              w.decoration is BoxDecoration &&
              (w.decoration! as BoxDecoration).shape == BoxShape.circle,
        ),
      ),
      findsNothing,
    );
  });

  testWidgets('the Can-Do\'s line and its bar start at the card\'s own edge, '
      'either direction', (tester) async {
    for (final direction in TextDirection.values) {
      final rtl = direction == TextDirection.rtl;
      double leading(Finder finder) {
        final rect = tester.getRect(finder);
        return rtl ? rect.right : rect.left;
      }

      double trailing(Finder finder) {
        final rect = tester.getRect(finder);
        return rtl ? rect.left : rect.right;
      }

      // The name leads the line, with dates on it or without.
      await pump(tester, pacing: pacing, textDirection: direction);
      final edge = leading(find.byType(MissionCard));
      expect(leading(find.text('Can greet.')), edge);
      expect(leading(find.byType(MissionXpBar)), edge);
      // The dates close the line, at the card's far edge.
      expect(
        trailing(find.byType(MissionDueChip)),
        trailing(find.byType(MissionCard)),
      );

      await pump(tester, textDirection: direction);
      expect(leading(find.text('Can greet.')), edge);
      expect(leading(find.byType(MissionXpBar)), edge);
    }
  });

  testWidgets('hovering the Can-Do\'s button washes it and shows no card; '
      'the XP by kind is in its summary', (tester) async {
    await pump(tester);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(tester.getCenter(cardBar()));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    // No tooltip over the bar any more.
    expect(summary, findsNothing);
    expect(find.byType(Tooltip), findsNothing);
    // The hover effect is the button's wash, which reaches past the lines
    // and leaves them where they were.
    final button = tester.widget<FocusRingTapTarget>(summaryButton());
    expect(button.hoverColor, isNotNull);
    expect(button.hoverColor!.a, greaterThan(0.0));
    final wash = tester.getRect(summaryButton());
    final card = tester.getRect(find.byType(MissionCard));
    expect(wash.left, lessThan(card.left));
    expect(wash.right, greaterThan(card.right));
    expect(
      wash.top,
      lessThanOrEqualTo(tester.getRect(find.text('Can greet.')).top),
    );
    expect(wash.bottom, greaterThanOrEqualTo(tester.getRect(cardBar()).bottom));

    await mouse.moveTo(Offset.zero);
    await openSummary(tester);
    // Both groups and each group's four kinds.
    for (final name in [
      'Conversation',
      'Communicative goals',
      'Text messaging',
      'Voice messages',
      'Voice/video calls',
      'Practice exercises',
      'Speaking',
      'Listening',
      'Vocab',
      'Grammar',
    ]) {
      expect(inSummary(find.text(name)), findsOneWidget, reason: name);
    }
  });

  testWidgets('the bar is one thin fill for the whole total, with no icons '
      'and no split by source', (tester) async {
    MissionProgress split(int chat, int practice) => MissionProgress(
      breakdown: MissionXpBreakdown(chat: chat, practice: practice),
      threshold: 1000,
    );
    MissionXpBar bar() => tester.widget(find.byType(MissionXpBar));

    await pump(tester, progress: split(500, 200));
    expect(tester.getSize(find.byType(MissionXpBar)).height, 10.0);
    expect(MissionXpBar.height, 10.0);
    expect(bar().fraction, closeTo(0.7, 1e-9));
    expect(fill(), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(MissionXpBar),
        matching: find.byType(Icon),
      ),
      findsNothing,
    );
    // The fill's length is the total's share of the track, inside its rim.
    final track = tester.getRect(find.byType(MissionXpBar));
    final filled = tester.getRect(fill());
    expect(filled.width, closeTo(0.7 * track.width - 3.0, 0.01));
    expect(filled.left, greaterThan(track.left));
    expect(filled.top, greaterThan(track.top));
    expect(filled.bottom, lessThan(track.bottom));

    // The same total from one source draws the same bar.
    await pump(tester, progress: split(700, 0));
    expect(bar().fraction, closeTo(0.7, 1e-9));
    expect(tester.getRect(fill()).width, filled.width);

    // No XP: a dot of the fill at the bar's start, as wide as it is tall,
    // says what the bar is and that the rest is unfilled.
    await pump(tester, progress: split(0, 0));
    expect(fill(), findsOneWidget);
    final dot = tester.getRect(fill());
    final empty = tester.getRect(find.byType(MissionXpBar));
    expect(dot.width, closeTo(dot.height, 0.01));
    expect(dot.left - empty.left, closeTo(1.5, 0.01));
    expect(dot.width, lessThan(empty.width / 10));
  });

  testWidgets('the card has no arrows of its own: the stars step between '
      'Can-Dos', (tester) async {
    await pump(tester, pacing: pacing, onDetails: () {});
    expect(find.byType(RoundedMark), findsNothing);
    expect(find.byTooltip('Previous'), findsNothing);
    expect(find.byTooltip('Next'), findsNothing);
  });

  testWidgets('right to left, the bar fills from the right and the line '
      'runs from the right', (tester) async {
    await pump(
      tester,
      pacing: pacing,
      progress: const MissionProgress(
        breakdown: MissionXpBreakdown(chat: 400, practice: 300),
        threshold: 1000,
      ),
      textDirection: TextDirection.rtl,
    );
    final track = tester.getRect(find.byType(MissionXpBar));
    final filled = tester.getRect(fill());
    expect(track.right - filled.right, closeTo(1.5, 0.01));
    expect(filled.left, greaterThan(track.center.dx - track.width / 2 + 10));

    double x(Finder finder) => tester.getCenter(finder).dx;
    // The name is rightmost, and the dates are at the line's end.
    expect(
      x(find.text('Can greet.')),
      greaterThan(x(find.byType(MissionDueChip))),
    );
    expect(find.text('Details'), findsNothing);
    final card = tester.getRect(find.byType(MissionCard));
    expect(tester.getRect(find.text('Can greet.')).right, card.right);
    expect(tester.getRect(find.byType(MissionDueChip)).left, card.left);
  });

  testWidgets('with no progress to tell, the bar is not a nameless button', (
    tester,
  ) async {
    var opened = 0;
    await pump(tester, onDetails: () => opened++, progress: null);
    await tester.tap(find.byType(MissionXpBar), warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(find.byType(MissionXpKindsCard), findsNothing);
    expect(opened, 0);
    await tester.tap(find.text('Can greet.'));
    expect(opened, 1);
  });

  testWidgets('the name leads the Can-Do\'s line, the dates close the line '
      'as a range, and the bar sits below', (tester) async {
    await pump(tester, pacing: pacing);
    // A range in the course's zone, never framed as a due date.
    expect(
      find.textContaining('Dec 28-Jan 8', findRichText: true),
      findsOneWidget,
    );
    expect(find.textContaining('Due', findRichText: true), findsNothing);

    final dates = tester.getRect(find.byType(MissionDueChip));
    final statement = tester.getRect(find.text('Can greet.'));
    final bar = tester.getRect(find.byType(MissionXpBar));
    final card = tester.getRect(find.byType(MissionCard));
    expect(statement.left, card.left);
    expect(statement.right, lessThanOrEqualTo(dates.left));
    expect(dates.right, card.right);
    // Nothing of its own to press between the name and the dates.
    expect(find.text('Details'), findsNothing);
    expect(find.byType(TextButton), findsNothing);
    // No rule divides the line.
    expect(
      find.descendant(
        of: find.byType(MissionCard),
        matching: find.byWidgetPredicate(
          (w) => w is Container && w.constraints?.maxWidth == 1.0,
        ),
      ),
      findsNothing,
    );
    // One line: the two overlap vertically.
    expect(dates.center.dy, closeTo(statement.center.dy, 4.0));
    expect(bar.top, greaterThanOrEqualTo(statement.bottom));
  });

  testWidgets('the summary writes the dates out in full, between the note '
      'and the bar', (tester) async {
    await pump(tester, pacing: pacing);
    await openSummary(tester);
    final full = inSummary(
      find.textContaining(
        'Monday, December 28 – Friday, January 8',
        findRichText: true,
      ),
    );
    expect(full, findsOneWidget);
    expect(inSummary(find.byType(MissionDueChip)), findsNothing);
    expect(
      inSummary(find.textContaining('Due', findRichText: true)),
      findsNothing,
    );
    final dates = tester.getRect(full);
    expect(
      dates.top,
      greaterThanOrEqualTo(
        tester.getRect(inSummary(find.text('Lesson 6'))).bottom,
      ),
    );
    expect(
      tester.getRect(inSummary(find.byType(MissionXpBar))).top,
      greaterThanOrEqualTo(dates.bottom),
    );
    await closeSummary(tester);

    // With no start known, the end date alone.
    await pump(
      tester,
      pacing: MissionPacing(
        dueAt: DateTime.utc(2027, 1, 8, 22),
        timeZone: 'America/New_York',
      ),
    );
    await openSummary(tester);
    expect(
      inSummary(find.textContaining('Friday, January 8', findRichText: true)),
      findsOneWidget,
    );
    expect(
      inSummary(find.textContaining('–', findRichText: true)),
      findsNothing,
    );
    await closeSummary(tester);

    // With no dates, none in the summary.
    await pump(tester, pacing: const MissionPacing(note: 'Lesson 6'));
    await openSummary(tester);
    expect(inSummary(find.byIcon(Icons.event)), findsNothing);
    expect(inSummary(find.text('Lesson 6')), findsOneWidget);
  });

  testWidgets('with no start known, the line shows the end date alone', (
    tester,
  ) async {
    await pump(
      tester,
      pacing: MissionPacing(
        dueAt: DateTime.utc(2027, 1, 8, 22),
        timeZone: 'America/New_York',
      ),
    );
    expect(find.textContaining('Jan 8', findRichText: true), findsOneWidget);
    expect(find.textContaining('-', findRichText: true), findsNothing);
  });

  testWidgets('with no date, the name starts the line', (tester) async {
    await pump(tester, pacing: const MissionPacing(note: 'Lesson 6'));
    expect(find.byType(MissionDueChip), findsNothing);
    expect(find.text('Can greet.'), findsOneWidget);
    // The note is the summary's, with nothing on the card to open it.
    expect(find.text('Details'), findsNothing);
    expect(find.text('Lesson 6'), findsNothing);
  });

  testWidgets('the teacher\'s note is not on the card: the summary shows it '
      'in full, under the Can-Do and above the dates, the bar and the XP by '
      'kind', (tester) async {
    final long = List.filled(40, 'Read chapter six before class.').join(' ');
    await pump(
      tester,
      pacing: MissionPacing(
        note: long,
        startAt: pacing.startAt,
        dueAt: pacing.dueAt,
        timeZone: pacing.timeZone,
      ),
    );
    // No note, no word to open it and no note icon on the card.
    expect(find.text(long), findsNothing);
    expect(find.text('Details'), findsNothing);
    expect(find.byIcon(Icons.notes), findsNothing);
    expect(find.byType(MissionNoteLine), findsNothing);

    await openSummary(tester);
    // The whole note, with no "Show more" to press.
    expect(inSummary(find.text(long)), findsOneWidget);
    expect(
      tester
          .widget<MissionNoteLine>(inSummary(find.byType(MissionNoteLine)))
          .full,
      isTrue,
    );
    expect(tester.widget<Text>(find.text(long)).maxLines, isNull);
    expect(find.text('Show more'), findsNothing);

    final title = tester.getRect(inSummary(find.text('Can greet.')));
    final note = tester.getRect(inSummary(find.text(long)));
    final dates = tester.getRect(inSummary(find.byIcon(Icons.event)));
    final bar = tester.getRect(inSummary(find.byType(MissionXpBar)));
    final kinds = tester.getRect(inSummary(find.text('Conversation')));
    expect(note.top, greaterThanOrEqualTo(title.bottom));
    expect(dates.top, greaterThanOrEqualTo(note.bottom));
    expect(bar.top, greaterThanOrEqualTo(dates.bottom));
    expect(kinds.top, greaterThanOrEqualTo(bar.bottom));

    // The note is one size below the Can-Do's name.
    final context = tester.element(summary);
    final textTheme = Theme.of(context).textTheme;
    expect(
      tester.widget<Text>(find.text(long)).style?.fontSize,
      textTheme.bodyMedium?.fontSize,
    );
    expect(
      textTheme.bodyMedium!.fontSize!,
      lessThan(textTheme.titleMedium!.fontSize!),
    );
  });

  // A card with no progress (a preview) has no summary to open, so it keeps
  // Details for the teacher's note.
  testWidgets('with no progress to open a summary on, Details opens the '
      'teacher\'s note under the line and closes it, growing over time', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await pump(tester, pacing: pacing, progress: null);
    expect(find.byType(FocusRingTapTarget), findsNothing);
    expect(find.text('Lesson 6'), findsNothing);
    expect(
      tester.getSemantics(find.text('Details')),
      isSemantics(isButton: true, isExpanded: false, hasExpandedState: true),
    );
    final closedBarTop = tester.getRect(find.byType(MissionXpBar)).top;
    await tester.tap(find.text('Details'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    final midway = tester.getRect(find.byType(MissionXpBar)).top;
    await tester.pumpAndSettle();
    final open = tester.getRect(find.byType(MissionXpBar)).top;
    expect(midway, greaterThan(closedBarTop));
    expect(midway, lessThan(open));
    expect(
      tester.getSemantics(find.text('Details')),
      isSemantics(isButton: true, isExpanded: true, hasExpandedState: true),
    );
    final statement = tester.getRect(find.text('Can greet.'));
    final note = tester.getRect(find.text('Lesson 6'));
    expect(note.top, greaterThanOrEqualTo(statement.bottom));
    expect(open, greaterThanOrEqualTo(note.bottom));

    await tester.tap(find.text('Details'));
    await tester.pumpAndSettle();
    expect(find.text('Lesson 6'), findsNothing);
    expect(tester.getRect(find.byType(MissionXpBar)).top, closedBarTop);
    semantics.dispose();
  });

  testWidgets('Details worked by keyboard keeps the focus, and another '
      'Can-Do\'s note starts closed', (tester) async {
    var step = 1;
    late StateSetter restep;
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: true),
          child: child!,
        ),
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) {
              restep = setState;
              return MissionCard(
                group: QuestObjectiveGroup(
                  objective: LearningObjective(
                    id: 'lo-$step',
                    objective: 'Can-Do $step.',
                  ),
                  activities: group.activities,
                  // The same words each week must not hold the note open.
                  pacing: const MissionPacing(note: 'Read the chapter'),
                ),
                progress: null,
              );
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    Focus.of(tester.element(find.text('Details'))).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.text('Read the chapter'), findsOneWidget);
    // The control that was pressed is still the focused one.
    expect(
      Focus.of(tester.element(find.text('Details'))).hasPrimaryFocus,
      isTrue,
    );

    restep(() => step++);
    await tester.pumpAndSettle();
    expect(find.text('Can-Do 2.'), findsOneWidget);
    expect(find.text('Read the chapter'), findsNothing);
    expect(find.text('Details'), findsOneWidget);
  });

  testWidgets('the Can-Do\'s named button tells a screen reader it has '
      'focus, and opens the summary from the keyboard', (tester) async {
    final semantics = tester.ensureSemantics();
    await pump(tester, onDetails: () {});
    final node = find.bySemanticsLabel(summaryLabel);
    SemanticsData data() => tester.getSemantics(node).getSemanticsData();
    expect(data().hasAction(SemanticsAction.tap), isTrue);
    expect(data().flagsCollection.isButton, isTrue);
    expect(data().flagsCollection.isFocused, Tristate.isFalse);
    // One node: the lines under the button add no names of their own.
    expect(find.bySemanticsLabel('Can greet.'), findsNothing);
    Focus.of(
      tester.element(
        find.descendant(of: summaryButton(), matching: find.byType(FocusRing)),
      ),
    ).requestFocus();
    await tester.pumpAndSettle();
    expect(data().flagsCollection.isFocused, Tristate.isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(summary, findsOneWidget);
    semantics.dispose();
  });

  testWidgets('no note, no Details', (tester) async {
    await pump(tester);
    expect(find.text('Details'), findsNothing);
    expect(find.byIcon(Icons.notes), findsNothing);
  });

  testWidgets('the card\'s one button shows the keyboard focus ring', (
    tester,
  ) async {
    await pump(tester, onDetails: () {});
    // The statement, its dates and the bar are one target, not two links.
    expect(find.byType(FocusRingTapTarget), findsOneWidget);
    expect(find.byType(FocusRing), findsOneWidget);
  });

  // client#10086: the best XP the learner has had decides it.
  // A course in another language than the learner's: the card is handed the
  // progress last saved and the popup's anchor, and reads as any other card.
  testWidgets('a course in another language shows its saved progress, with '
      'no line asking to switch language', (tester) async {
    var opened = 0;
    await pump(
      tester,
      languageTargetId: 'switch-lo-1',
      onDetails: () => opened++,
      progress: const MissionProgress(
        breakdown: MissionXpBreakdown(chat: 250, goals: 50, practice: 100),
        recordedBest: 650,
        threshold: 1000,
      ),
    );

    expect(find.textContaining('Switch to'), findsNothing);
    expect(find.text('Can greet.'), findsOneWidget);
    final bar = tester.widget<MissionXpBar>(find.byType(MissionXpBar));
    expect(bar.fraction, closeTo(0.4, 0.001));
    // The summary still leads on: its way to the Can-Do's page is where the
    // switch is offered.
    await openSummary(tester);
    expect(opened, 0);
    expect(inSummary(find.text('400 / 1,000 XP')), findsOneWidget);
    await tester.tap(find.byTooltip('Open Can-Do page'));
    await tester.pumpAndSettle();
    expect(opened, 1);
  });

  testWidgets('a course in another language with nothing saved yet shows an '
      'empty bar and no switch line', (tester) async {
    await pump(tester, languageTargetId: 'switch-lo-1', progress: null);
    expect(find.textContaining('Switch to'), findsNothing);
    expect(find.text('Can greet.'), findsOneWidget);
    expect(
      tester.widget<MissionXpBar>(find.byType(MissionXpBar)).fraction,
      0.0,
    );
  });

  testWidgets('a complete Can-Do\'s bar is full, however far its XP has '
      'fallen', (tester) async {
    double filled() =>
        tester.widget<MissionXpBar>(find.byType(MissionXpBar)).fraction;
    MissionProgress at(int number) => MissionProgress(
      breakdown: const MissionXpBreakdown(chat: 150, practice: 50),
      recordedBest: 1400,
      threshold: number,
    );

    await pump(tester, progress: at(1000));
    expect(filled(), 1.0);
    expect(
      find.bySemanticsLabel(
        'Can greet., Completed, 200 of 1,000 XP toward this Can-Do',
      ),
      findsOneWidget,
    );
    // The summary's bar is as full, over the XP the learner has now.
    await openSummary(tester);
    expect(
      tester
          .widget<MissionXpBar>(inSummary(find.byType(MissionXpBar)))
          .fraction,
      1.0,
    );
    expect(inSummary(find.text('200 / 1,000 XP')), findsOneWidget);
    await closeSummary(tester);

    // The teacher asks for more than that best.
    await pump(tester, progress: at(2000));
    expect(filled(), 0.1);
  });

  testWidgets('the card carries no Conversation or Practice button of its '
      'own: the activity row does', (tester) async {
    await pump(tester, onDetails: () {}, activities: const Text('row'));
    expect(find.text('Conversation'), findsNothing);
    expect(find.text('Practice'), findsNothing);
    expect(find.byType(FilledButton), findsNothing);
  });

  testWidgets('while progress loads, the header shimmers and is not '
      'pressable', (tester) async {
    var opened = 0;
    await pump(tester, onDetails: () => opened++, loading: true);
    expect(find.byType(Shimmer), findsOneWidget);
    await tester.tap(find.text('Can greet.'), warnIfMissed: false);
    await tester.tap(find.byType(MissionXpBar), warnIfMissed: false);
    await tester.pump(const Duration(milliseconds: 100));
    expect(opened, 0);
    expect(find.byType(MissionXpKindsCard), findsNothing);
  });

  testWidgets('the Can-Do\'s activities sit inside the card, under the bar', (
    tester,
  ) async {
    await pump(tester, activities: const Text('row'));
    expect(
      find.descendant(of: find.byType(MissionCard), matching: find.text('row')),
      findsOneWidget,
    );
    expect(
      tester.getRect(find.text('row')).top,
      greaterThanOrEqualTo(tester.getRect(find.byType(MissionXpBar)).bottom),
    );
  });

  testWidgets('kept to one line, a long statement and its dates share that '
      'line, so the bar under them stays where a fixed-height bar shows it', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320.0, 600.0);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: Scaffold(
          body: SingleChildScrollView(
            child: MissionCard(
              group: QuestObjectiveGroup(
                objective: const LearningObjective(
                  id: 'lo-1',
                  objective:
                      'Can talk about culture, traditions and celebrations '
                      'in my town and in the places I have visited',
                ),
                activities: group.activities,
                pacing: pacing,
              ),
              progress: const MissionProgress(
                breakdown: MissionXpBreakdown(chat: 200),
                threshold: 1000,
              ),
              showNoteToggle: false,
              singleLineStatement: true,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final chip = tester.getRect(find.byType(MissionDueChip));
    final bar = tester.getRect(find.byType(MissionXpBar));
    expect(chip.right, lessThanOrEqualTo(320.0));
    expect(
      bar.top,
      lessThanOrEqualTo(MissionCardSkeleton.statementRowHeight + 12.0),
    );
  });
}
