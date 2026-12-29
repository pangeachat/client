import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/routes/world/map_credits.dart';
import 'package:fluffychat/routes/world/map_pin_obstacles.dart';

/// #10319: the map's credits corner is drawn over the map, so the map's cards
/// and mid pins keep clear of the info button's disc and of flutter_map's logo
/// beside it. flutter_map draws both inside its attribution widget, so these
/// tests hold the marks to where it really draws them.
void main() {
  Future<void> pumpCredits(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        // The app's theme: the info button's size follows its tap targets.
        builder: (context, child) => Theme(
          data: FluffyThemes.buildTheme(
            context,
            Brightness.light,
            Colors.deepPurple,
          ),
          child: child!,
        ),
        home: const Scaffold(
          body: Stack(
            children: [Positioned(left: 0, bottom: 0, child: MapCredits())],
          ),
        ),
      ),
    );
  }

  List<Rect> marked(WidgetTester tester) => MapPinObstacles.instance.rectsIn(
    tester.renderObject<RenderBox>(find.byType(Scaffold)),
  );

  // A phone's padded tap targets and a computer's plain ones.
  final platforms = TargetPlatformVariant({
    TargetPlatform.android,
    TargetPlatform.macOS,
  });

  testWidgets('flutter_map\'s logo is marked where it is drawn', (
    tester,
  ) async {
    await pumpCredits(tester);
    final logo = find.byWidgetPredicate(
      (widget) =>
          widget is Image &&
          widget.image is AssetImage &&
          (widget.image as AssetImage).assetName.endsWith(
            'flutter_map_logo.png',
          ),
    );
    // The logo is 24 px square once its image loads. Until then its box is as
    // tall but empty, so its square is read from its corner.
    final square = tester.getTopLeft(logo) & const Size.square(24);
    expect(
      marked(tester).any(
        (rect) =>
            rect.inflate(0.01).contains(square.topLeft) &&
            rect.inflate(0.01).contains(square.bottomRight),
      ),
      isTrue,
      reason: 'logo at $square, marks at ${marked(tester)}',
    );
  }, variant: platforms);

  testWidgets('the info button sits on its marked disc', (tester) async {
    await pumpCredits(tester);
    final icon = tester.getCenter(find.byIcon(Icons.info_outlined));
    expect(marked(tester).any((rect) => rect.contains(icon)), isTrue);
  }, variant: platforms);
}
