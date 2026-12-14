import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/pangea/common/widgets/balanced_wrap.dart';

/// The balanced wrap keeps the row count a plain wrap would use and evens out
/// the rows, keeps a single row centred, and passes taps to its children.
void main() {
  Future<List<Rect>> layout(WidgetTester tester, List<double> widths) async {
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Center(
          child: SizedBox(
            width: 300,
            child: BalancedWrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (var i = 0; i < widths.length; i++)
                  SizedBox(key: ValueKey(i), width: widths[i], height: 40),
              ],
            ),
          ),
        ),
      ),
    );
    return [
      for (var i = 0; i < widths.length; i++)
        tester.getRect(find.byKey(ValueKey(i))),
    ];
  }

  testWidgets('a short last row is evened out with the rows above', (
    tester,
  ) async {
    // A plain wrap at 300: 4 chips (4*66 + 24 = 288), then 1.
    final rects = await layout(tester, List.filled(5, 66));
    final rows = rects.map((r) => r.top).toSet();
    expect(rows, hasLength(2), reason: 'no more rows than a plain wrap');
    final firstRow = rects.where((r) => r.top == rects.first.top).length;
    expect(firstRow, 3, reason: '3 + 2 rather than 4 + 1');
  });

  testWidgets('one row stays one row, centred', (tester) async {
    final rects = await layout(tester, [50, 50]);
    expect(rects[0].top, rects[1].top);
    final center = tester.getCenter(find.byType(BalancedWrap)).dx;
    expect((rects[0].left + rects[1].right) / 2, closeTo(center, 0.5));
  });

  testWidgets('a child keeps its tap', (tester) async {
    var tapped = false;
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: BalancedWrap(
          children: [
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => tapped = true,
              child: const SizedBox(width: 40, height: 40),
            ),
          ],
        ),
      ),
    );
    await tester.tap(find.byType(GestureDetector));
    expect(tapped, isTrue);
  });
}
