import 'package:flutter/rendering.dart';

import 'package:fluffychat/config/app_config.dart';
import 'package:fluffychat/features/support/report/counted_hold.dart';
import 'package:fluffychat/features/support/report/held_outline.dart';

/// Places the message of a counting hold the way a word card is placed
/// (WordCardPlacement): above what is held where it fits, else below. With
/// nothing to point at, or no room beside it, it goes to the end of the screen
/// the finger is not near. It never covers the finger.
class HoldMessageLayout extends SingleChildLayoutDelegate {
  final CountedHold hold;

  /// What the device or a keyboard covers at the edges.
  final EdgeInsets covered;

  const HoldMessageLayout({required this.hold, required this.covered});

  static const double _margin = 16;

  EdgeInsets get _edges => covered + const EdgeInsets.all(_margin);

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      constraints.deflate(_edges).loosen();

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    final free = _edges.deflateRect(Offset.zero & size);
    final highest = free.top;
    final lowest = free.bottom - childSize.height;
    double top;
    var center = free.center.dx;
    final held = hold.held;
    if (held == null) {
      top = _awayFromFinger(size, highest, lowest);
    } else {
      final clear = held
          .inflate(HeldOutline.reach)
          .expandToInclude(
            Rect.fromCircle(
              center: hold.finger,
              radius: HeldOutline.spotRadius,
            ),
          );
      final above = clear.top - AppConfig.wordCardGap - childSize.height;
      final below = clear.bottom + AppConfig.wordCardGap;
      if (above >= highest) {
        top = above;
        center = held.center.dx;
      } else if (below <= lowest) {
        top = below;
        center = held.center.dx;
      } else {
        top = _awayFromFinger(size, highest, lowest);
      }
    }
    final furthestRight = free.right - childSize.width;
    final left = center - childSize.width / 2;
    return Offset(
      furthestRight <= free.left
          ? free.left
          : left.clamp(free.left, furthestRight),
      top,
    );
  }

  double _awayFromFinger(Size size, double highest, double lowest) =>
      hold.finger.dy > size.height / 2 ? highest : lowest;

  @override
  bool shouldRelayout(HoldMessageLayout old) =>
      old.hold != hold || old.covered != covered;
}
