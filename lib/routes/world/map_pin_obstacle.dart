import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

import 'package:fluffychat/routes/world/map_pin_obstacles.dart';

/// Marks a control drawn over the world map (a bar, a button, the phone's
/// bottom menu) as one the map's cards and mid pins keep clear of
/// (world-map.instructions.md, "Small, mid and large pins"). The map reads
/// where every mounted one sits each time it places its pins
/// ([MapPinObstacles.rectsIn]), so a control that grows or moves, such as the
/// phone's course sheet dragged taller, is avoided at the size and place it is
/// drawn.
///
/// Wrap the control's visible box, not a slot around it: a wrapper that fills
/// the map would cover every pin. A control drawn at zero size covers nothing.
class MapPinObstacle extends SingleChildRenderObjectWidget {
  const MapPinObstacle({
    super.key,
    this.inBottomMenu = false,
    required Widget super.child,
  });

  /// The control is part of the phone's bottom menu, which spans the screen's
  /// width: the menu row, a sheet open over it, the search box riding above.
  /// The map's credits sit above the highest of these
  /// ([MapPinObstacles.bottomMenuTopIn]).
  final bool inBottomMenu;

  @override
  RenderProxyBox createRenderObject(BuildContext context) =>
      _RenderMapPinObstacle(inBottomMenu: inBottomMenu);

  @override
  void updateRenderObject(BuildContext context, RenderObject renderObject) =>
      (renderObject as _RenderMapPinObstacle).inBottomMenu = inBottomMenu;
}

/// Listed in [MapPinObstacles] while attached, which compares where it sits
/// after every frame.
class _RenderMapPinObstacle extends RenderProxyBox {
  _RenderMapPinObstacle({required bool inBottomMenu})
    : _inBottomMenu = inBottomMenu;

  bool _inBottomMenu;
  set inBottomMenu(bool value) {
    if (value == _inBottomMenu) return;
    _inBottomMenu = value;
    if (attached) MapPinObstacles.instance.add(this, inBottomMenu: value);
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    MapPinObstacles.instance.add(this, inBottomMenu: _inBottomMenu);
  }

  @override
  void detach() {
    MapPinObstacles.instance.remove(this);
    super.detach();
  }
}
