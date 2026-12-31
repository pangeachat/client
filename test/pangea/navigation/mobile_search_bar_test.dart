import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/settings/settings_learning/language_level_type_enum.dart';
import 'package:fluffychat/routes/world/map_pin_obstacles.dart';
import 'package:fluffychat/routes/world/mobile_search_bar.dart';
import 'package:fluffychat/routes/world/world_map_empty_view_card.dart';
import 'package:fluffychat/routes/world/world_map_filter.dart';
import 'package:fluffychat/routes/world/world_map_level_fallback_notice.dart';

/// Coverage for the single-column floating search bar
/// (routing.instructions.md → Single-column search bar): the presentational
/// contract — contextual hint, externally-owned query, the filters slot, and
/// the verdict-driven empty-view card with its remedy levers. The verdict
/// DIAGNOSIS lives on the controller; here the bar just renders what it is
/// told. The scope routing (map / chats / courses) is the shell's job and is
/// covered there — including the one scope this bar no longer has a state
/// for: under a course context the slot carries the course context bar
/// instead, which retired the bar's compact minimize (#8736).
void main() {
  Future<void> pumpBar(
    WidgetTester tester, {
    String hintText = 'Search Pangea',
    String query = '',
    ValueChanged<String>? onQueryChanged,
    Widget? filtersChild,
    MapEmptyVerdict Function()? emptyVerdict,
    bool Function()? canZoomOut,
    VoidCallback? onWidenSearch,
    VoidCallback? onZoomOut,
    Listenable? viewRevision,
    WorldMapFilter Function()? filter,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: Scaffold(
          body: Align(
            alignment: Alignment.bottomCenter,
            child: MobileSearchBar(
              hintText: hintText,
              query: query,
              onQueryChanged: onQueryChanged ?? (_) {},
              filtersChild: filtersChild,
              emptyVerdict: emptyVerdict,
              canZoomOut: canZoomOut,
              onWidenSearch: onWidenSearch,
              onZoomOut: onZoomOut,
              viewRevision: viewRevision,
              filter: filter,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('renders the scope hint and reports typing', (tester) async {
    final changes = <String>[];
    await pumpBar(tester, onQueryChanged: changes.add);
    expect(find.text('Search Pangea'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'plaza');
    expect(changes, ['plaza']);
  });

  testWidgets('an external query reset syncs into the field', (tester) async {
    await pumpBar(tester, query: 'hola');
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      'hola',
    );
    await pumpBar(tester, query: '');
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      isEmpty,
    );
  });

  testWidgets('a non-empty query shows a clear button that empties it', (
    tester,
  ) async {
    final changes = <String>[];
    await pumpBar(tester, query: 'hola', onQueryChanged: changes.add);
    await tester.tap(find.byIcon(Icons.close));
    expect(changes, ['']);
  });

  testWidgets('the filters slot renders above the bar and only when given', (
    tester,
  ) async {
    await pumpBar(
      tester,
      filtersChild: const Text('FILTER CHIPS', key: Key('chips')),
    );
    final chipsY = tester.getTopLeft(find.byKey(const Key('chips'))).dy;
    final fieldY = tester.getTopLeft(find.byType(TextField)).dy;
    expect(
      chipsY,
      lessThan(fieldY),
      reason: 'filters ride ABOVE the search bar on narrow (the doc rule)',
    );
    await pumpBar(tester);
    expect(find.byKey(const Key('chips')), findsNothing);
  });

  testWidgets('the card rides above the bar for a verdict, none for none', (
    tester,
  ) async {
    await pumpBar(
      tester,
      emptyVerdict: () => MapEmptyVerdict.matchesOffscreen,
      canZoomOut: () => true,
    );
    expect(find.byType(WorldMapEmptyViewCard), findsOneWidget);
    final cardY = tester.getTopLeft(find.byType(WorldMapEmptyViewCard)).dy;
    final fieldY = tester.getTopLeft(find.byType(TextField)).dy;
    expect(cardY, lessThan(fieldY));

    await pumpBar(tester, emptyVerdict: () => MapEmptyVerdict.none);
    expect(find.byType(WorldMapEmptyViewCard), findsNothing);
  });

  testWidgets('a level fallback rides above the bar and names both levels', (
    tester,
  ) async {
    const fallback = WorldMapFilter(
      cefrFilter: {LanguageLevelTypeEnum.preA1},
      cefrFallback: LanguageLevelTypeEnum.a1,
    );
    await pumpBar(
      tester,
      emptyVerdict: () => MapEmptyVerdict.none,
      filter: () => fallback,
    );
    expect(find.byType(WorldMapLevelFallbackNotice), findsOneWidget);
    final noticeY = tester
        .getTopLeft(find.byType(WorldMapLevelFallbackNotice))
        .dy;
    expect(noticeY, lessThan(tester.getTopLeft(find.byType(TextField)).dy));

    // An honoured level says nothing.
    await pumpBar(
      tester,
      emptyVerdict: () => MapEmptyVerdict.none,
      filter: () =>
          const WorldMapFilter(cefrFilter: {LanguageLevelTypeEnum.a1}),
    );
    expect(find.byType(WorldMapLevelFallbackNotice), findsNothing);
  });

  testWidgets('the empty-view card outranks the fallback notice', (
    tester,
  ) async {
    await pumpBar(
      tester,
      emptyVerdict: () => MapEmptyVerdict.filtersHideMatches,
      filter: () => const WorldMapFilter(
        cefrFilter: {LanguageLevelTypeEnum.preA1},
        cefrFallback: LanguageLevelTypeEnum.a1,
      ),
    );
    expect(find.byType(WorldMapEmptyViewCard), findsOneWidget);
    expect(
      find.byType(WorldMapLevelFallbackNotice),
      findsNothing,
      reason: 'a map with nothing on it is the more urgent message',
    );
  });

  testWidgets('off-screen matches: Zoom out fires, no Widen offered', (
    tester,
  ) async {
    var zoomedOut = false;
    await pumpBar(
      tester,
      emptyVerdict: () => MapEmptyVerdict.matchesOffscreen,
      canZoomOut: () => true,
      onZoomOut: () => zoomedOut = true,
    );
    expect(find.textContaining('outside your view'), findsOneWidget);
    await tester.tap(find.text('Zoom out'));
    expect(zoomedOut, isTrue);
    expect(find.text('Widen search'), findsNothing);
  });

  testWidgets('off-screen matches keep the lever live at the zoom floor', (
    tester,
  ) async {
    // #8121: the lever re-centers as well as zooms, and a narrow screen at the
    // floor still can't show the whole world — so matches loaded off-screen
    // are exactly when it must stay pressable, not grey out.
    var zoomedOut = false;
    await pumpBar(
      tester,
      emptyVerdict: () => MapEmptyVerdict.matchesOffscreen,
      canZoomOut: () => false,
      onZoomOut: () => zoomedOut = true,
    );
    await tester.tap(find.text('Zoom out'));
    expect(zoomedOut, isTrue);
  });

  testWidgets('an empty area greys the lever out at the floor, not hides', (
    tester,
  ) async {
    var zoomedOut = false;
    await pumpBar(
      tester,
      emptyVerdict: () => MapEmptyVerdict.noActivities,
      canZoomOut: () => false,
      onZoomOut: () => zoomedOut = true,
    );
    // bySubtype, not byType: FilledButton.tonalIcon builds a private
    // FilledButton SUBCLASS, which exact-type matching misses.
    final button = tester.widget<FilledButton>(
      find.ancestor(
        of: find.text('Zoom out'),
        matching: find.bySubtype<FilledButton>(),
      ),
    );
    expect(button.onPressed, isNull, reason: 'disabled at the floor');
    await tester.tap(find.text('Zoom out'), warnIfMissed: false);
    expect(zoomedOut, isFalse);
  });

  testWidgets('pill-excluded matches: Widen search fires, no Zoom out', (
    tester,
  ) async {
    var widened = false;
    await pumpBar(
      tester,
      emptyVerdict: () => MapEmptyVerdict.filtersHideMatches,
      canZoomOut: () => true,
      onWidenSearch: () => widened = true,
    );
    expect(find.textContaining('filters are hiding'), findsOneWidget);
    await tester.tap(find.text('Widen search'));
    expect(widened, isTrue);
    expect(find.text('Zoom out'), findsNothing);
  });

  testWidgets('a dead query offers no levers at all', (tester) async {
    await pumpBar(
      tester,
      emptyVerdict: () => MapEmptyVerdict.noSearchMatches,
      canZoomOut: () => true,
    );
    expect(find.textContaining('match your search'), findsOneWidget);
    expect(find.bySubtype<FilledButton>(), findsNothing);
  });

  testWidgets('an empty area offers Zoom out', (tester) async {
    await pumpBar(
      tester,
      emptyVerdict: () => MapEmptyVerdict.noActivities,
      canZoomOut: () => true,
    );
    expect(find.textContaining('in this area'), findsOneWidget);
    expect(find.text('Zoom out'), findsOneWidget);
  });

  testWidgets('a viewRevision tick re-reads the live verdict', (tester) async {
    // Mimics the real flow: the verdict flips via a filter pill / pin load —
    // changes that never rebuild this shell-built bar — and the controller's
    // tick is what surfaces the card.
    var verdict = MapEmptyVerdict.none;
    final revision = ValueNotifier(0);
    addTearDown(revision.dispose);
    await pumpBar(
      tester,
      emptyVerdict: () => verdict,
      canZoomOut: () => true,
      viewRevision: revision,
    );
    expect(find.byType(WorldMapEmptyViewCard), findsNothing);

    verdict = MapEmptyVerdict.matchesOffscreen;
    revision.value++;
    await tester.pumpAndSettle();
    expect(find.byType(WorldMapEmptyViewCard), findsOneWidget);
  });

  testWidgets('a viewRevision tick pulls a cleared query into the field', (
    tester,
  ) async {
    // The filter row's reset and a target-language change (#9406) clear the
    // map's query without rebuilding this shell-built bar; the tick is the
    // only signal it gets.
    var filter = const WorldMapFilter();
    final revision = ValueNotifier(0);
    addTearDown(revision.dispose);
    await pumpBar(
      tester,
      onQueryChanged: (q) {
        filter = filter.copyWith(query: q);
        revision.value++;
      },
      viewRevision: revision,
      filter: () => filter,
    );
    await tester.enterText(find.byType(TextField), 'plaza');
    await tester.pump();
    final field = tester.widget<TextField>(find.byType(TextField)).controller!;
    expect(field.text, 'plaza');
    expect(
      field.selection,
      const TextSelection.collapsed(offset: 5),
      reason: 'a tick from its own typing must not re-seat the caret',
    );

    filter = filter.copyWith(query: '');
    revision.value++;
    await tester.pump();
    expect(field.text, isEmpty);
    expect(find.byIcon(Icons.close), findsNothing);
  });

  // #10319: the bar is drawn over the map, so the map's cards and mid pins keep
  // clear of what it draws, and not of the room beside its right-aligned cards.
  group('over the map', () {
    bool isMarked(WidgetTester tester, Offset point) => MapPinObstacles.instance
        .rectsIn(tester.renderObject<RenderBox>(find.byType(Scaffold)))
        .any((rect) => rect.contains(point));

    testWidgets('the field and the card are marked, the room left of the card '
        'is not', (tester) async {
      // Wide enough for the card's message on one line, so the card is
      // narrower than the field (test text draws each letter as a square).
      tester.view.physicalSize = const Size(2400, 600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await pumpBar(
        tester,
        emptyVerdict: () => MapEmptyVerdict.matchesOffscreen,
        canZoomOut: () => true,
      );
      final field = tester.getRect(find.byType(TextField));
      final card = tester.getRect(find.byType(WorldMapEmptyViewCard));
      expect(isMarked(tester, field.center), isTrue, reason: 'the field');
      expect(isMarked(tester, card.center), isTrue, reason: 'the card');
      expect(card.left, greaterThan(field.left + 20), reason: 'right-aligned');
      expect(
        isMarked(tester, Offset(card.left - 10, card.center.dy)),
        isFalse,
        reason: 'the room left of the card shows the map',
      );
      // The map's credits sit above the field, under the card beside them
      // (#10375): the field is the part that spans the screen.
      final menuTop = MapPinObstacles.instance.bottomMenuTopIn(
        tester.renderObject<RenderBox>(find.byType(Scaffold)),
      );
      expect(menuTop, isNotNull);
      expect(menuTop, lessThanOrEqualTo(field.top));
      expect(menuTop, greaterThan(card.bottom));
    });

    testWidgets('the level notice is marked, the room left of it is not', (
      tester,
    ) async {
      await pumpBar(
        tester,
        emptyVerdict: () => MapEmptyVerdict.none,
        filter: () => const WorldMapFilter(
          cefrFilter: {LanguageLevelTypeEnum.preA1},
          cefrFallback: LanguageLevelTypeEnum.a1,
        ),
      );
      final field = tester.getRect(find.byType(TextField));
      final notice = tester.getRect(find.byType(WorldMapLevelFallbackNotice));
      expect(isMarked(tester, notice.center), isTrue, reason: 'the notice');
      expect(
        notice.left,
        greaterThan(field.left + 20),
        reason: 'right-aligned',
      );
      expect(
        isMarked(tester, Offset(notice.left - 10, notice.center.dy)),
        isFalse,
        reason: 'the room left of the notice shows the map',
      );
    });
  });
}
