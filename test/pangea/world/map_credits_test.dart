import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/routes/world/map_credits.dart';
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
}
