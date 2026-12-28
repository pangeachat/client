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
import 'package:fluffychat/routes/courses/course_objectives/mission_pacing.dart';
import 'package:fluffychat/routes/courses/course_objectives/mission_xp_bar.dart';
import 'package:fluffychat/routes/courses/course_objectives/mission_xp_kinds_card.dart';
import 'package:fluffychat/routes/courses/course_objectives/rounded_mark.dart';
import 'package:fluffychat/routes/settings/settings_learning/language_level_type_enum.dart';
import 'package:fluffychat/widgets/goal_diamond.dart';
import '../audio_players_stub.dart';

/// The course page's Can-Do card (#9420, #9559): the dates it runs and its
/// statement on one line, the teacher's note behind More, one thin XP bar
/// with its XP by kind in its tooltip and dialog, and the Can-Do's
/// activities.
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

  /// The bar's accessible name, for 400 conversation XP.
  const barLabel =
      'Conversation 400, Practice 0, 400 of 1,000 XP toward this Can-Do';

  /// The bar's one fill.
  Finder fill() => find.descendant(
    of: find.byType(MissionXpBar),
    matching: find.byType(DecoratedBox),
  );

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

  testWidgets('the bar names its XP by source, and its dialog leads to the '
      'detail page', (tester) async {
    var opened = 0;
    await pump(tester, onDetails: () => opened++);
    expect(find.bySemanticsLabel(barLabel), findsOneWidget);
    expect(find.byType(MissionXpKindsCard), findsNothing);

    await tester.tap(find.byType(MissionXpBar));
    await tester.pumpAndSettle();
    // The tap opens the XP by kind, not the detail page.
    expect(opened, 0);
    final dialog = find.byType(MissionXpKindsCard);
    expect(dialog, findsOneWidget);
    Finder inDialog(String text) =>
        find.descendant(of: dialog, matching: find.text(text));
    expect(inDialog('Conversation'), findsOneWidget);
    expect(inDialog('Practice exercises'), findsOneWidget);
    expect(inDialog('Communicative goals'), findsOneWidget);
    expect(inDialog('400 / 1,000 XP'), findsOneWidget);

    await tester.tap(find.text('Open Can-Do page'));
    await tester.pumpAndSettle();
    expect(opened, 1);
    expect(find.byType(MissionXpKindsCard), findsNothing);

    await tester.tap(find.text('Can greet.'));
    expect(opened, 2);
  });

  testWidgets('the XP dialog closes without opening the detail page, and '
      'offers no way on where there is none', (tester) async {
    var opened = 0;
    await pump(tester, onDetails: () => opened++);
    await tester.tap(find.byType(MissionXpBar));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    expect(find.byType(MissionXpKindsCard), findsNothing);
    expect(opened, 0);

    // A course whose detail page can't be opened still shows its XP.
    await pump(tester);
    await tester.tap(find.byType(MissionXpBar));
    await tester.pumpAndSettle();
    expect(find.byType(MissionXpKindsCard), findsOneWidget);
    expect(find.text('Open Can-Do page'), findsNothing);
  });

  testWidgets('the XP card\'s last line is just the XP over the XP asked '
      'for, finished or not, and reads as a sentence aloud', (tester) async {
    final semantics = tester.ensureSemantics();
    Future<void> open(MissionProgress progress) async {
      await pump(tester, progress: progress);
      await tester.tap(find.byType(MissionXpBar));
      await tester.pumpAndSettle();
    }

    Finder inDialog(Finder finder) =>
        find.descendant(of: find.byType(MissionXpKindsCard), matching: finder);

    await open(
      const MissionProgress(
        breakdown: MissionXpBreakdown(chat: 13),
        threshold: 1000,
      ),
    );
    expect(inDialog(find.text('13 / 1,000 XP')), findsOneWidget);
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
    expect(inDialog(find.textContaining('toward')), findsNothing);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();

    // Finished: thousands separators kept, and no "Completed" before it.
    await open(
      const MissionProgress(
        breakdown: MissionXpBreakdown(chat: 2000, practice: 655),
        threshold: 1000,
      ),
    );
    expect(inDialog(find.text('2,655 / 1,000 XP')), findsOneWidget);
    expect(inDialog(find.textContaining('Completed')), findsNothing);
    expect(inDialog(find.textContaining('toward')), findsNothing);
    semantics.dispose();
  });

  testWidgets('each kind of XP is led by the level page\'s mark for it, not '
      'a coloured dot', (tester) async {
    await pump(tester);
    await tester.tap(find.byType(MissionXpBar));
    await tester.pumpAndSettle();
    final card = find.byType(MissionXpKindsCard);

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

      // With dates, they lead the line; without, the name does.
      await pump(tester, pacing: pacing, textDirection: direction);
      final edge = leading(find.byType(MissionCard));
      expect(leading(find.byType(MissionDueChip)), edge);
      expect(leading(find.byType(MissionXpBar)), edge);

      await pump(tester, textDirection: direction);
      expect(leading(find.text('Can greet.')), edge);
      expect(leading(find.byType(MissionXpBar)), edge);
    }
  });

  testWidgets('hovering the bar shows its XP by kind', (tester) async {
    await pump(tester);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(tester.getCenter(find.byType(MissionXpBar)));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    final card = find.byType(MissionXpKindsCard);
    expect(card, findsOneWidget);
    // The tooltip only tells; the buttons are the dialog's.
    expect(find.text('Close'), findsNothing);
    expect(
      find.descendant(of: card, matching: find.text('Text messaging')),
      findsOneWidget,
    );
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

    // No XP, no fill.
    await pump(tester, progress: split(0, 0));
    expect(fill(), findsNothing);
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
    expect(
      x(find.byType(MissionDueChip)),
      greaterThan(x(find.text('Can greet.'))),
    );
    expect(x(find.text('Can greet.')), greaterThan(x(find.text('More'))));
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

  testWidgets('the dates lead the Can-Do\'s line as a range, the name '
      'follows, and the bar sits below', (tester) async {
    await pump(tester, pacing: pacing);
    // A range in the course's zone, never framed as a due date.
    expect(
      find.textContaining('Dec 28-Jan 8', findRichText: true),
      findsOneWidget,
    );
    expect(find.textContaining('Due', findRichText: true), findsNothing);

    final dates = tester.getRect(find.byType(MissionDueChip));
    final statement = tester.getRect(find.text('Can greet.'));
    final more = tester.getRect(find.text('More'));
    final bar = tester.getRect(find.byType(MissionXpBar));
    expect(dates.right, lessThanOrEqualTo(statement.left));
    expect(statement.right, lessThanOrEqualTo(more.left));
    // One line: the three overlap vertically.
    expect(dates.center.dy, closeTo(statement.center.dy, 4.0));
    expect(more.center.dy, closeTo(statement.center.dy, 4.0));
    expect(bar.top, greaterThanOrEqualTo(statement.bottom));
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
    expect(find.text('More'), findsOneWidget);
  });

  testWidgets('More opens the teacher\'s note between the line and the bar, '
      'and Less closes it', (tester) async {
    final semantics = tester.ensureSemantics();
    await pump(tester, pacing: pacing);
    expect(find.text('Lesson 6'), findsNothing);
    expect(find.text('Less'), findsNothing);
    // No note icon: the word is the control.
    expect(find.byIcon(Icons.notes), findsNothing);
    expect(
      tester.getSemantics(find.text('More')),
      isSemantics(isButton: true, isExpanded: false, hasExpandedState: true),
    );
    final closedBarTop = tester.getRect(find.byType(MissionXpBar)).top;

    await tester.tap(find.text('More'));
    await tester.pumpAndSettle();
    expect(find.text('More'), findsNothing);
    expect(
      tester.getSemantics(find.text('Less')),
      isSemantics(isButton: true, isExpanded: true, hasExpandedState: true),
    );
    final statement = tester.getRect(find.text('Can greet.'));
    final note = tester.getRect(find.text('Lesson 6'));
    final bar = tester.getRect(find.byType(MissionXpBar));
    expect(note.top, greaterThanOrEqualTo(statement.bottom));
    expect(bar.top, greaterThanOrEqualTo(note.bottom));
    expect(bar.top, greaterThan(closedBarTop));

    // The note is one size below the Can-Do's name.
    final context = tester.element(find.byType(MissionCard));
    final textTheme = Theme.of(context).textTheme;
    expect(
      tester.widget<Text>(find.text('Lesson 6')).style?.fontSize,
      textTheme.bodyMedium?.fontSize,
    );
    expect(
      textTheme.bodyMedium!.fontSize!,
      lessThan(textTheme.titleMedium!.fontSize!),
    );

    await tester.tap(find.text('Less'));
    await tester.pumpAndSettle();
    expect(find.text('Lesson 6'), findsNothing);
    expect(tester.getRect(find.byType(MissionXpBar)).top, closedBarTop);
    semantics.dispose();
  });

  testWidgets('the note grows open over time, not at once', (tester) async {
    await pump(tester, pacing: pacing);
    final closedBarTop = tester.getRect(find.byType(MissionXpBar)).top;
    await tester.tap(find.text('More'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    final midway = tester.getRect(find.byType(MissionXpBar)).top;
    await tester.pumpAndSettle();
    final open = tester.getRect(find.byType(MissionXpBar)).top;
    expect(midway, greaterThan(closedBarTop));
    expect(midway, lessThan(open));
  });

  testWidgets('More worked by keyboard keeps the focus, and another '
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
    Focus.of(tester.element(find.text('More'))).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.text('Read the chapter'), findsOneWidget);
    // The control that was pressed is still the focused one.
    expect(Focus.of(tester.element(find.text('Less'))).hasPrimaryFocus, isTrue);

    restep(() => step++);
    await tester.pumpAndSettle();
    expect(find.text('Can-Do 2.'), findsOneWidget);
    expect(find.text('Read the chapter'), findsNothing);
    expect(find.text('More'), findsOneWidget);
  });

  testWidgets('the bar\'s named button tells a screen reader it has focus', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await pump(tester, onDetails: () {});
    final node = find.bySemanticsLabel(barLabel);
    SemanticsData data() => tester.getSemantics(node).getSemanticsData();
    expect(data().hasAction(SemanticsAction.tap), isTrue);
    expect(data().flagsCollection.isButton, isTrue);
    expect(data().flagsCollection.isFocused, Tristate.isFalse);
    Focus.of(tester.element(find.byType(MissionXpBar))).requestFocus();
    await tester.pumpAndSettle();
    expect(data().flagsCollection.isFocused, Tristate.isTrue);
    semantics.dispose();
  });

  testWidgets('no note, no More', (tester) async {
    await pump(tester);
    expect(find.text('More'), findsNothing);
    expect(find.byIcon(Icons.notes), findsNothing);
  });

  testWidgets('each link in the card shows the keyboard focus ring', (
    tester,
  ) async {
    await pump(tester, onDetails: () {});
    // The statement and the bar.
    expect(find.byType(FocusRingTapTarget), findsNWidgets(2));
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
    // The statement still leads on: its tap is where the switch is offered.
    await tester.tap(find.text('Can greet.'));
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
      find.bySemanticsLabel(RegExp('^Completed.*200 of 1,000 XP')),
      findsOneWidget,
    );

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
}
