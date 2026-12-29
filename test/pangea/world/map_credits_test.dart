import 'package:flutter/material.dart';

import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/pangea/common/utils/map_tiles.dart';
import 'package:fluffychat/routes/world/map_credits.dart';
import 'package:fluffychat/routes/world/map_pin_obstacle.dart';
import 'package:fluffychat/routes/world/map_pin_obstacles.dart';

/// #10319: the map's credits corner is drawn over the map, so the map's cards
/// and mid pins keep clear of flutter_map's info button and of its logo beside
/// it. flutter_map draws both inside its attribution widget, so these tests
/// hold the mark to where it really draws them, in either reading direction.
void main() {
  final logoFinder = find.byWidgetPredicate(
    (widget) =>
        widget is Image &&
        widget.image is AssetImage &&
        (widget.image as AssetImage).assetName.endsWith('flutter_map_logo.png'),
  );

  Future<void> pumpCredits(
    WidgetTester tester, {
    required TextDirection direction,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        // The app's theme: the info button's size follows its tap targets.
        builder: (context, child) => Theme(
          data: FluffyThemes.buildTheme(
            context,
            Brightness.light,
            Colors.deepPurple,
          ),
          child: Directionality(textDirection: direction, child: child!),
        ),
        home: const Scaffold(
          body: Stack(
            children: [Positioned(left: 0, bottom: 0, child: MapCredits())],
          ),
        ),
      ),
    );
    // Load the logo, so the row is laid out as the app draws it: an image that
    // has not loaded is drawn zero wide.
    await tester.runAsync(
      () => precacheImage(
        tester.widget<Image>(logoFinder).image,
        tester.element(logoFinder),
      ),
    );
    await tester.pump();
  }

  /// [inner] lies inside one of the marked rectangles.
  bool isMarked(WidgetTester tester, Rect inner) => MapPinObstacles.instance
      .rectsIn(tester.renderObject<RenderBox>(find.byType(Scaffold)))
      .any(
        (rect) =>
            rect.inflate(0.01).contains(inner.topLeft) &&
            rect.inflate(0.01).contains(inner.bottomRight),
      );

  // A phone's padded tap targets and a computer's plain ones.
  final platforms = TargetPlatformVariant({
    TargetPlatform.android,
    TargetPlatform.macOS,
  });

  for (final direction in TextDirection.values) {
    testWidgets(
      'flutter_map\'s logo is marked where it is drawn (${direction.name})',
      (tester) async {
        await pumpCredits(tester, direction: direction);
        final logo = tester.getRect(logoFinder);
        expect(
          tester.getSize(logoFinder),
          const Size.square(24),
          reason: 'the logo loaded',
        );
        expect(isMarked(tester, logo), isTrue, reason: 'logo at $logo');
      },
      variant: platforms,
    );

    testWidgets('the info button is marked (${direction.name})', (
      tester,
    ) async {
      await pumpCredits(tester, direction: direction);
      final button = tester.getRect(
        find.widgetWithIcon(IconButton, Icons.info_outlined),
      );
      expect(isMarked(tester, button), isTrue, reason: 'button at $button');
    }, variant: platforms);
  }

  group('above the phone\'s bottom menu (#10375)', () {
    // A phone's screen, and the bar across the map's top.
    const screen = Size(390, 664);
    const topBand = 114.0;
    const menuKey = ValueKey('menu');
    final infoButton = find.widgetWithIcon(IconButton, Icons.info_outlined);

    // The map with the credits, and over it the bottom menu as the
    // app draws it: inset from the screen's sides and bottom, [menuHeight]
    // tall, with a search box riding above it when [searchBox] is set.
    Future<void> pumpMap(
      WidgetTester tester, {
      required double? menuHeight,
      bool searchBox = false,
      bool map = true,
      bool phoneLayout = true,
      EdgeInsets safeArea = EdgeInsets.zero,
    }) async {
      tester.view.physicalSize = screen;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(padding: safeArea),
            child: Theme(
              data: FluffyThemes.buildTheme(
                context,
                Brightness.light,
                Colors.deepPurple,
              ),
              child: child!,
            ),
          ),
          home: Scaffold(
            body: Stack(
              fit: StackFit.expand,
              children: [
                // A real map with no tiles: the info button needs one to
                // open, and the slot reads the map's own stack.
                if (map)
                  FlutterMap(
                    children: [
                      MapCreditsSlot(
                        phoneLayout: phoneLayout,
                        topBandHeight: topBand,
                      ),
                    ],
                  ),
                if (menuHeight != null)
                  SafeArea(
                    child: Align(
                      alignment: Alignment.bottomCenter,
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (searchBox) ...[
                              const MapPinObstacle(
                                inBottomMenu: true,
                                child: SizedBox(height: 48),
                              ),
                              const SizedBox(height: 8),
                            ],
                            MapPinObstacle(
                              key: menuKey,
                              inBottomMenu: true,
                              child: SizedBox(height: menuHeight),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      );
      // The menu's place is read after the frame that lays it out.
      await tester.pump();
      await tester.pump();
    }

    // The menu row alone, then with a course's sheet at its peek and at a
    // taller rest.
    for (final menuHeight in [64.0, 64.0 + 172.0, 400.0]) {
      testWidgets('the info button sits above a $menuHeight px menu', (
        tester,
      ) async {
        await pumpMap(tester, menuHeight: menuHeight);
        final button = tester.getRect(infoButton);
        final menu = tester.getRect(find.byKey(menuKey));
        expect(button.bottom, lessThanOrEqualTo(menu.top));
        expect(menu.top - button.bottom, lessThan(8), reason: 'just above');
        expect(button.top, greaterThanOrEqualTo(topBand));

        await tester.tap(infoButton);
        await tester.pumpAndSettle();
        // Open, the button becomes a close button, and the credits list is
        // on the screen in full.
        expect(find.byIcon(Icons.cancel_outlined), findsOneWidget);
        for (final credit in MapTiles.credits) {
          final line = tester.getRect(find.text('© ${credit.name}'));
          expect((Offset.zero & screen).contains(line.topLeft), isTrue);
          expect((Offset.zero & screen).contains(line.bottomRight), isTrue);
        }
      }, variant: TargetPlatformVariant.only(TargetPlatform.android));
    }

    testWidgets('it sits above the search box riding the menu', (tester) async {
      await pumpMap(tester, menuHeight: 64, searchBox: true);
      final button = tester.getRect(infoButton);
      final menu = tester.getRect(find.byKey(menuKey));
      expect(button.bottom, lessThanOrEqualTo(menu.top - 8 - 48));
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));

    testWidgets('it follows the sheet as the sheet grows and shrinks', (
      tester,
    ) async {
      await pumpMap(tester, menuHeight: 64);
      await pumpMap(tester, menuHeight: 300);
      expect(
        tester.getRect(infoButton).bottom,
        lessThanOrEqualTo(tester.getRect(find.byKey(menuKey)).top),
      );
      await pumpMap(tester, menuHeight: 64);
      final gap =
          tester.getRect(find.byKey(menuKey)).top -
          tester.getRect(infoButton).bottom;
      expect(gap, inInclusiveRange(0, 8));
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));

    testWidgets('a map drawn after the menu places it above the menu', (
      tester,
    ) async {
      await pumpMap(tester, menuHeight: 64 + 172, map: false);
      await pumpMap(tester, menuHeight: 64 + 172);
      final gap =
          tester.getRect(find.byKey(menuKey)).top -
          tester.getRect(infoButton).bottom;
      expect(gap, inInclusiveRange(0, 8));
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));

    testWidgets('it is never drawn in the corner behind the menu', (
      tester,
    ) async {
      tester.view.physicalSize = screen;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      // The first frame, before anything is laid out to place it against.
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Stack(
              fit: StackFit.expand,
              children: [
                FlutterMap(
                  children: const [
                    MapCreditsSlot(phoneLayout: true, topBandHeight: topBand),
                  ],
                ),
                const Align(
                  alignment: Alignment.bottomCenter,
                  child: MapPinObstacle(
                    key: menuKey,
                    inBottomMenu: true,
                    child: SizedBox(height: 200, width: 300),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      expect(find.byType(MapCredits), findsNothing);
      await tester.pump();
      await tester.pump();
      expect(
        tester.getRect(infoButton).bottom,
        lessThanOrEqualTo(tester.getRect(find.byKey(menuKey)).top),
      );
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));

    testWidgets('a bottom safe area is counted once', (tester) async {
      await pumpMap(
        tester,
        menuHeight: 64,
        safeArea: const EdgeInsets.only(bottom: 34),
      );
      final gap =
          tester.getRect(find.byKey(menuKey)).top -
          tester.getRect(infoButton).bottom;
      expect(gap, inInclusiveRange(0, 8));
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));

    testWidgets('a sheet that leaves no map above it hides the credits', (
      tester,
    ) async {
      // The sheet at full height stops 12 px under the top bar.
      await pumpMap(tester, menuHeight: screen.height - topBand - 12 - 12);
      expect(find.byType(MapCredits), findsNothing);

      await pumpMap(tester, menuHeight: 64 + 172);
      expect(infoButton, findsOneWidget);
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));

    testWidgets('on a wide screen it sits in the corner', (tester) async {
      await pumpMap(tester, menuHeight: null, phoneLayout: false);
      expect(tester.getRect(infoButton).bottom, screen.height - 4);
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    testWidgets('a phone with no bottom menu, a page over the map, hides it', (
      tester,
    ) async {
      await pumpMap(tester, menuHeight: null);
      expect(find.byType(MapCredits), findsNothing);
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));
  });
}
