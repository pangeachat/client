import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// A centred [Wrap] whose rows come out roughly equal in length (Will,
/// 2026-12-12): it uses as few rows as a plain wrap would, then narrows the
/// width it fills each row to until one more row would be needed, so a last
/// row of one or two children does not sit under full ones. Children keep
/// their order.
class BalancedWrap extends MultiChildRenderObjectWidget {
  final double spacing;
  final double runSpacing;

  const BalancedWrap({
    super.key,
    this.spacing = 0.0,
    this.runSpacing = 0.0,
    super.children,
  });

  @override
  RenderBalancedWrap createRenderObject(BuildContext context) =>
      RenderBalancedWrap(spacing: spacing, runSpacing: runSpacing);

  @override
  void updateRenderObject(
    BuildContext context,
    RenderBalancedWrap renderObject,
  ) {
    renderObject
      ..spacing = spacing
      ..runSpacing = runSpacing;
  }
}

class _BalancedWrapParentData extends ContainerBoxParentData<RenderBox> {}

class RenderBalancedWrap extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _BalancedWrapParentData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _BalancedWrapParentData> {
  RenderBalancedWrap({required double spacing, required double runSpacing})
    : _spacing = spacing,
      _runSpacing = runSpacing;

  double _spacing;
  set spacing(double value) {
    if (value == _spacing) return;
    _spacing = value;
    markNeedsLayout();
  }

  double _runSpacing;
  set runSpacing(double value) {
    if (value == _runSpacing) return;
    _runSpacing = value;
    markNeedsLayout();
  }

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _BalancedWrapParentData) {
      child.parentData = _BalancedWrapParentData();
    }
  }

  List<RenderBox> get _children {
    final result = <RenderBox>[];
    var child = firstChild;
    while (child != null) {
      result.add(child);
      child = childAfter(child);
    }
    return result;
  }

  /// The rows a greedy wrap fills at [width], as lists of child indexes.
  List<List<int>> _rows(List<double> widths, double width) {
    final rows = <List<int>>[];
    var used = 0.0;
    for (var i = 0; i < widths.length; i++) {
      final needed = rows.isEmpty || rows.last.isEmpty
          ? widths[i]
          : used + _spacing + widths[i];
      if (rows.isEmpty || needed > width + 0.01) {
        rows.add([i]);
        used = widths[i];
      } else {
        rows.last.add(i);
        used = needed;
      }
    }
    return rows;
  }

  @override
  void performLayout() {
    final children = _children;
    final maxWidth = constraints.maxWidth;
    final childConstraints = BoxConstraints(maxWidth: maxWidth);
    for (final child in children) {
      child.layout(childConstraints, parentUsesSize: true);
    }
    if (children.isEmpty) {
      size = constraints.constrain(Size.zero);
      return;
    }

    final widths = [for (final c in children) c.size.width];
    final widest = widths.reduce(math.max);
    var rows = _rows(widths, maxWidth);
    if (rows.length > 1 && maxWidth.isFinite) {
      // The narrowest width that still fits in the same number of rows.
      final count = rows.length;
      var low = widest;
      var high = maxWidth;
      for (var i = 0; i < 20 && high - low > 0.5; i++) {
        final mid = (low + high) / 2;
        if (_rows(widths, mid).length <= count) {
          high = mid;
        } else {
          low = mid;
        }
      }
      rows = _rows(widths, high);
    }

    final rowWidths = [
      for (final row in rows)
        row.map((i) => widths[i]).reduce((a, b) => a + b) +
            _spacing * (row.length - 1),
    ];
    final width = maxWidth.isFinite ? maxWidth : rowWidths.reduce(math.max);
    var y = 0.0;
    for (var r = 0; r < rows.length; r++) {
      final rowHeight = rows[r]
          .map((i) => children[i].size.height)
          .reduce(math.max);
      var x = (width - rowWidths[r]) / 2;
      for (final i in rows[r]) {
        final child = children[i];
        (child.parentData! as _BalancedWrapParentData).offset = Offset(
          x,
          y + (rowHeight - child.size.height) / 2,
        );
        x += child.size.width + _spacing;
      }
      y += rowHeight + (r < rows.length - 1 ? _runSpacing : 0);
    }
    size = constraints.constrain(Size(width, y));
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      defaultHitTestChildren(result, position: position);

  @override
  void paint(PaintingContext context, Offset offset) =>
      defaultPaint(context, offset);
}
