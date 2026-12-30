import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/world/map_pin_obstacles.dart';
import 'package:fluffychat/routes/world/mobile_course_map_notice.dart';
import 'package:fluffychat/routes/world/world_map_empty_view_card.dart';
import 'package:fluffychat/routes/world/world_map_filter.dart';

/// #10372: on a phone a course's map has no search bar to carry the
/// empty-view card, so a learner whose course pins were all off screen or
/// under the sheet was told nothing. The card rides above the course sheet
/// instead, and its button brings the course's pins into view.
void main() {
  Future<void> pumpNotice(
    WidgetTester tester, {
    required MapEmptyVerdict Function() emptyVerdict,
    VoidCallback? onRevealMatches,
    VoidCallback? onWidenSearch,
    Listenable? viewRevision,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: Scaffold(
          body: Align(
            alignment: Alignment.bottomCenter,
            child: MobileCourseMapNotice(
              emptyVerdict: emptyVerdict,
              canZoomOut: () => false,
              onWidenSearch: onWidenSearch ?? () {},
              onRevealMatches: onRevealMatches ?? () {},
              viewRevision: viewRevision ?? ValueNotifier(0),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('with pins in view it draws nothing and covers no map', (
    tester,
  ) async {
    await pumpNotice(tester, emptyVerdict: () => MapEmptyVerdict.none);
    expect(find.byType(WorldMapEmptyViewCard), findsNothing);
    expect(
      MapPinObstacles.instance.rectsIn(
        tester.renderObject<RenderBox>(find.byType(MaterialApp)),
      ),
      isEmpty,
    );
  });

  testWidgets("the map's credits sit above the card, not under it (#10375)", (
    tester,
  ) async {
    await pumpNotice(
      tester,
      emptyVerdict: () => MapEmptyVerdict.matchesOffscreen,
    );
    final app = tester.renderObject<RenderBox>(find.byType(MaterialApp));
    expect(
      MapPinObstacles.instance.bottomMenuTopIn(app),
      tester.getRect(find.byType(WorldMapEmptyViewCard)).top,
    );
  });

  testWidgets('with every pin out of view, its button reveals them', (
    tester,
  ) async {
    var revealed = 0;
    await pumpNotice(
      tester,
      emptyVerdict: () => MapEmptyVerdict.matchesOffscreen,
      onRevealMatches: () => revealed++,
    );
    final l10n = L10n.of(tester.element(find.byType(WorldMapEmptyViewCard)));
    expect(find.text(l10n.mapMatchesOffscreen), findsOneWidget);

    // Live even at the zoom floor: the pins are loaded, so there is always
    // somewhere to move to.
    await tester.tap(find.text(l10n.zoomOut));
    expect(revealed, 1);
  });

  testWidgets('filters set on the world map still get their way out', (
    tester,
  ) async {
    var widened = 0;
    await pumpNotice(
      tester,
      emptyVerdict: () => MapEmptyVerdict.filtersHideMatches,
      onWidenSearch: () => widened++,
    );
    final l10n = L10n.of(tester.element(find.byType(WorldMapEmptyViewCard)));
    await tester.tap(find.text(l10n.widenSearch));
    expect(widened, 1);
  });

  testWidgets('it reads the verdict again when the map\'s view changes', (
    tester,
  ) async {
    // Shell-built: the map's own rebuilds never reach it, only the tick.
    final viewRevision = ValueNotifier(0);
    var verdict = MapEmptyVerdict.none;
    await pumpNotice(
      tester,
      emptyVerdict: () => verdict,
      viewRevision: viewRevision,
    );
    expect(find.byType(WorldMapEmptyViewCard), findsNothing);

    verdict = MapEmptyVerdict.matchesOffscreen;
    viewRevision.value++;
    await tester.pumpAndSettle();
    expect(find.byType(WorldMapEmptyViewCard), findsOneWidget);

    // The card marks itself as drawn over the map, and only itself: the room
    // to its left shows the map.
    final card = tester.getRect(find.byType(WorldMapEmptyViewCard));
    expect(
      MapPinObstacles.instance.rectsIn(
        tester.renderObject<RenderBox>(find.byType(MaterialApp)),
      ),
      [card],
    );

    verdict = MapEmptyVerdict.none;
    viewRevision.value++;
    await tester.pumpAndSettle();
    expect(find.byType(WorldMapEmptyViewCard), findsNothing);
  });
}
