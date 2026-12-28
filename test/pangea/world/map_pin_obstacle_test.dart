import 'package:flutter/widgets.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/routes/world/map_pin_obstacle.dart';
import 'package:fluffychat/routes/world/map_pin_obstacles.dart';

/// #10319: a control drawn over the world map tells the map where it sits, so
/// the map's cards and mid pins keep clear of it, and tells it again when it
/// appears, moves, resizes or goes away.
void main() {
  final mapKey = GlobalKey();

  // A 400x300 stand-in for the map's view, 50 px in from the screen's left
  // edge and 20 down, with [obstacle] laid over it.
  Widget mapWith(Widget? obstacle) => Directionality(
    textDirection: TextDirection.ltr,
    child: Padding(
      padding: const EdgeInsets.only(left: 50, top: 20),
      child: Align(
        alignment: Alignment.topLeft,
        child: SizedBox(
          key: mapKey,
          width: 400,
          height: 300,
          child: Stack(children: [?obstacle]),
        ),
      ),
    ),
  );

  Widget obstacleAt(Rect rect, {Color color = const Color(0xFF000000)}) =>
      Positioned.fromRect(
        rect: rect,
        child: MapPinObstacle(child: ColoredBox(color: color)),
      );

  List<Rect> rectsInMap(WidgetTester tester) => MapPinObstacles.instance
      .rectsIn(tester.renderObject<RenderBox>(find.byKey(mapKey)));

  var changes = 0;
  void countChange() => changes++;

  setUp(() {
    changes = 0;
    MapPinObstacles.instance.addListener(countChange);
  });
  tearDown(() => MapPinObstacles.instance.removeListener(countChange));

  testWidgets('a control reports where it sits in the map', (tester) async {
    await tester.pumpWidget(
      mapWith(obstacleAt(const Rect.fromLTWH(30, 40, 100, 60))),
    );
    expect(rectsInMap(tester), [const Rect.fromLTWH(30, 40, 100, 60)]);
  });

  testWidgets('a control drawn at zero size covers nothing', (tester) async {
    await tester.pumpWidget(mapWith(obstacleAt(Rect.zero)));
    expect(rectsInMap(tester), isEmpty);
    expect(changes, 0);
  });

  testWidgets('the map hears when a control appears, moves, resizes or goes '
      'away', (tester) async {
    await tester.pumpWidget(mapWith(null));
    expect(changes, 0);

    await tester.pumpWidget(
      mapWith(obstacleAt(const Rect.fromLTWH(30, 40, 100, 60))),
    );
    expect(changes, 1, reason: 'appeared');

    await tester.pumpWidget(
      mapWith(obstacleAt(const Rect.fromLTWH(60, 40, 100, 60))),
    );
    expect(changes, 2, reason: 'moved');

    await tester.pumpWidget(
      mapWith(obstacleAt(const Rect.fromLTWH(60, 40, 100, 90))),
    );
    expect(changes, 3, reason: 'resized');
    expect(rectsInMap(tester), [const Rect.fromLTWH(60, 40, 100, 90)]);

    await tester.pumpWidget(mapWith(null));
    expect(changes, 4, reason: 'went away');
    expect(rectsInMap(tester), isEmpty);
  });

  testWidgets('the map hears when a control moves without being painted '
      'again', (tester) async {
    // A visible fade draws into its own layer. A parent that moves the fade,
    // as a taller top inset moves the phone's progress bar, moves that layer
    // whole and paints nothing inside it again.
    Widget barBelow(double inset) => mapWith(
      Positioned(
        top: 0,
        left: 0,
        right: 0,
        child: Padding(
          padding: EdgeInsets.only(top: inset),
          child: const AnimatedOpacity(
            opacity: 1,
            duration: Duration.zero,
            child: MapPinObstacle(child: SizedBox(height: 40)),
          ),
        ),
      ),
    );

    await tester.pumpWidget(barBelow(24));
    expect(changes, 1);

    await tester.pumpWidget(barBelow(48));
    expect(changes, 2);
    expect(rectsInMap(tester), [const Rect.fromLTWH(0, 48, 400, 40)]);
  });

  testWidgets('a control painted again in place is not reported', (
    tester,
  ) async {
    const rect = Rect.fromLTWH(30, 40, 100, 60);
    await tester.pumpWidget(mapWith(obstacleAt(rect)));
    expect(changes, 1);

    await tester.pumpWidget(
      mapWith(obstacleAt(rect, color: const Color(0xFFFFFFFF))),
    );
    expect(changes, 1);
  });
}
