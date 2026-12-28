import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

import 'package:fluffychat/routes/world/map_pin_obstacles.dart';

/// Marks a control drawn over the world map (a bar, a button, the phone's
/// bottom menu) as one the map's cards and mid pins keep clear of
/// (world-map.instructions.md, "Small, mid and large pins"). The map reads
/// where every mounted one sits each time it places its pins
/// ([MapPinObstacles.rectsIn]), so a control that grows, such as the search
/// box with a notice under it or a phone sheet dragged taller, is avoided at
/// the size it is drawn.
///
/// Wrap the control's visible box, not a slot around it: a wrapper that fills
/// the map would cover every pin. A control drawn at zero size covers nothing.
class MapPinObstacle extends SingleChildRenderObjectWidget {
  const MapPinObstacle({super.key, required Widget super.child});

  @override
  RenderProxyBox createRenderObject(BuildContext context) =>
      _RenderMapPinObstacle();
}

/// Listed in [MapPinObstacles] while attached, which compares where it sits
/// after every frame.
class _RenderMapPinObstacle extends RenderProxyBox {
  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    MapPinObstacles.instance.add(this);
  }

  @override
  void detach() {
    MapPinObstacles.instance.remove(this);
    super.detach();
  }
}
