import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';

/// Every mounted [MapPinObstacle]: where the controls drawn over the world map
/// sit, for the pin placement passes (world-map.instructions.md, "Small, mid
/// and large pins"), and a notification after any frame in which one appeared,
/// moved, changed size or went away.
///
/// While any obstacle is mounted, their places on screen are compared after
/// every frame, from layout rather than paint: a parent can move a control
/// without painting it again, as when a fade moves its own layer whole. A
/// control laid out but not drawn (faded out, offstage) still counts.
class MapPinObstacles extends ChangeNotifier {
  MapPinObstacles._();

  static final MapPinObstacles instance = MapPinObstacles._();

  final Set<RenderBox> _boxes = {};

  /// The obstacles that are part of the phone's bottom menu
  /// ([MapPinObstacle.inBottomMenu]).
  final Set<RenderBox> _bottomMenuBoxes = {};

  /// Each obstacle's rect on screen at the last comparison; one with no area
  /// is left out.
  Map<RenderBox, Rect> _comparedRects = const {};

  /// A comparison after the next frame is pending.
  bool _compareScheduled = false;

  /// Lists [box] as an obstacle; [MapPinObstacle] adds its box on attach, and
  /// again when [inBottomMenu] changes.
  void add(RenderBox box, {required bool inBottomMenu}) {
    _boxes.add(box);
    final changed = inBottomMenu
        ? _bottomMenuBoxes.add(box)
        : _bottomMenuBoxes.remove(box);
    // The box may sit where it sat, so the comparison would see no change.
    if (changed) _bottomMenuChanged = true;
    _scheduleCompare();
  }

  /// Drops [box]; [MapPinObstacle] removes its box on detach.
  void remove(RenderBox box) {
    _boxes.remove(box);
    _bottomMenuBoxes.remove(box);
    _scheduleCompare();
  }

  /// An obstacle joined or left the bottom menu since the last comparison.
  bool _bottomMenuChanged = false;

  /// The top edge of the phone's bottom menu in [box]'s own coordinates: the
  /// highest of the obstacles marked [MapPinObstacle.inBottomMenu]. Null when
  /// none is drawn, as on a wide screen. Read from the last layout, like
  /// [rectsIn].
  double? bottomMenuTopIn(RenderBox box) {
    double? top;
    for (final obstacle in _bottomMenuBoxes) {
      if (!_hasArea(obstacle)) continue;
      final obstacleTop = MatrixUtils.transformRect(
        obstacle.getTransformTo(box),
        Offset.zero & obstacle.size,
      ).top;
      if (top == null || obstacleTop < top) top = obstacleTop;
    }
    return top;
  }

  /// Every obstacle's rect in [box]'s own coordinates: the space the map's
  /// camera projects pins into when [box] shares the map's origin. Read from
  /// the last layout; an obstacle not yet laid out, or drawn at zero size, is
  /// left out.
  List<Rect> rectsIn(RenderBox box) => [
    for (final obstacle in _boxes)
      if (_hasArea(obstacle))
        MatrixUtils.transformRect(
          obstacle.getTransformTo(box),
          Offset.zero & obstacle.size,
        ),
  ];

  static bool _hasArea(RenderBox box) =>
      box.attached && box.hasSize && !box.size.isEmpty;

  /// Compares after the next frame, whenever one comes: a post-frame callback
  /// does not ask for a frame, so an idle screen does no work.
  void _scheduleCompare() {
    if (_compareScheduled) return;
    _compareScheduled = true;
    SchedulerBinding.instance.addPostFrameCallback(_compare);
  }

  void _compare(Duration _) {
    _compareScheduled = false;
    final rects = <RenderBox, Rect>{
      for (final box in _boxes)
        if (_hasArea(box))
          box: MatrixUtils.transformRect(
            box.getTransformTo(null),
            Offset.zero & box.size,
          ),
    };
    final changed = _bottomMenuChanged || !mapEquals(rects, _comparedRects);
    _bottomMenuChanged = false;
    _comparedRects = rects;
    if (_boxes.isNotEmpty) _scheduleCompare();
    // After the frame, so a listener may rebuild.
    if (changed) notifyListeners();
  }
}
