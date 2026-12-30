import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/pangea/common/utils/outline_path.dart';
import 'package:fluffychat/routes/chat/toolbar/message_practice/dotted_border_painter.dart';
import 'package:fluffychat/routes/world/xp_border_painter.dart';

/// [OutlinePath] replaces `PathMetric.extractPath`, which leaks on web until
/// the page stops drawing (CLIENT-FCJ). The borders must look as they did, so
/// each is compared with the same border cut by `extractPath`, which is safe
/// to call here, off the web.
void main() {
  const scale = 2;

  Future<List<int>> pixels(Size size, void Function(Canvas) paint) async {
    final recorder = ui.PictureRecorder();
    paint(Canvas(recorder)..scale(scale.toDouble()));
    final image = await recorder.endRecording().toImage(
      size.width.toInt() * scale,
      size.height.toInt() * scale,
    );
    final data = await image.toByteData();
    image.dispose();
    return data!.buffer.asUint8List();
  }

  /// The number of pixels in [a] that [b] has nothing like within one logical
  /// pixel. Skia measures a curve slightly short, so `extractPath` put a cut
  /// up to 0.6 px further along the border than its true length does.
  int unmatched(List<int> a, List<int> b, int width, int height) {
    var count = 0;
    for (var y = 0; y < height; y++) {
      for (var x = 0; x < width; x++) {
        for (var channel = 0; channel < 4; channel++) {
          var low = 255;
          var high = 0;
          for (var dy = -scale; dy <= scale; dy++) {
            for (var dx = -scale; dx <= scale; dx++) {
              final (nx, ny) = (x + dx, y + dy);
              if (nx < 0 || ny < 0 || nx >= width || ny >= height) continue;
              final value = b[(ny * width + nx) * 4 + channel];
              if (value < low) low = value;
              if (value > high) high = value;
            }
          }
          final value = a[(y * width + x) * 4 + channel];
          if (value < low - 40 || value > high + 40) {
            count++;
            break;
          }
        }
      }
    }
    return count;
  }

  Future<void> expectSameDrawing(
    Size size,
    void Function(Canvas) actual,
    void Function(Canvas) expected,
  ) async {
    final a = await pixels(size, actual);
    final b = await pixels(size, expected);
    final (width, height) = (
      size.width.toInt() * scale,
      size.height.toInt() * scale,
    );
    expect(b.any((v) => v != 0), isTrue, reason: 'the reference is blank');
    expect(unmatched(a, b, width, height), 0, reason: 'drawn, not before');
    expect(unmatched(b, a, width, height), 0, reason: 'before, not drawn');
  }

  Path cut(Path path, Iterable<(double, double)> Function(double) stretches) {
    final metric = path.computeMetrics().single;
    final result = Path();
    for (final (start, end) in stretches(metric.length)) {
      result.addPath(metric.extractPath(start, end), Offset.zero);
    }
    return result;
  }

  Paint stroke(Color color, double width, [StrokeCap cap = StrokeCap.butt]) =>
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = width
        ..strokeCap = cap
        ..color = color;

  group('the dotted border draws the same dashes', () {
    for (final (name, size, radius, width) in [
      ('new-chat circle', const Size(44, 44), 22.0, 1.5),
      ('practice blank', const Size(90, 40), 14.0, 2.0),
      ('grammar row', const Size(320, 56), 12.0, 1.0),
      ('square corners', const Size(60, 30), 0.0, 2.0),
      ('radius larger than the box', const Size(60, 30), 40.0, 2.0),
    ]) {
      test(name, () async {
        final rrect =
            BorderRadius.circular(radius) - BorderRadius.circular(width / 2);
        final border = Path()
          ..addRRect(rrect.toRRect((Offset.zero & size).deflate(width / 2)));
        await expectSameDrawing(
          size,
          (canvas) => DottedBorderPainter(
            color: Colors.black,
            strokeWidth: width,
            borderRadius: BorderRadius.circular(radius),
          ).paint(canvas, size),
          (canvas) => canvas.drawPath(
            cut(border, (length) sync* {
              for (var d = 0.0; d < length; d += 8) {
                yield (d, d + 4);
              }
            }),
            stroke(Colors.black, width),
          ),
        );
      });
    }
  });

  testWidgets('a box smaller than the dotted stroke draws nothing', (
    tester,
  ) async {
    await tester.pumpWidget(
      Center(
        child: CustomPaint(
          size: const Size(100, 0),
          painter: DottedBorderPainter(
            color: Colors.black,
            borderRadius: BorderRadius.circular(14),
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
  });

  group('the XP border fills the same stretch', () {
    const line = 4.0;
    const track = line + XpBorderPainter.trackExtra;
    const inner = 20.0;
    for (final (anchor, size) in [
      (XpBorderAnchor.bottomCenter, const Size(64, 200)),
      (XpBorderAnchor.leftCenter, const Size(220, 60)),
    ]) {
      for (final progress in [0.05, 0.37, 0.5, 0.93, 1.0]) {
        test('${anchor.name} at $progress', () async {
          final r = (Offset.zero & size).deflate(track / 2);
          const rad = inner + track / 2;
          const arc = Radius.circular(rad);
          final corners = [
            (Offset(r.left + rad, r.bottom), Offset(r.left, r.bottom - rad)),
            (Offset(r.left, r.top + rad), Offset(r.left + rad, r.top)),
            (Offset(r.right - rad, r.top), Offset(r.right, r.top + rad)),
            (Offset(r.right, r.bottom - rad), Offset(r.right - rad, r.bottom)),
          ];
          final fromLeft = anchor == XpBorderAnchor.leftCenter;
          final start = fromLeft ? r.centerLeft : r.bottomCenter;
          final border = Path()..moveTo(start.dx, start.dy);
          for (var i = 0; i < 4; i++) {
            final (enter, leave) = corners[(i + (fromLeft ? 1 : 0)) % 4];
            border
              ..lineTo(enter.dx, enter.dy)
              ..arcToPoint(leave, radius: arc);
          }
          border.lineTo(start.dx, start.dy);
          await expectSameDrawing(
            size,
            (canvas) => XpBorderPainter(
              progress: progress,
              trackColor: Colors.brown,
              progressColor: Colors.amber,
              stroke: line,
              innerRadius: inner,
              anchor: anchor,
            ).paint(canvas, size),
            (canvas) => canvas
              ..drawPath(border, stroke(Colors.brown, track))
              ..drawPath(
                cut(border, (length) => [(0, length * progress)]),
                stroke(Colors.amber, line, StrokeCap.round),
              ),
          );
        });
      }
    }
  });

  test('a stretch past the end stops at the end', () {
    final outline = OutlinePath(Offset.zero)..lineTo(const Offset(10, 0));
    final path = Path();
    outline.addStretch(path, 8, 12);
    expect(path.getBounds(), const Rect.fromLTRB(8, 0, 10, 0));
  });

  test('nothing in lib/ calls extractPath', () {
    final callers = Directory('lib')
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.endsWith('.dart'))
        .where((f) => f.readAsStringSync().contains('.extractPath('))
        .map((f) => f.path)
        .toList();
    expect(callers, isEmpty, reason: 'it leaks on web: use OutlinePath');
  });
}
