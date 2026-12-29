import 'package:flutter/widgets.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/routes/world/map_cover.dart';

/// #10372: which part of the map a learner can see, for the "matches outside
/// your view" notice and the course focus fit. A pin inside the map's
/// rectangle but under the rail, a panel or the phone's sheet is not seen.
void main() {
  group('MapCover.shows', () {
    // 1280x580 with only the rail drawn: a short bar at the left.
    const rail = Rect.fromLTWH(8, 8, 64, 300);
    const cover = MapCover(
      area: Rect.fromLTRB(12, 12, 1268, 568),
      covered: [rail],
    );

    test('a pin on the open map is seen', () {
      expect(cover.shows(const Offset(640, 290)), isTrue);
    });

    test('a pin under the rail is not seen', () {
      expect(cover.shows(const Offset(40, 150)), isFalse);
    });

    test('a pin below the rail, in its column, is seen', () {
      expect(cover.shows(const Offset(40, 400)), isTrue);
    });

    test('a pin off screen, or under an open panel, is not seen', () {
      expect(cover.shows(const Offset(1400, 290)), isFalse);
      // The area starts where the open panels end.
      const beside = MapCover(
        area: Rect.fromLTRB(812, 12, 1012, 688),
        covered: [],
      );
      expect(beside.shows(const Offset(400, 350)), isFalse);
    });
  });

  test('showsOnAnyCopy counts the copy of the world to either side', () {
    // 1024 wide with a panel over the left 547: the pin's nearest copy
    // projects off the left edge, and the next copy east is in the open map.
    const cover = MapCover(area: Rect.fromLTRB(547, 0, 1024, 700), covered: []);
    const point = Offset(-239, 459);
    expect(cover.shows(point), isFalse);
    expect(cover.showsOnAnyCopy(point, 1024), isTrue);
    expect(cover.showsOnAnyCopy(point, 4096), isFalse);
  });

  group('MapCover.largestOpenRect', () {
    test('with nothing drawn over it, the whole area', () {
      const area = Rect.fromLTRB(0, 0, 400, 800);
      expect(const MapCover(area: area, covered: []).largestOpenRect, area);
    });

    test('a phone: between the bar at the top and the sheet at the bottom', () {
      const cover = MapCover(
        area: Rect.fromLTRB(12, 12, 378, 652),
        covered: [
          Rect.fromLTWH(12, 12, 366, 56), // analytics bar
          Rect.fromLTWH(12, 404, 366, 248), // course sheet and rail
        ],
      );
      expect(cover.largestOpenRect, const Rect.fromLTRB(12, 68, 378, 404));
    });

    test('a wide screen: beside the rail, not the strip below it', () {
      const cover = MapCover(
        area: Rect.fromLTRB(12, 12, 1268, 568),
        covered: [Rect.fromLTWH(8, 8, 64, 300)],
      );
      expect(cover.largestOpenRect, const Rect.fromLTRB(72, 12, 1268, 568));
    });

    test('a narrow strip beside a panel: below the cluster in its corner', () {
      // 1024x700 with the course card open: the map shows only between the
      // card and the right edge, and the cluster takes that strip's top.
      const cover = MapCover(
        area: Rect.fromLTRB(812, 12, 1012, 688),
        covered: [Rect.fromLTWH(760, 8, 256, 64)],
      );
      expect(cover.largestOpenRect, const Rect.fromLTRB(812, 72, 1012, 688));
    });

    test('a control outside the area changes nothing', () {
      const area = Rect.fromLTRB(100, 0, 400, 300);
      const cover = MapCover(
        area: area,
        covered: [Rect.fromLTWH(0, 0, 80, 300)],
      );
      expect(cover.largestOpenRect, area);
    });

    test('nothing left open: null', () {
      const area = Rect.fromLTRB(0, 0, 400, 800);
      expect(const MapCover(area: area, covered: [area]).largestOpenRect, null);
    });
  });

  group('MapCover.fitPadding', () {
    test('pads to the open rect plus the fit margin', () {
      const cover = MapCover(
        area: Rect.fromLTRB(12, 12, 378, 652),
        covered: [Rect.fromLTWH(12, 404, 366, 248)],
      );
      expect(
        cover.fitPadding(const Size(390, 664)),
        const EdgeInsets.fromLTRB(
          12 + MapCover.fitMargin,
          12 + MapCover.fitMargin,
          12 + MapCover.fitMargin,
          260 + MapCover.fitMargin,
        ),
      );
    });

    test('in a narrow opening the margin shrinks, so the fit keeps room', () {
      // The 1024x700 case: a 200 px strip. A fixed 64 px margin on a strip
      // narrower than 128 px would leave the fit a negative width.
      const mapSize = Size(1024, 700);
      const cover = MapCover(
        area: Rect.fromLTRB(912, 12, 1012, 688),
        covered: [],
      );
      final padding = cover.fitPadding(mapSize);
      final fitInto = padding.deflateRect(Offset.zero & mapSize);
      expect(fitInto.width, greaterThan(0));
      expect(fitInto.center.dx, closeTo(962, 0.01));
      expect(cover.shows(fitInto.center), isTrue);
    });

    test('with nothing left open, pads to the area', () {
      const area = Rect.fromLTRB(0, 0, 400, 800);
      const cover = MapCover(area: area, covered: [area]);
      final fitInto = cover
          .fitPadding(const Size(400, 800))
          .deflateRect(Offset.zero & const Size(400, 800));
      expect(fitInto.center, area.center);
    });
  });
}
