import 'dart:ui' show Tristate;

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/config/pangea_colors.dart';
import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/courses/course_objectives/objective_section_scroll_arrow.dart';
import 'package:fluffychat/routes/courses/course_objectives/objective_star.dart';
import 'package:fluffychat/routes/courses/course_objectives/objective_star_row.dart';
import 'package:fluffychat/routes/courses/course_objectives/rounded_mark.dart';

/// The Mission stars (#9420): gold when complete, grey until then, larger and
/// purple while on show. Each carries its place, state and statement in its
/// accessible name, since the row shows no numbers.
void main() {
  const items = [
    ObjectiveStarData(
      index: 1,
      statement: 'Can greet someone.',
      state: ObjectiveStarState.complete,
    ),
    ObjectiveStarData(
      index: 2,
      statement: 'Can introduce themselves.',
      state: ObjectiveStarState.current,
    ),
    ObjectiveStarData(
      index: 3,
      statement: 'Can order a coffee.',
      state: ObjectiveStarState.later,
    ),
  ];

  Future<void> pump(
    WidgetTester tester, {
    void Function(int)? onTap,
    List<ObjectiveStarData> items = items,
    bool collapsed = false,
    TextDirection textDirection = TextDirection.ltr,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: Scaffold(
          body: Directionality(
            textDirection: textDirection,
            child: ObjectiveStarRow(
              items: items,
              onTap: onTap,
              collapsed: collapsed,
            ),
          ),
        ),
      ),
    );
    // The localizations load asynchronously; nothing renders on the first frame.
    await tester.pumpAndSettle();
  }

  Finder star(int index) => find.byWidgetPredicate(
    (w) => w is ObjectiveStar && w.item.index == index,
  );

  RoundedMark mark(WidgetTester tester, int index) =>
      tester.widget<RoundedMark>(
        find.descendant(of: star(index), matching: find.byType(RoundedMark)),
      );

  List<ObjectiveStarData> withSelected(int index) => [
    for (final item in items)
      ObjectiveStarData(
        index: item.index,
        statement: item.statement,
        state: item.state,
        selected: item.index == index,
      ),
  ];

  testWidgets('gold when complete, grey until then, and no numbers', (
    tester,
  ) async {
    await pump(tester);
    final theme = Theme.of(tester.element(star(1)));
    expect(mark(tester, 1).fill, theme.pangea.goldFixedDim);
    expect(mark(tester, 2).fill, theme.colorScheme.outlineVariant);
    expect(mark(tester, 3).fill, theme.colorScheme.outlineVariant);
    expect(find.byType(Text), findsNothing);
  });

  testWidgets('the star on show is larger and purple, complete or not', (
    tester,
  ) async {
    for (final index in [1, 3]) {
      await pump(tester, items: withSelected(index));
      final scheme = Theme.of(tester.element(star(1))).colorScheme;
      expect(mark(tester, index).fill, scheme.primaryContainer);
      expect(mark(tester, index).size, greaterThan(mark(tester, 2).size));
    }
  });

  // The fills are pale: each star's edge is what clears the 3:1 floor for a
  // mark on the page's surface.
  for (final brightness in Brightness.values) {
    testWidgets(
      'every star has a 3:1 edge or fill in ${brightness.name} mode',
      (tester) async {
        late ThemeData theme;
        await tester.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (context) {
                theme = FluffyThemes.buildTheme(context, brightness);
                return const SizedBox.shrink();
              },
            ),
          ),
        );
        double contrast(Color a, Color b) {
          final (x, y) = (
            a.computeLuminance() + 0.05,
            b.computeLuminance() + 0.05,
          );
          return x > y ? x / y : y / x;
        }

        final surface = theme.colorScheme.surface;
        for (final edge in [
          theme.pangea.goldGraphic,
          theme.colorScheme.outline,
          theme.colorScheme.primary,
        ]) {
          expect(contrast(edge, surface), greaterThanOrEqualTo(3.0));
        }
      },
    );
  }

  testWidgets('each star names its state and carries its statement', (
    tester,
  ) async {
    await pump(tester);
    expect(find.bySemanticsLabel(RegExp('Can-Do 1: complete')), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('Can-Do 2: up next')), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('Can-Do 3 of 3')), findsOneWidget);
    expect(
      find.byWidgetPredicate(
        (w) => w is Tooltip && w.message == 'Can order a coffee.',
      ),
      findsOneWidget,
    );
  });

  testWidgets('tapping a star reports its index', (tester) async {
    int? tapped;
    await pump(tester, onTap: (i) => tapped = i);
    await tester.tap(star(3));
    expect(tapped, 3);
  });

  testWidgets('a screen reader can press a star', (tester) async {
    final semantics = tester.ensureSemantics();
    int? tapped;
    await pump(tester, onTap: (i) => tapped = i);
    tester.semantics.tap(find.semantics.byLabel(RegExp('Can-Do 2: up next')));
    expect(tapped, 2);
    semantics.dispose();
  });

  testWidgets('collapsed, the Mission on show is named on one line', (
    tester,
  ) async {
    await pump(tester, collapsed: true, items: withSelected(3));
    expect(find.text('Can order a coffee.'), findsOneWidget);
    expect(find.text('Can introduce themselves.'), findsNothing);
    expect(
      tester.getSize(find.byType(ObjectiveStarRow)).height,
      ObjectiveStarRow.collapsedHeight,
    );
  });

  testWidgets('a star\'s named button tells a screen reader it has focus', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await pump(tester, onTap: (_) {});
    final node = find.bySemanticsLabel(RegExp('Can-Do 1: complete'));
    SemanticsData data() => tester.getSemantics(node).getSemanticsData();
    expect(data().hasAction(SemanticsAction.tap), isTrue);
    expect(data().flagsCollection.isFocused, Tristate.isFalse);
    Focus.of(
      tester.element(
        find.descendant(of: star(1), matching: find.byType(RoundedMark)),
      ),
    ).requestFocus();
    await tester.pumpAndSettle();
    expect(data().flagsCollection.isFocused, Tristate.isTrue);
    semantics.dispose();
  });

  testWidgets('the first star starts at the text edge, either direction', (
    tester,
  ) async {
    await pump(tester);
    Rect drawn() => tester.getRect(
      find.descendant(of: star(1), matching: find.byType(RoundedMark)),
    );
    expect(drawn().left, moreOrLessEquals(0, epsilon: 0.5));

    await pump(tester, textDirection: TextDirection.rtl);
    final edge = tester.getRect(find.byType(ObjectiveStarRow)).right;
    expect(drawn().right, moreOrLessEquals(edge, epsilon: 0.5));
  });

  // Stars are drawn at three sizes; whichever the first one is, it is the
  // star itself, not its slot, that starts at the edge.
  testWidgets('the first star starts at the edge whether it is finished, on '
      'show or still to do', (tester) async {
    for (final first in const [
      ObjectiveStarData(
        index: 1,
        statement: 'Can greet someone.',
        state: ObjectiveStarState.complete,
      ),
      ObjectiveStarData(
        index: 1,
        statement: 'Can greet someone.',
        state: ObjectiveStarState.current,
        selected: true,
      ),
      ObjectiveStarData(
        index: 1,
        statement: 'Can greet someone.',
        state: ObjectiveStarState.later,
      ),
    ]) {
      await pump(tester, items: [first, items[1], items[2]]);
      final drawn = tester.getRect(
        find.descendant(of: star(1), matching: find.byType(RoundedMark)),
      );
      expect(drawn.width, ObjectiveStar.drawnSize(first));
      expect(drawn.left, moreOrLessEquals(0, epsilon: 0.5));
    }
  });

  testWidgets('collapsed, the name follows the device text size', (
    tester,
  ) async {
    await pump(tester, collapsed: true, items: withSelected(3));
    final name = find.text('Can order a coffee.');
    final normal = tester.getSize(name).height;

    tester.platformDispatcher.textScaleFactorTestValue = 2.0;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await pump(tester, collapsed: true, items: withSelected(3));
    expect(tester.takeException(), isNull);
    expect(tester.getSize(name).height, moreOrLessEquals(normal * 2));
    final row = tester.getRect(find.byType(ObjectiveStarRow));
    expect(
      row.height,
      ObjectiveStarRow.collapsedHeightOf(
        tester.element(find.byType(ObjectiveStarRow)),
      ),
    );
    expect(tester.getRect(name).bottom, lessThanOrEqualTo(row.bottom));
  });

  testWidgets('the class location is announced and a ping is marked too', (
    tester,
  ) async {
    await pump(
      tester,
      items: const [
        ObjectiveStarData(
          index: 1,
          statement: 'Can greet someone.',
          state: ObjectiveStarState.current,
          classLocation: true,
        ),
        ObjectiveStarData(
          index: 2,
          statement: 'Can introduce themselves.',
          state: ObjectiveStarState.later,
          pinged: true,
        ),
      ],
    );
    expect(find.text('Class location'), findsNothing);
    expect(
      find.bySemanticsLabel(RegExp('Can-Do 1: up next, Class location')),
      findsOneWidget,
    );
    expect(find.byIcon(Icons.notifications_outlined), findsOneWidget);
    expect(
      find.bySemanticsLabel(RegExp('Can-Do 2 of 2, Pinged')),
      findsOneWidget,
    );
  });

  // Twelve Missions at phone width: the row scrolls (#9602).
  group('a row wider than the screen', () {
    Future<void> pumpNarrow(
      WidgetTester tester, {
      required int selected,
      bool collapsed = false,
      TextDirection textDirection = TextDirection.ltr,
    }) async {
      tester.view.physicalSize = const Size(320.0, 640.0);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await pump(
        tester,
        collapsed: collapsed,
        textDirection: textDirection,
        items: [
          for (var i = 1; i <= 12; i++)
            ObjectiveStarData(
              index: i,
              statement: 'Mission $i.',
              state: ObjectiveStarState.later,
              selected: i == selected,
            ),
        ],
      );
    }

    // With a Mission on show in the full page, the statement's own arrows step
    // along, so the row carries none; the collapsed bar has no statement arrows, so it does.
    for (final collapsed in [false, true]) {
      testWidgets('with a Mission on show, has scroll arrows only when '
          'collapsed ($collapsed)', (tester) async {
        await pumpNarrow(tester, selected: 9, collapsed: collapsed);
        expect(
          find.byType(ObjectiveSectionScrollArrow),
          collapsed ? findsNWidgets(2) : findsNothing,
        );
      });
    }

    // A complete course shows no Mission card, so nothing else would bring
    // the last stars to a mouse, which can't drag the row.
    testWidgets('with no Mission on show, its arrows reach every star', (
      tester,
    ) async {
      await pumpNarrow(tester, selected: 0);
      expect(tester.getRect(star(12)).left, greaterThan(320.0));
      final arrow = find.byType(ObjectiveSectionScrollArrow);
      for (var i = 0; i < 12 && tester.getRect(star(12)).right > 320.0; i++) {
        await tester.tap(arrow.last);
        await tester.pumpAndSettle();
      }
      expect(tester.getRect(star(12)).right, lessThanOrEqualTo(320.0));
    });

    for (final textDirection in TextDirection.values) {
      for (final selected in [1, 7, 9, 12]) {
        testWidgets('it opens with Mission $selected in view, clear of the '
            'arrows, ${textDirection.name}', (tester) async {
          await pumpNarrow(
            tester,
            selected: selected,
            collapsed: true,
            textDirection: textDirection,
          );
          final picked = tester.getRect(star(selected));
          // The row starts a slot's inset before its edge, into the page's
          // own margin, so the first star lines up with the text.
          const inset = (ObjectiveStarRow.slotWidth - ObjectiveStar.size) / 2;
          expect(picked.left, greaterThanOrEqualTo(-inset));
          expect(picked.right, lessThanOrEqualTo(320.0 + inset));
          for (final arrow
              in find.byType(ObjectiveSectionScrollArrow).evaluate()) {
            final strip = tester.getRect(find.byWidget(arrow.widget));
            expect(picked.overlaps(strip), isFalse);
          }
        });
      }
    }

    testWidgets('it follows the pick as it moves', (tester) async {
      await pumpNarrow(tester, selected: 1);
      await pumpNarrow(tester, selected: 12);
      expect(tester.getRect(star(12)).right, lessThanOrEqualTo(320.0));
    });
  });
}
