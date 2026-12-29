import 'package:flutter/material.dart';

import 'package:flutter_map/flutter_map.dart';
import 'package:url_launcher/url_launcher_string.dart';

import 'package:fluffychat/pangea/common/utils/map_tiles.dart';
import 'package:fluffychat/routes/world/map_pin_obstacle.dart';
import 'package:fluffychat/utils/platform_infos.dart';

/// The map's credits in its bottom-left corner: flutter_map's info button,
/// which opens the tile sources' credits (#8603), beside flutter_map's own
/// logo, over a grey disc that keeps the button visible on a dark map.
///
/// The disc and the logo mark themselves as drawn over the map
/// ([MapPinObstacle]), so the map's cards and mid pins keep clear of them
/// (#10319). The attribution widget cannot be marked whole: it lays out its
/// closed credits list too, invisible, so its box is far larger than what it
/// draws.
class MapCredits extends StatelessWidget {
  const MapCredits({super.key});

  /// Where flutter_map's [RichAttributionWidget] (8.2) draws its logo: inset
  /// by [_rowInset], after its info button and a gap of a tenth of the logo's
  /// height, and centred on the button. The logo is [_logoSize] square, the
  /// widget's default `permanentHeight`.
  static const double _rowInset = 4;
  static const double _logoSize = 24;

  @override
  Widget build(BuildContext context) {
    // The info button is an IconButton: 40 px, or 48 where the theme pads tap
    // targets (on phones and tablets, in the app and in their browsers).
    final infoButtonSize =
        Theme.of(context).materialTapTargetSize == MaterialTapTargetSize.padded
        ? kMinInteractiveDimension
        : 40.0;
    return SafeArea(
      child: Stack(
        children: [
          // Background so attributions button
          // is visible in dark mode. It is also the info
          // button's footprint for pin placement.
          Positioned(
            left: PlatformInfos.isMobile ? 12 : 8,
            bottom: PlatformInfos.isMobile ? 12 : 8,
            child: MapPinObstacle(
              child: Container(
                height: 32,
                width: 32,
                decoration: BoxDecoration(
                  color: const Color.fromARGB(130, 135, 135, 135),
                  shape: BoxShape.circle,
                ),
              ),
            ),
          ),
          // The logo's footprint for pin placement: flutter_map draws it
          // inside the attribution widget, out of reach.
          Positioned(
            left: _rowInset + infoButtonSize + _logoSize * 0.1,
            bottom: _rowInset + (infoButtonSize - _logoSize) / 2,
            child: const MapPinObstacle(
              child: SizedBox.square(dimension: _logoSize),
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
