import 'dart:async';

import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/features/analytics/construct_identifier.dart';
import 'package:fluffychat/features/analytics/construct_type_enum.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/practice_start_emojis.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/practice_start_icon_lines.dart';

ConstructIdentifier _word(String lemma) => ConstructIdentifier(
  lemma: lemma,
  type: ConstructTypeEnum.vocab,
  category: 'noun',
);

/// The start page's emoji row: the learner's emoji, else the dictionary's,
/// fetched when not saved, with a slot held per word while fetches run
/// (practice-exercises.instructions.md, "Start page").
void main() {
  late Map<String, String?> saved;
  late Map<String, Completer<String?>> fetches;

  setUp(() {
    saved = {};
    fetches = {};
  });

  Future<void> pump(
    WidgetTester tester,
    List<String> lemmas, {
    bool offline = false,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PracticeStartEmojis(
            words: [for (final lemma in lemmas) _word(lemma)],
            offline: offline,
            savedEmojiOf: (word) => saved[word.lemma],
            fetchEmojiOf: (word) =>
                (fetches[word.lemma] = Completer<String?>()).future,
          ),
        ),
      ),
    );
  }

  final placeholders = find.byWidgetPredicate(
    (w) =>
        w is Container &&
        w.decoration is BoxDecoration &&
        (w.decoration as BoxDecoration).shape == BoxShape.circle,
  );

  testWidgets('saved emojis show at once and nothing is fetched', (
    tester,
  ) async {
    saved = {'a': '🍎', 'b': '🚲'};
    await pump(tester, ['a', 'b']);

    expect(find.text('🍎'), findsOneWidget);
    expect(find.text('🚲'), findsOneWidget);
    expect(placeholders, findsNothing);
    expect(fetches, isEmpty);
  });

  testWidgets('a missing emoji holds a slot until it is fetched', (
    tester,
  ) async {
    saved = {'a': '🍎'};
    await pump(tester, ['a', 'b']);

    expect(fetches.keys, ['b']);
    expect(placeholders, findsOneWidget);

    fetches['b']!.complete('🚲');
    await tester.pumpAndSettle();
    expect(find.text('🚲'), findsOneWidget);
    expect(placeholders, findsNothing);
  });

  testWidgets('a word with no emoji drops out once every fetch settles', (
    tester,
  ) async {
    await pump(tester, ['a', 'b']);
    expect(placeholders, findsNWidgets(2));

    fetches['a']!.complete(null);
    await tester.pumpAndSettle();
    // Still holding both places while b loads.
    expect(placeholders, findsNWidgets(2));

    fetches['b']!.complete('☕');
    await tester.pumpAndSettle();
    expect(find.text('☕'), findsOneWidget);
    expect(placeholders, findsNothing);
  });

  testWidgets('an emoji already shown is not repeated', (tester) async {
    saved = {'a': '⌛', 'b': '⏰', 'c': '⌛'};
    await pump(tester, ['a', 'b', 'c']);

    expect(find.text('⌛'), findsOneWidget);
    expect(find.text('⏰'), findsOneWidget);
    expect(placeholders, findsNothing);
  });

  testWidgets('a repeat holds a slot only while fetches run', (tester) async {
    saved = {'a': '⌛'};
    await pump(tester, ['a', 'b', 'c']);

    fetches['b']!.complete('⌛');
    await tester.pumpAndSettle();
    expect(find.text('⌛'), findsOneWidget);
    expect(placeholders, findsNWidgets(2));

    fetches['c']!.complete('⏰');
    await tester.pumpAndSettle();
    expect(find.text('⌛'), findsOneWidget);
    expect(find.text('⏰'), findsOneWidget);
    expect(placeholders, findsNothing);
  });

  testWidgets('offline only saved emojis are used', (tester) async {
    saved = {'a': '🍎'};
    await pump(tester, ['a', 'b'], offline: true);

    expect(find.text('🍎'), findsOneWidget);
    expect(placeholders, findsNothing);
    expect(fetches, isEmpty);
  });

  group('when the words change', () {
    Offset at(WidgetTester tester, String emoji) =>
        tester.getCenter(find.text(emoji));

    testWidgets('a word that stays keeps its place and a new one takes the '
        'place of one that left', (tester) async {
      saved = {'a': '🍎', 'b': '🚲', 'c': '☕', 'd': '⏰'};
      await pump(tester, ['a', 'b', 'c']);
      final places = [for (final e in '🍎 🚲 ☕'.split(' ')) at(tester, e)];

      await pump(tester, ['b', 'c', 'd']);
      // Both sides of the flip are there while it turns.
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('🍎'), findsOneWidget);
      expect(find.text('⏰'), findsOneWidget);

      await tester.pumpAndSettle();
      expect(find.text('🍎'), findsNothing);
      expect([for (final e in '⏰ 🚲 ☕'.split(' ')) at(tester, e)], places);
    });

    testWidgets('one with no replacement fades out and the rest close up', (
      tester,
    ) async {
      saved = {'a': '🍎', 'b': '🚲', 'c': '☕'};
      await pump(tester, ['a', 'b', 'c']);
      final before = at(tester, '☕').dx - at(tester, '🍎').dx;

      await pump(tester, ['a', 'c']);
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('🚲'), findsOneWidget);

      await tester.pumpAndSettle();
      expect(find.text('🚲'), findsNothing);
      expect(at(tester, '☕').dx - at(tester, '🍎').dx, before / 2);
    });
  });

  test('up to fifty emojis fit in the height of ten', () {
    for (final width in [288.0, 343.0, 686.0]) {
      final ten = PracticeStartIconLines.positions(10, width);
      for (final count in [20, 50]) {
        final positions = PracticeStartIconLines.positions(count, width);
        expect(positions.length, count);
        expect(
          positions.last.bottom,
          lessThanOrEqualTo(ten.last.bottom + 0.01),
        );
        for (final rect in positions) {
          expect(rect.left, greaterThanOrEqualTo(-0.01));
          expect(rect.right, lessThanOrEqualTo(width + 0.01));
        }
      }
    }
  });
}
