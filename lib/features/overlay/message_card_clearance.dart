import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// Marks the box a word card opened from inside it must not cover: a whole
/// message, with its sender line and caption, rather than only the line the
/// tapped word is on.
///
/// A surface wraps its message in this once. A word card opened with
/// [PositionedOverlayDisplayDetails.keepMessageClear] from any word inside
/// then opens above or below the whole box ([WordCardPlacement]). Without a
/// marker, the card keeps clear of the text the word is set in.
class MessageCardClearance extends StatefulWidget {
  final Widget child;

  const MessageCardClearance({required this.child, super.key});

  @override
  State<MessageCardClearance> createState() => _MessageCardClearanceState();

  /// The laid-out box a card opened from [target] keeps clear of: the nearest
  /// [MessageCardClearance] around it, else the text it is set in (a word is
  /// a span of a paragraph), else [target] itself.
  static RenderBox clearanceBox({
    required BuildContext? targetContext,
    required RenderBox target,
  }) {
    final marker = targetContext
        ?.findAncestorStateOfType<_MessageCardClearanceState>()
        ?.context
        .findRenderObject();
    if (marker is RenderBox && marker.hasSize && marker.attached) {
      return marker;
    }

    RenderObject? node = target.parent;
    while (node != null) {
      if (node is RenderParagraph && node.hasSize) return node;
      node = node.parent;
    }
    return target;
  }
}

class _MessageCardClearanceState extends State<MessageCardClearance> {
  @override
  Widget build(BuildContext context) => widget.child;
}
