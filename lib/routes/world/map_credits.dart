import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import 'package:flutter_map/flutter_map.dart';
import 'package:url_launcher/url_launcher_string.dart';

import 'package:fluffychat/pangea/common/utils/map_tiles.dart';
import 'package:fluffychat/routes/world/map_pin_obstacle.dart';
import 'package:fluffychat/routes/world/map_pin_obstacles.dart';
import 'package:fluffychat/utils/platform_infos.dart';

/// Where [MapCredits] sits in the map's stack: its bottom-left corner, lifted
/// on a phone to sit above the bottom menu at the height the menu is drawn
/// (the menu row, a sheet open over it at any of its resting heights, the
/// search box riding above), so the info button is never behind a sheet
/// (#10375, #7218).
///
/// A sheet at full height leaves no map above it. The credits then go, with
/// the map they credit, and come back when the sheet is lowered: the button
/// would otherwise sit over the top bar.
///
/// Where the phone's layout shows no bottom menu, a page covers the map, and
/// the credits go too: in the corner their edge would show past the page.
///
/// The menu is laid out after the map, so its top edge is read from the last
/// frame, and a moving sheet leads the credits by one frame.
class MapCreditsSlot extends StatefulWidget {
  const MapCreditsSlot({
    super.key,
    required this.phoneLayout,
    required this.topBandHeight,
  });

  /// The screen is laid out as a phone's, with the bottom menu over the map,
  /// not as a wide screen's, where nothing is drawn over the map's corner.
  final bool phoneLayout;

  /// The height of the bar across the map's top, under the top safe area,
  /// that the credits must stay below.
  final double topBandHeight;

  @override
  State<MapCreditsSlot> createState() => _MapCreditsSlotState();
}

class _MapCreditsSlotState extends State<MapCreditsSlot> {
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: MapPinObstacles.instance,
    builder: (context, _) {
      // The stack this slot is a child of, which the map fills.
      final stack = context.findAncestorRenderObjectOfType<RenderStack>();
      if (stack == null || !stack.hasSize) {
        // The map's first frame: nothing is laid out to place the credits
        // against, and a menu drawn before the map will not announce itself
        // again. Place them once the frame is.
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) setState(() {});
        });
        return const SizedBox.shrink();
      }
      final padding = MediaQuery.paddingOf(context);
      final menuTop = MapPinObstacles.instance.bottomMenuTopIn(stack);
      if (!widget.phoneLayout) {
        return const Positioned(left: 0, bottom: 0, child: MapCredits());
      }
      if (menuTop == null) return const SizedBox.shrink();
      final roomAboveMenu = menuTop - padding.top - widget.topBandHeight;
      if (roomAboveMenu < MapCredits.rowHeight(context)) {
        return const SizedBox.shrink();
      }
      return Positioned(
        left: 0,
        // [MapCredits] adds the bottom safe area itself, and a menu that
        // sits on that safe area already clears it.
        bottom: math.max(0.0, stack.size.height - menuTop - padding.bottom),
        child: const MapCredits(),
      );
    },
  );
}

/// The map's credits in its bottom-left corner: flutter_map's info button,
/// which opens the tile sources' credits (#8603), beside flutter_map's own
/// logo, over a grey disc that keeps the button visible on a dark map.
///
/// The button and the logo are marked as one box drawn over the map
/// ([MapPinObstacle]), so the map's cards and mid pins keep clear of them
/// (#10319). The attribution widget cannot be marked whole: it lays out its
/// closed credits list too, invisible, so its box is far larger than what it
/// draws.
class MapCredits extends StatelessWidget {
  const MapCredits({super.key});

  /// How flutter_map's [RichAttributionWidget] (8.2) draws the button and the
  /// logo: in one row inset by [_rowInset] from the corner, the button first
  /// in the reading direction, then a gap of a tenth of the logo's height and
  /// the logo. The row is as tall as the button; the logo is [_logoSize]
  /// square, the widget's default `permanentHeight`.
  static const double _rowInset = 4;
  static const double _logoSize = 24;

  /// The info button is an IconButton: 40 px, or 48 where the theme pads tap
  /// targets (on phones and tablets, in the app and in their browsers).
  static double _infoButtonSize(BuildContext context) =>
      Theme.of(context).materialTapTargetSize == MaterialTapTargetSize.padded
      ? kMinInteractiveDimension
      : 40.0;

  /// The height the button and the logo take from the corner up.
  static double rowHeight(BuildContext context) =>
      _rowInset + _infoButtonSize(context);

  @override
  Widget build(BuildContext context) {
    final infoButtonSize = _infoButtonSize(context);
    return SafeArea(
      child: Stack(
        children: [
          // Background so attributions button
          // is visible in dark mode
          Positioned(
            left: PlatformInfos.isMobile ? 12 : 8,
            bottom: PlatformInfos.isMobile ? 12 : 8,
            child: Container(
              height: 32,
              width: 32,
              decoration: BoxDecoration(
                color: const Color.fromARGB(130, 135, 135, 135),
                shape: BoxShape.circle,
              ),
            ),
          ),
          // The row's footprint for pin placement, the same in either reading
          // direction, and over the disc: flutter_map draws the button and
          // the logo inside the attribution widget, out of reach.
          Positioned(
            left: _rowInset,
            bottom: _rowInset,
            child: MapPinObstacle(
              child: SizedBox(
                width: infoButtonSize + _logoSize * 0.1 + _logoSize,
                height: infoButtonSize,
              ),
            ),
          ),
          // Pointer-only, like everything drawn in this
          // ExcludeSemantics'd subtree: the widget's internal
          // expand button is a focusable the exclusion hides
          // from AT but NOT from Tab order, and its bottom-left
          // position slotted it (invisibly focused) between the
          // pin layer's single stop and the search bar (2.4.7,
          // #8714 — the composed traversal test guards this).
          ExcludeFocus(
            child: RichAttributionWidget(
              // #7218: bottom-LEFT so the attribution and its expand popup don't
              // sit under the bottom-right zoom/World controls (where it was
              // covered and hard to read, especially in dark mode).
              alignment: AttributionAlignment.bottomLeft,
              // Each credit needs its link (#8603); a dead
              // onTap renders the credit without its target.
              attributions: [
                for (final credit in MapTiles.credits)
                  TextSourceAttribution(
                    credit.name,
                    onTap: () => launchUrlString(credit.url),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
