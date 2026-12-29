import 'package:flutter/widgets.dart';

import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';

import 'package:fluffychat/routes/world/map_cover.dart';
import 'package:fluffychat/routes/world/world_map_constants.dart';

/// The empty-view card's "Zoom out" must leave a matching pin where the
/// learner can see it, or the card stays up and the button does nothing
/// (#10372). Each case builds the camera the move asks for, as the map would
/// hold it (latitude contained, [CameraConstraint.containLatitude]), and
/// tests where the pins land against what covers the map.
void main() {
  const mexicoCity = LatLng(19.43, -99.13);
  const bogota = LatLng(4.71, -74.07);
  const tokyo = LatLng(35.68, 139.69);
  const sydney = LatLng(-33.87, 151.21);

  // A 390x664 phone with a course open: the sheet at its peek, the notice
  // card above it, the analytics bar on top.
  const phone = Size(390, 664);
  const phoneCover = MapCover(
    area: Rect.fromLTRB(0, 0, 390, 664),
    covered: [
      Rect.fromLTRB(0, 0, 390, 56),
      Rect.fromLTRB(12, 284, 378, 396),
      Rect.fromLTRB(0, 404, 390, 664),
    ],
  );

  // 1024x700 with Chats open: the rail and the panel cover the left 547 px,
  // so the middle of the screen is under the panel.
  const laptop = Size(1024, 700);
  const laptopCover = MapCover(
    area: Rect.fromLTRB(547, 0, 1024, 700),
    covered: [Rect.fromLTRB(547, 0, 1024, 120)],
  );

  int shown(
    Size size,
    MapCover cover,
    List<LatLng> points,
    ({LatLng center, double zoom}) target,
  ) {
    const crs = Epsg3857();
    final camera = MapCamera(
      crs: crs,
      center: target.center,
      zoom: target.zoom,
      rotation: 0,
      nonRotatedSize: size,
    );
    final constrained =
        const CameraConstraint.containLatitude(90, -90).constrain(camera) ??
        camera;
    // The card's own test ([WorldMapController.emptyVerdict]): the move
    // must leave the card nothing to say.
    final worldWidth = WorldMapConstants.worldWidthAt(target.zoom);
    return points
        .where(
          (point) => cover.showsOnAnyCopy(
            constrained.latLngToScreenOffset(point),
            worldWidth,
          ),
        )
        .length;
  }

  ({LatLng center, double zoom})? reveal(
    Size size,
    MapCover cover,
    List<LatLng> points, {
    required double preferredZoom,
  }) => WorldMapConstants.revealCamera(
    mapSize: size,
    cover: cover,
    points: points,
    preferredZoom: preferredZoom,
    minZoom: WorldMapConstants.minZoomFor(size),
  );

  group('a course on a phone', () {
    final floor = WorldMapConstants.minZoomFor(phone);

    for (final pin in [mexicoCity, bogota, sydney]) {
      test('shows a lone pin from the zoom floor: $pin', () {
        final target = reveal(phone, phoneCover, [pin], preferredZoom: floor)!;
        expect(shown(phone, phoneCover, [pin], target), 1);
      });
    }

    test('keeps the zoom when a pan is enough', () {
      final target = reveal(phone, phoneCover, [mexicoCity], preferredZoom: 6)!;
      expect(target.zoom, 6);
      expect(shown(phone, phoneCover, [mexicoCity], target), 1);
    });

    test('shows one of two pins too far apart to share the screen', () {
      for (final pair in [
        [mexicoCity, tokyo],
        [mexicoCity, sydney],
      ]) {
        final target = reveal(phone, phoneCover, pair, preferredZoom: 3)!;
        expect(shown(phone, phoneCover, pair, target), greaterThan(0));
      }
    });

    test('zooms out when that shows more pins', () {
      final pair = [mexicoCity, bogota];
      final target = reveal(phone, phoneCover, pair, preferredZoom: 10)!;
      expect(target.zoom, lessThan(10));
      expect(shown(phone, phoneCover, pair, target), 2);
    });
  });

  group('the world map with a panel over the middle', () {
    final floor = WorldMapConstants.minZoomFor(laptop);

    test('puts a lone match in the open map, not under the panel', () {
      for (final pin in [mexicoCity, sydney]) {
        final target = reveal(laptop, laptopCover, [
          pin,
        ], preferredZoom: floor)!;
        expect(shown(laptop, laptopCover, [pin], target), 1);
      }
    });

    test('stays at the floor when the floor shows the match', () {
      final target = reveal(laptop, laptopCover, [
        mexicoCity,
      ], preferredZoom: floor)!;
      expect(target.zoom, floor);
    });
  });

  test('nothing to show: no move', () {
    expect(reveal(phone, phoneCover, [], preferredZoom: 3), isNull);
    const closed = MapCover(
      area: Rect.fromLTRB(0, 0, 390, 664),
      covered: [Rect.fromLTRB(0, 0, 390, 664)],
    );
    expect(reveal(phone, closed, [mexicoCity], preferredZoom: 3), isNull);
  });
}
