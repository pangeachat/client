import 'dart:ui' show Tristate;

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:shimmer/shimmer.dart';

import 'package:fluffychat/features/activity_sessions/activity_media_enum.dart';
import 'package:fluffychat/features/activity_sessions/activity_plan_model.dart';
import 'package:fluffychat/features/activity_sessions/activity_plan_request.dart';
import 'package:fluffychat/features/quests/models/learning_objective_model.dart';
import 'package:fluffychat/features/quests/quest_progression_resolver.dart';
import 'package:fluffychat/features/quests/repo/quest_repo.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/widgets/bold_tonal_button.dart';
import 'package:fluffychat/pangea/common/widgets/focus_ring_tap_target.dart';
import 'package:fluffychat/routes/courses/course_objectives/mission_card.dart';
import 'package:fluffychat/routes/courses/course_objectives/mission_pacing.dart';
import 'package:fluffychat/routes/courses/course_objectives/mission_play_button.dart';
import 'package:fluffychat/routes/courses/course_objectives/mission_xp_bar.dart';
import 'package:fluffychat/routes/courses/course_objectives/mission_xp_ring.dart';
import 'package:fluffychat/routes/courses/course_objectives/rounded_mark.dart';
import 'package:fluffychat/routes/settings/settings_learning/language_level_type_enum.dart';
import '../audio_players_stub.dart';

