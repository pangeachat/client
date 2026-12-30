import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/features/quests/models/quest_activity_card.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/settings/settings_learning/language_level_type_enum.dart';
import 'package:fluffychat/routes/world/map_pin_obstacles.dart';
import 'package:fluffychat/routes/world/world_map_empty_view_card.dart';
import 'package:fluffychat/routes/world/world_map_filter.dart';
import 'package:fluffychat/routes/world/world_map_filter_bar.dart';
import 'package:fluffychat/routes/world/world_map_level_fallback_notice.dart';
import 'package:fluffychat/routes/world/world_map_search_overlay.dart';

/// #10319: the wide layout's search overlay is drawn over the map, so the
/// map's cards and mid pins keep clear of what it draws, and not of the room
/// right of its chips, card or notice, which shows the map.
void main() {
  // A slot wide enough that the chips, the card and the notice are narrower
  // than it, even with the test font's square letters.
  const slotWidth = 1200.0;

  Future<void> pumpOverlay(
    WidgetTester tester, {
    WorldMapFilter filter = const WorldMapFilter(),
    List<QuestActivityCard> results = const [],
    MapEmptyVerdict emptyVerdict = MapEmptyVerdict.none,
  }) async {
    tester.view.physicalSize = const Size(1600, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: Scaffold(
          body: Stack(
            children: [
              // At the view's spot.
              Positioned(
                top: 12,
                left: 12,
                width: slotWidth,
                child: WorldMapSearchOverlay(
                  filter: filter,
                  updateQuery: (_) {},
                  onWidenSearch: () {},
                  setCefrLevel: (_) {},
                  setPartySize: (_) {},
                  setStatus: (_) {},
                  results: results,
                  onResultTap: (_) {},
                  onReset: () {},
                  emptyVerdict: emptyVerdict,
                  canZoomOut: true,
                  onZoomOut: () {},
                ),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  bool isMarked(WidgetTester tester, Offset point) => MapPinObstacles.instance
      .rectsIn(tester.renderObject<RenderBox>(find.byType(Scaffold)))
      .any((rect) => rect.contains(point));

  /// [finder] is marked, and the room right of it, inside the slot, is not.
  void expectMarkedAlone(WidgetTester tester, Finder finder) {
    final rect = tester.getRect(finder);
    expect(rect.right, lessThan(12 + slotWidth - 40), reason: 'narrower');
    expect(isMarked(tester, rect.center), isTrue);
    expect(isMarked(tester, Offset(rect.right + 20, rect.center.dy)), isFalse);
  }

  testWidgets('the field is marked; the chips are, and the room right of them '
      'is not', (tester) async {
    await pumpOverlay(tester);
    expect(isMarked(tester, tester.getCenter(find.byType(TextField))), isTrue);
    expectMarkedAlone(tester, find.byType(WorldMapFilterBar));
  });

  testWidgets('the empty-view card is marked, the room right of it is not', (
    tester,
  ) async {
    await pumpOverlay(tester, emptyVerdict: MapEmptyVerdict.noActivities);
    expectMarkedAlone(tester, find.byType(WorldMapEmptyViewCard));
  });

  testWidgets('the level notice is marked, the room right of it is not', (
    tester,
  ) async {
    await pumpOverlay(
      tester,
      filter: const WorldMapFilter(
        cefrFilter: {LanguageLevelTypeEnum.preA1},
        cefrFallback: LanguageLevelTypeEnum.a1,
      ),
    );
    expectMarkedAlone(tester, find.byType(WorldMapLevelFallbackNotice));
  });

  testWidgets('the search results are marked', (tester) async {
    await pumpOverlay(
      tester,
      filter: const WorldMapFilter(query: 'plaza'),
      results: const [
        QuestActivityCard(
          activityId: 'a1',
          title: 'Plaza Mayor',
          l2: 'es',
          coordinates: [0, 0],
          learningObjectiveRefs: [],
        ),
      ],
    );
    expect(isMarked(tester, tester.getCenter(find.byType(ListTile))), isTrue);
  });
}
