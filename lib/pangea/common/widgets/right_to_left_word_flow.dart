import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

/// Lines of words laid out right to left, wrapping in reading order.
///
/// Flutter places inline widgets left-to-right even inside a right-to-left
/// paragraph, so a right-to-left sentence whose words are inline widgets
/// reads backwards within each line (#10075). Such a sentence is laid out
/// here instead: each of [lines] is a right-to-left [Wrap] of its words, and
/// a word is the pieces with no space between them, such as a token and the
/// full stop after it, kept together on one line.
///
/// The spaces between words are the Wrap's spacing, [spaceWidth], which,
/// like a paragraph's trailing space, takes no room at the end of a line, so
/// the words wrap where the plain text would.
class RightToLeftWordFlow extends StatelessWidget {
  /// The lines, each a list of words, each a list of pieces. An empty line
  /// is drawn blank, [lineHeight] tall.
  final List<List<List<Widget>>> lines;

  /// The width of a space in the sentence's style.
  final double spaceWidth;

  /// The height of a line of the sentence's text.
  final double lineHeight;

  /// How the words of a line, and the pieces of a word, are set against
  /// each other vertically.
  final WrapCrossAlignment crossAxisAlignment;

  const RightToLeftWordFlow({
    required this.lines,
    required this.spaceWidth,
    required this.lineHeight,
    this.crossAxisAlignment = WrapCrossAlignment.center,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    return _WholePixelWidth(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final line in lines)
            if (line.isEmpty)
              // A blank line, as tall as a line of text.
              SizedBox(height: lineHeight)
            else
              Wrap(
                textDirection: TextDirection.rtl,
                spacing: spaceWidth,
                crossAxisAlignment: crossAxisAlignment,
                children: [
                  for (final pieces in line)
                    pieces.length == 1
                        ? pieces.single
                        : _WordPieces(
                            pieces: pieces,
                            crossAxisAlignment: crossAxisAlignment,
                          ),
                ],
              ),
        ],
      ),
    );
  }
}

/// The pieces of one word, side by side from the right. Pieces wider
/// together than the line, such as Hebrew words joined by a maqaf at a large
/// text size, wrap onto lines of their own instead of running out of the
/// box, and the word then takes the full width of the line, so the word
/// after it starts below it and not beside its first line.
class _WordPieces extends SingleChildRenderObjectWidget {
  _WordPieces({
    required List<Widget> pieces,
    required WrapCrossAlignment crossAxisAlignment,
  }) : super(
         child: Wrap(
           textDirection: TextDirection.rtl,
           crossAxisAlignment: crossAxisAlignment,
           children: pieces,
         ),
       );

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderWordPieces();
}

class _RenderWordPieces extends RenderProxyBox {
  @override
  void performLayout() {
    final child = this.child!;
    // The pieces' widths together: only a parent may read a size, so the
    // Wrap's own measure of them is asked for.
    final wraps =
        constraints.hasBoundedWidth &&
        child.getMaxIntrinsicWidth(double.infinity) > constraints.maxWidth;
    child.layout(
      wraps ? constraints.tighten(width: constraints.maxWidth) : constraints,
      parentUsesSize: true,
    );
    size = child.size;
  }
}

/// Reports its child's width rounded up to a whole pixel, as a paragraph of
/// text does. The selected message's toolbar copy is given the width the chat
/// bubble measured, and that width comes back a few millionths of a pixel
/// narrower; without the slack, the [Wrap] moves its last word to a new line
/// in a box sized for one line less, and the word is cut off (#10075).
class _WholePixelWidth extends SingleChildRenderObjectWidget {
  const _WholePixelWidth({required Widget super.child});

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderWholePixelWidth();
}

class _RenderWholePixelWidth extends RenderProxyBox {
  @override
  double computeMinIntrinsicWidth(double height) =>
      super.computeMinIntrinsicWidth(height).ceilToDouble();

  @override
  double computeMaxIntrinsicWidth(double height) =>
      super.computeMaxIntrinsicWidth(height).ceilToDouble();

  @override
  Size computeDryLayout(BoxConstraints constraints) {
    final size = super.computeDryLayout(constraints);
    return constraints.constrain(Size(size.width.ceilToDouble(), size.height));
  }

  @override
  void performLayout() {
    final child = this.child!;
    child.layout(constraints, parentUsesSize: true);
    size = constraints.constrain(
      Size(child.size.width.ceilToDouble(), child.size.height),
    );
  }
}