/// The course page's Mission card (#9420, #9559): its statement between the
/// arrows, the teacher's date and note, the XP bar with its numbers in its
/// tooltip, Conversation and Practice, and the Mission's activities.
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
    VoidCallback? onPlay,
    VoidCallback? onPractice,
    VoidCallback? onPrevious,
    VoidCallback? onNext,
    VoidCallback? onDetails,
    MissionPacing? pacing,
    bool canPractice = true,
    String playLabel = 'Next activity',
    String? playTarget,
    Widget? activities,
    String? otherLanguageName,
    VoidCallback? onSwitchLanguage,
    bool loading = false,
    MissionProgress? progress = const MissionProgress(
      breakdown: MissionXpBreakdown(chat: 200, goals: 200),
      threshold: 1000,
    ),
    TextDirection textDirection = TextDirection.ltr,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        // Reduced motion stills Conversation's pulse, which would otherwise keep a
        // frame scheduled forever.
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
              onPrevious: onPrevious,
              onNext: onNext,
              onDetails: onDetails,
              progress: progress,
              onPlay: onPlay,
              onPractice: canPractice ? onPractice ?? () {} : null,
              playLabel: playLabel,
              playTarget: playTarget,
              activities: activities,
              otherLanguageName: otherLanguageName,
              onSwitchLanguage: onSwitchLanguage,
              loading: loading,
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

  /// The bar's tooltip and its accessible name, for 400 conversation XP.
  const barTip =
      'Conversation 400\nPractice 0\n400 of 1,000 XP toward this '
      'Can-Do';
  final barLabel = barTip.replaceAll('\n', ', ');

  testWidgets('names the Mission, with no number on the page', (tester) async {
    await pump(tester, onPlay: () {});
    expect(find.text('Can greet.'), findsOneWidget);
    expect(find.textContaining(RegExp(r'\d')), findsNothing);
  });

  testWidgets('the bar tells its XP by source and opens the detail page', (
    tester,
  ) async {
    var opened = 0;
    await pump(tester, onPlay: () {}, onDetails: () => opened++);
    expect(find.byTooltip(barTip), findsOneWidget);
    expect(find.bySemanticsLabel(barLabel), findsOneWidget);
    await tester.tap(find.byType(MissionXpBar));
    expect(opened, 1);
    await tester.tap(find.text('Can greet.'));
    expect(opened, 2);
  });

  testWidgets('each part of the bar with room carries its icon, and one with '
      'no XP is not drawn', (tester) async {
    MissionProgress split(int chat, int practice) => MissionProgress(
      breakdown: MissionXpBreakdown(chat: chat, practice: practice),
      threshold: 1000,
    );
    Finder inBar(IconData icon) => find.descendant(
      of: find.byType(MissionXpBar),
      matching: find.byIcon(icon),
    );

    await pump(tester, onPlay: () {}, progress: split(500, 200));
    final chat = tester.getCenter(inBar(MissionRingPalette.conversationIcon));
    final practice = tester.getCenter(inBar(MissionRingPalette.practiceIcon));
    expect(chat.dx, lessThan(practice.dx));

    await pump(tester, onPlay: () {}, progress: split(500, 0));
    expect(inBar(MissionRingPalette.practiceIcon), findsNothing);

    // Drawn, but too short for its icon.
    await pump(tester, onPlay: () {}, progress: split(500, 5));
    expect(inBar(MissionRingPalette.practiceIcon), findsNothing);
  });

  testWidgets('the arrows step to the Missions beside it, and stop at the '
      'end', (tester) async {
    var steps = 0;
    await pump(tester, onPlay: () {}, onPrevious: () => steps--);
    await tester.tap(find.byTooltip('Previous'));
    expect(steps, -1);
    await tester.tap(find.byTooltip('Next'), warnIfMissed: false);
    expect(steps, -1);

    await pump(tester, onPlay: () {}, onNext: () => steps = 5);
    await tester.tap(find.byTooltip('Next'));
    expect(steps, 5);
  });

  testWidgets('right to left, the bar fills from the right and the arrows '
      'swap sides', (tester) async {
    await pump(
      tester,
      onPlay: () {},
      onPrevious: () {},
      onNext: () {},
      progress: const MissionProgress(
        breakdown: MissionXpBreakdown(chat: 400, practice: 300),
        threshold: 1000,
      ),
      textDirection: TextDirection.rtl,
    );
    double x(Finder finder) => tester.getCenter(finder).dx;
    Finder inBar(IconData icon) => find.descendant(
      of: find.byType(MissionXpBar),
      matching: find.byIcon(icon),
    );
    expect(
      x(inBar(MissionRingPalette.conversationIcon)),
      greaterThan(x(inBar(MissionRingPalette.practiceIcon))),
    );
    expect(
      x(find.byTooltip('Previous')),
      greaterThan(x(find.byTooltip('Next'))),
    );
  });

  testWidgets('with no progress to tell, the bar is not a nameless link', (
    tester,
  ) async {
    var opened = 0;
    await pump(
      tester,
      onPlay: () {},
      onDetails: () => opened++,
      progress: null,
    );
    await tester.tap(find.byType(MissionXpBar), warnIfMissed: false);
    expect(opened, 0);
    await tester.tap(find.text('Can greet.'));
    expect(opened, 1);
  });

  testWidgets('with no Mission to step to, there are no arrows', (
    tester,
  ) async {
    await pump(tester, onPlay: () {});
    expect(find.byType(RoundedMark), findsNothing);
  });

  testWidgets('the teacher\'s date sits under the statement, with the note '
      'behind its icon', (tester) async {
    await pump(
      tester,
      onPlay: () {},
      pacing: MissionPacing(
        note: 'Lesson 6',
        dueAt: DateTime.utc(2026, 10, 20, 21),
        timeZone: 'America/New_York',
      ),
    );
    expect(find.text('Lesson 6'), findsNothing);
    final noteIcon = find.byTooltip('Details');
    expect(
      tester.getRect(noteIcon).left,
      greaterThanOrEqualTo(tester.getRect(find.text('Can greet.')).right),
    );
    await tester.tap(noteIcon);
    await tester.pumpAndSettle();

    final statement = tester.getRect(find.text('Can greet.'));
    final due = tester.getRect(find.byType(MissionDueChip));
    final note = tester.getRect(find.text('Lesson 6'));
    final bar = tester.getRect(find.byType(MissionXpBar));
    expect(due.top, greaterThanOrEqualTo(statement.bottom));
    expect(note.top, greaterThanOrEqualTo(due.bottom));
    expect(bar.top, greaterThanOrEqualTo(note.bottom));

    await tester.tap(noteIcon);
    await tester.pumpAndSettle();
    expect(find.text('Lesson 6'), findsNothing);
  });

  testWidgets('stepping by keyboard keeps focus on the arrow and closes the '
      'note', (tester) async {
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
                onPrevious: () {},
                onNext: () => restep(() => step++),
                progress: null,
                onPlay: () {},
                playLabel: 'Next activity',
                onPractice: null,
              );
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Details'));
    await tester.pumpAndSettle();
    expect(find.text('Read the chapter'), findsOneWidget);

    Focus.of(
      tester.element(
        find.byWidgetPredicate(
          (w) => w is RoundedMark && w.shape == RoundedMarkShape.forward,
        ),
      ),
    ).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.text('Can-Do 2.'), findsOneWidget);
    expect(find.text('Read the chapter'), findsNothing);

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.text('Can-Do 3.'), findsOneWidget);
  });

  testWidgets('the bar\'s named link tells a screen reader it has focus', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await pump(tester, onPlay: () {}, onDetails: () {});
    final node = find.bySemanticsLabel(barLabel);
    SemanticsData data() => tester.getSemantics(node).getSemanticsData();
    expect(data().hasAction(SemanticsAction.tap), isTrue);
    expect(data().flagsCollection.isFocused, Tristate.isFalse);
    Focus.of(tester.element(find.byType(MissionXpBar))).requestFocus();
    await tester.pumpAndSettle();
    expect(data().flagsCollection.isFocused, Tristate.isTrue);
    semantics.dispose();
  });

  testWidgets('no note, no note icon', (tester) async {
    await pump(tester, onPlay: () {});
    expect(find.byIcon(Icons.notes), findsNothing);
  });

  testWidgets('each link in the card shows the keyboard focus ring', (
    tester,
  ) async {
    await pump(tester, onPlay: () {}, onDetails: () {});
    // The statement and the bar.
    expect(find.byType(FocusRingTapTarget), findsNWidgets(2));
  });

  // client#10086: the best XP the learner has had decides it.
  testWidgets('a complete Mission\'s bar is full, however far its XP has '
      'fallen', (tester) async {
    double filled() => tester
        .widget<MissionXpBar>(find.byType(MissionXpBar))
        .segments
        .fold(0, (sum, segment) => sum + segment.fraction);
    MissionProgress at(int number) => MissionProgress(
      breakdown: const MissionXpBreakdown(chat: 150, practice: 50),
      recordedBest: 1400,
      threshold: number,
    );

    await pump(tester, onPlay: () {}, progress: at(1000));
    expect(filled(), 1.0);
    expect(
      find.bySemanticsLabel(RegExp('^Completed.*200 of 1,000 XP')),
      findsOneWidget,
    );

    // The teacher asks for more than that best.
    await pump(tester, onPlay: () {}, progress: at(2000));
    expect(filled(), 0.1);
  });

  testWidgets('Conversation always reads the same and names what it opens', (
    tester,
  ) async {
    await pump(
      tester,
      onPlay: () {},
      playLabel: 'Continue activity',
      playTarget: 'Market day',
    );
    expect(find.text('Conversation'), findsOneWidget);
    expect(find.byTooltip('Continue activity: Market day'), findsOneWidget);
    expect(
      find.bySemanticsLabel('Conversation, Continue activity: Market day'),
      findsOneWidget,
    );
  });

  testWidgets('the two buttons share the width, and Conversation takes it all '
      'with no Practice', (tester) async {
    double widthOf(Type type) => tester.getSize(find.byType(type)).width;
    await pump(tester, onPlay: () {});
    expect(widthOf(MissionPlayButton), widthOf(BoldTonalButton));
    await pump(tester, onPlay: () {}, canPractice: false);
    expect(widthOf(MissionPlayButton), widthOf(MissionCard));
  });

  testWidgets('a course in another language offers the switch in place of '
      'its progress', (tester) async {
    var switches = 0;
    await pump(
      tester,
      onPlay: () {},
      otherLanguageName: 'French',
      onSwitchLanguage: () => switches++,
    );
    expect(find.byType(MissionXpBar), findsNothing);
    await tester.tap(find.textContaining('French'));
    expect(switches, 1);
  });

  testWidgets('while progress loads, the header shimmers and is not '
      'pressable', (tester) async {
    var practices = 0;
    await pump(
      tester,
      onPlay: () {},
      onPractice: () => practices++,
      loading: true,
    );
    expect(find.byType(Shimmer), findsOneWidget);
    await tester.tap(find.byType(BoldTonalButton), warnIfMissed: false);
    expect(practices, 0);
  });

  testWidgets('a course in the learner\'s base language shows no Practice '
      '(#9559)', (tester) async {
    await pump(
      tester,
      onPlay: () {},
      otherLanguageName: 'English',
      canPractice: false,
    );
    expect(find.byType(BoldTonalButton), findsNothing);
  });

  testWidgets('Conversation and Practice are pressable by a screen reader', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    var plays = 0;
    var practices = 0;
    await pump(tester, onPlay: () => plays++, onPractice: () => practices++);

    void press(String label) =>
        tester.semantics.tap(find.semantics.byLabel(label));

    press('Conversation, Next activity');
    // Practice says how many words it drills: three, once per lemma.
    press('Practice, 3 words');
    expect(plays, 1);
    expect(practices, 1);
    semantics.dispose();
  });

  testWidgets('with nothing to open, Conversation is disabled', (tester) async {
    final semantics = tester.ensureSemantics();
    await pump(tester);
    final data = tester
        .getSemantics(find.bySemanticsLabel('Conversation, Next activity'))
        .getSemanticsData();
    expect(data.flagsCollection.isEnabled, Tristate.isFalse);
    expect(data.hasAction(SemanticsAction.tap), isFalse);
    semantics.dispose();
  });

  testWidgets('the Mission\'s activities sit inside the card', (tester) async {
    await pump(tester, onPlay: () {}, activities: const Text('row'));
    expect(
      find.descendant(of: find.byType(MissionCard), matching: find.text('row')),
      findsOneWidget,
    );
    // Practice is the shared bold secondary button.
    expect(find.byType(BoldTonalButton), findsOneWidget);
  });
}
