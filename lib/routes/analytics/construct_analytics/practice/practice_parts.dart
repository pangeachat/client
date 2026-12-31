import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

enum PracticePart { heading, message, choices, messageRoom }

/// A practice exercise's parts down the panel, spread evenly over the height
/// they are given at least (Will, 2026-12-11).
///
/// [messageRoom] is an unseen copy of the message at the size it will grow to.
/// The message holds as much of that room as the panel has to spare, so its
/// growth moves nothing (Will, 2026-12-31), but never at the cost of pushing
/// the choices out of view on a short screen.
class PracticeParts
    extends SlottedMultiChildRenderObjectWidget<PracticePart, RenderBox> {
  final Widget heading;
  final Widget message;
  final Widget choices;
  final Widget? messageRoom;

  const PracticeParts({
    required this.heading,
    required this.message,
    required this.choices,
    this.messageRoom,
    super.key,
  });

  @override
  Iterable<PracticePart> get slots => PracticePart.values;

  @override
  Widget? childForSlot(PracticePart slot) => switch (slot) {
    PracticePart.heading => heading,
    PracticePart.message => message,
    PracticePart.choices => choices,
    PracticePart.messageRoom => messageRoom,
  };

  @override
  SlottedContainerRenderObjectMixin<PracticePart, RenderBox> createRenderObject(
    BuildContext context,
  ) => _RenderPracticeParts();
}

class _RenderPracticeParts extends RenderBox
    with SlottedContainerRenderObjectMixin<PracticePart, RenderBox> {
  static const _shown = [
    PracticePart.heading,
    PracticePart.message,
    PracticePart.choices,
  ];

  @override
  Iterable<RenderBox> get children => [
    for (final part in PracticePart.values) ?childForSlot(part),
  ];

  @override
  void performLayout() {
    final width = constraints.maxWidth;
    final loose = BoxConstraints(maxWidth: width);
    for (final child in children) {
      child.layout(loose, parentUsesSize: true);
    }
    final heights = {
      for (final part in _shown) part: childForSlot(part)!.size.height,
    };
    double total() => heights.values.fold(0.0, (sum, height) => sum + height);

    final message = heights[PracticePart.message]!;
    final wanted =
        (childForSlot(PracticePart.messageRoom)?.size.height ?? 0.0) - message;
    final spare = math.max(0.0, constraints.minHeight - total());
    heights[PracticePart.message] = message + wanted.clamp(0.0, spare);

    size = constraints.constrain(Size(width, total()));
    final gap = math.max(0.0, size.height - total()) / (_shown.length + 1);
    var top = gap;
    for (final part in _shown) {
      final child = childForSlot(part)!;
      (child.parentData! as BoxParentData).offset = Offset(
        (width - child.size.width) / 2,
        top,
      );
      top += heights[part]! + gap;
    }
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    for (final part in _shown) {
      final child = childForSlot(part)!;
      context.paintChild(
        child,
        offset + (child.parentData! as BoxParentData).offset,
      );
    }
  }

  @override
  void visitChildrenForSemantics(RenderObjectVisitor visitor) {
    for (final part in _shown) {
      visitor(childForSlot(part)!);
    }
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    for (final part in _shown.reversed) {
      final child = childForSlot(part)!;
      final hit = result.addWithPaintOffset(
        offset: (child.parentData! as BoxParentData).offset,
        position: position,
        hitTest: (result, position) =>
            child.hitTest(result, position: position),
      );
      if (hit) return true;
    }
    return false;
  }
}
