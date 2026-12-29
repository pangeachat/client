import 'dart:ui';

import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';

import 'package:fluffychat/features/quests/models/quest_activity_card.dart';
import 'package:fluffychat/routes/world/map_view_wrap.dart';

/// #10374 — a view that crosses the date line shows both sides of it, so a
/// pin on either side is in view, projects onto the screen, and is asked for
/// in the map read.
void main() {
  // The screen size the bug was reported at. At zoom 3 one world is 2048 px
  // wide, so this view spans 270 degrees of longitude.
  const screen = Size(1536, 730);
  const worldWidth = 2048.0;

  MapCamera cameraAt(double longitude) => MapCamera(
    crs: const Epsg3857(),
    center: LatLng(0, longitude),
    zoom: 3,
    rotation: 0,
    nonRotatedSize: screen,
  );

  const americas = LatLng(19, -99);
  const asia = LatLng(35, 139);
  const africa = LatLng(0, 20);

  group('containsWrapped', () {
    test('a view centred west of the date line holds a pin east of it', () {
      final bounds = cameraAt(170).visibleBounds;
      expect(
        bounds.contains(americas),
        isFalse,
        reason: "flutter_map's own test is the one that fails here",
      );
      expect(bounds.containsWrapped(americas), isTrue);
      expect(bounds.containsWrapped(asia), isTrue);
    });

    test('a view centred east of the date line holds a pin west of it', () {
      final bounds = cameraAt(-170).visibleBounds;
      expect(bounds.containsWrapped(asia), isTrue);
      expect(bounds.containsWrapped(americas), isTrue);
    });

    test('a pin outside the view stays outside', () {
      // 170 +- 135 covers 35E eastward to 55W: Africa at 20E is off screen.
      expect(cameraAt(170).visibleBounds.containsWrapped(africa), isFalse);
      expect(
        cameraAt(170).visibleBounds.containsWrapped(const LatLng(89, -99)),
        isFalse,
        reason: 'latitude does not wrap',
      );
    });

    test('a view away from the date line agrees with flutter_map', () {
      final bounds = cameraAt(0).visibleBounds;
      for (final point in [americas, asia, africa]) {
        expect(bounds.containsWrapped(point), bounds.contains(point));
      }
    });

    test('a view wider than the world holds every longitude', () {
      final bounds = LatLngBounds.worldSafe(
        north: 60,
        south: -60,
        longitudeCenter: 170,
        longitudeWidth: 400,
      );
      for (final point in [americas, asia, africa]) {
        expect(bounds.containsWrapped(point), isTrue);
      }
    });
  });

  group('cardsInView', () {
    QuestActivityCard cardAt(String id, LatLng? point) => QuestActivityCard(
      activityId: id,
      title: id,
      l2: 'es',
      coordinates: point == null ? null : [point.longitude, point.latitude],
      learningObjectiveRefs: const [],
    );

    test('keeps the cards on both sides of the date line', () {
      // What the ranking pass draws from and the empty-map card counts: with
      // flutter_map's own test, the Americas card was dropped here, so its pin
      // never drew and the map said its matches were outside the view.
      final cards = [
        cardAt('americas', americas),
        cardAt('asia', asia),
        cardAt('africa', africa),
        cardAt('unplaced', null),
      ];
      expect(
        cardsInView(
          cards,
          cameraAt(170).visibleBounds,
        ).map((card) => card.activityId),
        ['americas', 'asia'],
      );
    });

    test('is empty when every card is outside the view', () {
      expect(
        cardsInView([cardAt('africa', africa)], cameraAt(170).visibleBounds),
        isEmpty,
      );
    });
  });

  group('wrappedWest and wrappedEast', () {
    test('west is greater than east when the view crosses the date line', () {
      final bounds = cameraAt(170).visibleBounds;
      // The camera floors its centre to a whole pixel, hence the tolerance.
      expect(bounds.wrappedWest, closeTo(35, 0.2));
      expect(bounds.wrappedEast, closeTo(-55, 0.2));
      expect(
        bounds.east,
        180,
        reason: "flutter_map's own edge stops at the date line",
      );
    });

    test('a view away from the date line keeps its own edges', () {
      final bounds = cameraAt(0).visibleBounds;
      expect(bounds.wrappedWest, closeTo(bounds.west, 1e-6));
      expect(bounds.wrappedEast, closeTo(bounds.east, 1e-6));
    });

    test('a view wider than the world asks for every longitude', () {
      final bounds = LatLngBounds.worldSafe(
        north: 60,
        south: -60,
        longitudeCenter: 170,
        longitudeWidth: 400,
      );
      expect(bounds.wrappedWest, -180);
      expect(bounds.wrappedEast, 180);
    });
  });

  group('wrappedScreenOffset', () {
    test('a pin across the date line lands on screen', () {
      final camera = cameraAt(170);
      const pin = LatLng(0, -170); // 20 degrees east of the centre
      expect(
        camera.latLngToScreenOffset(pin).dx,
        lessThan(0),
        reason: "flutter_map's own projection is a world away",
      );
      final offset = camera.wrappedScreenOffset(pin);
      expect(offset.dx, closeTo(screen.width / 2 + worldWidth * 20 / 360, 1));
      expect(offset.dy, closeTo(screen.height / 2, 1));
    });

    test('the same holds from the other side', () {
      final offset = cameraAt(-170).wrappedScreenOffset(const LatLng(0, 170));
      expect(offset.dx, closeTo(screen.width / 2 - worldWidth * 20 / 360, 1));
    });

    test('a pin on the centre side projects as flutter_map does', () {
      final camera = cameraAt(170);
      final own = camera.latLngToScreenOffset(asia);
      final wrapped = camera.wrappedScreenOffset(asia);
      expect(wrapped.dx, closeTo(own.dx, 1e-6));
      expect(wrapped.dy, closeTo(own.dy, 1e-6));
    });
  });
}
