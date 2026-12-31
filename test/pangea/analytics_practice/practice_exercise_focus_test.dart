import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/config/pangea_colors.dart';
import 'package:fluffychat/features/instructions/instructions_inline_tooltip.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/choice_cards/game_choice_card.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/practice_exercise_focus.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/read_aloud_exercise_widget.dart';
import '../sync_l10n.dart';

/// After a keyboard answer, focus stays with the exercises and never lands on
/// the header's End practice.
void main() {
  late List<LocalizationsDelegate<dynamic>> l10n;
  setUpAll(() async => l10n = await SyncL10n.delegates());

  late int ended;
  late List<String> picked;
  late int continued;

  setUp(() {
    ended = 0;
    picked = [];
    continued = 0;
  });

  Future<void> pump(
    WidgetTester tester, {
    required String? exercise,
    bool complete = false,
    bool hasContinue = false,
  }) => tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: l10n,
      supportedLocales: L10n.supportedLocales,
      home: Scaffold(
        body: Column(
          children: [
            TextButton(onPressed: () => ended++, child: const Text('End')),
            PracticeExerciseFocus(
              exercise: exercise,
              isComplete: complete,
              child: Column(
                children: [
                  if (exercise != null)
                    PracticeFocusTarget.choices(
                      child: Column(
                        children: [
                          for (final choice in ['a', 'b'])
                            GameChoiceCard(
                              key: ValueKey('$exercise$choice'),
                              targetId: '$exercise$choice',
                              onPressed: () => picked.add('$exercise$choice'),
                              isCorrect: true,
                              isEnabled: !complete,
                              child: Text('$exercise$choice'),
                            ),
                        ],
                      ),
                    ),
                  if (hasContinue)
                    PracticeFocusTarget.continueButton(
                      child: TextButton(
                        onPressed: complete ? () => continued++ : null,
                        child: const Text('Continue'),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );

  Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
    await tester.sendKeyEvent(key);
    await tester.pump();
  }

  /// Tabs past End to the second choice.
  Future<void> tabToSecond(WidgetTester tester) async {
    for (var i = 0; i < 3; i++) {
      await press(tester, LogicalKeyboardKey.tab);
    }
  }

  testWidgets('focus goes from an answer to the next first choice', (
    tester,
  ) async {
    await pump(tester, exercise: '1');
    await tabToSecond(tester);
    await press(tester, LogicalKeyboardKey.enter);
    expect(picked, ['1b']);

    // Answered, and then while the next one loads, Enter does nothing.
    await pump(tester, exercise: '1', complete: true);
    await tester.pump();
    await press(tester, LogicalKeyboardKey.enter);
    await pump(tester, exercise: null);
    await tester.pump();
    await press(tester, LogicalKeyboardKey.enter);
    expect(ended, 0);
    expect(picked, ['1b']);

    await pump(tester, exercise: '2');
    await tester.pump();
    await press(tester, LogicalKeyboardKey.enter);
    expect(picked, ['1b', '2a']);
    expect(ended, 0);
  });

  // A choice's XP anchor is named after the choice alone, so a choice the next
  // exercise repeats has the same one.
  for (final repeated in ['a', 'b']) {
    testWidgets('focus goes to the first choice when the next exercise '
        'repeats choice $repeated', (tester) async {
      Future<void> pumpChoices(
        String exercise,
        List<String> choices, {
        bool complete = false,
      }) => tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: l10n,
          supportedLocales: L10n.supportedLocales,
          home: Scaffold(
            body: PracticeExerciseFocus(
              exercise: exercise,
              isComplete: complete,
              child: PracticeFocusTarget.choices(
                child: Column(
                  children: [
                    for (final choice in choices)
                      GameChoiceCard(
                        key: ValueKey('$exercise$choice'),
                        targetId: 'repeated-$choice',
                        onPressed: () => picked.add('$exercise$choice'),
                        isCorrect: true,
                        isEnabled: !complete,
                        child: Text('$exercise$choice'),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await pumpChoices('1', ['a', 'b']);
      await press(tester, LogicalKeyboardKey.tab);
      await press(tester, LogicalKeyboardKey.enter);
      expect(picked, ['1a']);
      await pumpChoices('1', ['a', 'b'], complete: true);
      await tester.pump();

      await pumpChoices('2', ['c', 'd', repeated]);
      await tester.pump();
      await press(tester, LogicalKeyboardKey.enter);
      expect(picked, ['1a', '2c']);
    });
  }

  testWidgets('focus goes from an answer to Continue, then on', (tester) async {
    await pump(tester, exercise: '1', hasContinue: true);
    await tabToSecond(tester);
    await press(tester, LogicalKeyboardKey.enter);
    await pump(tester, exercise: '1', complete: true, hasContinue: true);
    await tester.pump();
    await press(tester, LogicalKeyboardKey.enter);
    expect(continued, 1);

    await pump(tester, exercise: null);
    await tester.pump();
    await pump(tester, exercise: '2');
    await tester.pump();
    await press(tester, LogicalKeyboardKey.enter);
    expect(picked, ['1b', '2a']);
    expect(ended, 0);
  });

  testWidgets('a spoken exercise gives focus to Continue, not Skip', (
    tester,
  ) async {
    var skipped = 0;
    Future<void> pumpRow({required bool complete}) => tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: l10n,
        supportedLocales: L10n.supportedLocales,
        home: Scaffold(
          body: PracticeExerciseFocus(
            exercise: '1',
            isComplete: complete,
            child: ReadAloudContinueRow(
              complete: complete,
              onContinue: () => continued++,
              onSkip: () => skipped++,
            ),
          ),
        ),
      ),
    );
    await pumpRow(complete: false);
    await tester.pumpAndSettle();
    await press(tester, LogicalKeyboardKey.tab);
    await pumpRow(complete: true);
    await tester.pump();
    await press(tester, LogicalKeyboardKey.enter);
    expect(continued, 1);
    expect(skipped, 0);
  });

  for (final hasPlayer in [false, true]) {
    testWidgets('a button that is busy for a moment gets focus back '
        '${hasPlayer ? 'from the exercise' : 'from outside'}', (tester) async {
      var taps = 0;
      var played = 0;
      Future<void> pumpMic({required bool busy}) => tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: l10n,
          supportedLocales: L10n.supportedLocales,
          home: Scaffold(
            body: Column(
              children: [
                TextButton(onPressed: () => ended++, child: const Text('End')),
                PracticeExerciseFocus(
                  exercise: '1',
                  isComplete: false,
                  child: Column(
                    children: [
                      if (hasPlayer)
                        TextButton(
                          onPressed: () => played++,
                          child: const Text('Play'),
                        ),
                      IconButton(
                        onPressed: busy ? null : () => taps++,
                        icon: const Icon(Icons.mic),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      await pumpMic(busy: false);
      for (var i = 0; i < (hasPlayer ? 3 : 2); i++) {
        await press(tester, LogicalKeyboardKey.tab);
      }
      await press(tester, LogicalKeyboardKey.enter);
      expect(taps, 1);

      await pumpMic(busy: true);
      await tester.pump();
      await press(tester, LogicalKeyboardKey.enter);
      expect(ended + played, 0);

      await pumpMic(busy: false);
      await tester.pump();
      await press(tester, LogicalKeyboardKey.enter);
      expect(taps, 2);

      // Focus the learner moved away is not taken back.
      await press(tester, LogicalKeyboardKey.tab);
      await press(tester, LogicalKeyboardKey.enter);
      expect(ended, 1);
      await pumpMic(busy: true);
      await tester.pump();
      await press(tester, LogicalKeyboardKey.enter);
      expect(ended, 2);
    });
  }

  testWidgets('a busy button gets focus back when focus waited before it', (
    tester,
  ) async {
    var taps = 0;
    Future<void> pumpMic({required bool busy}) => tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: l10n,
        supportedLocales: L10n.supportedLocales,
        home: Scaffold(
          body: Column(
            children: [
              TextButton(onPressed: () => ended++, child: const Text('End')),
              PracticeExerciseFocus(
                exercise: 'spoken',
                isComplete: false,
                child: IconButton(
                  onPressed: busy ? null : () => taps++,
                  icon: const Icon(Icons.mic),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    // An answered choice leaves focus waiting, with no target to move to.
    await pump(tester, exercise: '1');
    await tabToSecond(tester);
    await pump(tester, exercise: '1', complete: true);
    await tester.pump();
    await pumpMic(busy: false);
    await tester.pump();
    for (var i = 0; i < 3 && taps == 0; i++) {
      await press(tester, LogicalKeyboardKey.tab);
      if (Focus.of(tester.element(find.byIcon(Icons.mic))).hasPrimaryFocus) {
        await press(tester, LogicalKeyboardKey.enter);
      }
    }
    expect(taps, 1);

    await pumpMic(busy: true);
    await tester.pump();
    await press(tester, LogicalKeyboardKey.enter);
    await pumpMic(busy: false);
    await tester.pump();
    await press(tester, LogicalKeyboardKey.enter);
    expect(taps, 2);
    expect(ended, 0);
  });

  testWidgets('focus outside the exercises stays where it is', (tester) async {
    await pump(tester, exercise: '1');
    await press(tester, LogicalKeyboardKey.tab);
    await tester.tap(find.text('1a'));
    await pump(tester, exercise: '1', complete: true);
    await pump(tester, exercise: '2');
    await tester.pump();
    await press(tester, LogicalKeyboardKey.enter);
    expect(ended, 1);
    expect(picked, ['1a']);
  });

  /// The panel under its Close, with a Start [exercise] then replaces.
  Future<void> pumpPanel(
    WidgetTester tester, {
    required bool started,
    String? exercise,
  }) => tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: l10n,
      supportedLocales: L10n.supportedLocales,
      home: Scaffold(
        body: Column(
          children: [
            TextButton(onPressed: () => ended++, child: const Text('Close')),
            PracticePanelFocus(
              child: started
                  ? PracticeExerciseFocus(
                      exercise: exercise,
                      isComplete: false,
                      child: exercise == null
                          ? const Text('Loading')
                          : PracticeFocusTarget.choices(
                              child: TextButton(
                                onPressed: () => picked.add(exercise),
                                child: Text(exercise),
                              ),
                            ),
                    )
                  : TextButton(onPressed: () {}, child: const Text('Start')),
            ),
          ],
        ),
      ),
    ),
  );

  for (final loads in [false, true]) {
    testWidgets('focus goes from Start to the first choice'
        '${loads ? ', after it loads' : ''}', (tester) async {
      await pumpPanel(tester, started: false);
      // Close had focus before Start, and would get it back.
      await press(tester, LogicalKeyboardKey.tab);
      await press(tester, LogicalKeyboardKey.tab);
      expect(
        Focus.of(tester.element(find.text('Start'))).hasPrimaryFocus,
        isTrue,
      );
      if (loads) {
        await pumpPanel(tester, started: true);
        await tester.pump();
        await press(tester, LogicalKeyboardKey.enter);
      }
      await pumpPanel(tester, started: true, exercise: '1');
      await tester.pump();
      await press(tester, LogicalKeyboardKey.enter);
      expect(ended, 0);
      expect(picked, ['1']);
    });
  }

  testWidgets('an exercise opened without focus on Start takes none', (
    tester,
  ) async {
    await pumpPanel(tester, started: false);
    await press(tester, LogicalKeyboardKey.tab);
    await pumpPanel(tester, started: true, exercise: '1');
    await tester.pump();
    await press(tester, LogicalKeyboardKey.enter);
    expect(ended, 1);
    expect(picked, isEmpty);
  });

  group('closing the hint', () {
    Future<void> pumpHint(WidgetTester tester, {bool complete = false}) =>
        tester.pumpWidget(
          MaterialApp(
            localizationsDelegates: l10n,
            supportedLocales: L10n.supportedLocales,
            theme: ThemeData(extensions: [PangeaColors.of(Brightness.light)]),
            home: Scaffold(
              body: Column(
                children: [
                  PracticeExerciseFocus(
                    exercise: '1',
                    isComplete: complete,
                    child: Column(
                      children: [
                        PracticeFocusTarget.choices(
                          child: Column(
                            children: [
                              for (final choice in ['a', 'b'])
                                TextButton(
                                  onPressed: complete
                                      ? null
                                      : () => picked.add(choice),
                                  child: Text(choice),
                                ),
                            ],
                          ),
                        ),
                        const PracticeFocusTarget.tip(
                          child: InlineTooltip(
                            message: 'Pick one',
                            isClosed: false,
                          ),
                        ),
                        PracticeFocusTarget.continueButton(
                          child: TextButton(
                            onPressed: complete ? () => continued++ : null,
                            child: const Text('Continue'),
                          ),
                        ),
                      ],
                    ),
                  ),
                  TextButton(
                    onPressed: () => ended++,
                    child: const Text('Settings'),
                  ),
                ],
              ),
            ),
          ),
        );

    FocusNode nodeOf(WidgetTester tester, Finder finder) =>
        Focus.of(tester.element(finder));

    for (final complete in [false, true]) {
      testWidgets('goes from its X to '
          '${complete ? 'Continue' : 'the first choice'}', (tester) async {
        await pumpHint(tester, complete: complete);
        await tester.pumpAndSettle();
        nodeOf(tester, find.byIcon(Icons.close_outlined)).requestFocus();
        await tester.pump();
        await press(tester, LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        await press(tester, LogicalKeyboardKey.enter);
        expect(picked, complete ? isEmpty : ['a']);
        expect(continued, complete ? 1 : 0);

        // The closed hint's X is no longer a stop on the way out.
        if (!complete) {
          await press(tester, LogicalKeyboardKey.tab);
          await press(tester, LogicalKeyboardKey.tab);
          expect(nodeOf(tester, find.text('Settings')).hasPrimaryFocus, isTrue);
        }
      });
    }

    testWidgets('with a pointer leaves focus on the choice that has it', (
      tester,
    ) async {
      await pumpHint(tester);
      await tester.pumpAndSettle();
      nodeOf(tester, find.text('b')).requestFocus();
      await tester.pump();
      await tester.tap(find.byIcon(Icons.close_outlined));
      await tester.pumpAndSettle();
      expect(nodeOf(tester, find.text('b')).hasPrimaryFocus, isTrue);
    });
  });
}
