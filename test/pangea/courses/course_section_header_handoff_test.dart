import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/routes/chat/chat_details/course_overview/course_section_header_handoff.dart';

/// The open course page has a section heading and the low panel has none.
/// They are two widgets swapped in place, so the heading grows in and out
/// across the swap and what sits under it slides, not jumps.
void main() {
  const heading = SizedBox(key: Key('heading'), height: 40.0, width: 100.0);

  setUp(CourseSectionHeaderHandoff.reset);

  Future<void> show(WidgetTester tester, {required bool page}) =>
      tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Align(
            alignment: Alignment.topLeft,
            // A different key each side: two widgets, as in the app.
            child: CourseSectionHeaderHandoff(
              key: ValueKey(page),
              shown: page,
              child: heading,
            ),
          ),
        ),
      );

  double height(WidgetTester tester) =>
      tester.getSize(find.byType(CourseSectionHeaderHandoff)).height;

  testWidgets('either side opened by itself starts where it rests', (
    tester,
  ) async {
    await show(tester, page: true);
    expect(height(tester), 40.0);

    CourseSectionHeaderHandoff.reset();
    await show(tester, page: false);
    expect(height(tester), 0.0);
    expect(find.byKey(const Key('heading')), findsNothing);
  });

  testWidgets('the low panel shrinks the heading the page left', (
    tester,
  ) async {
    await show(tester, page: true);
    await show(tester, page: false);
    expect(height(tester), 40.0, reason: 'it starts where the page left it');
    await tester.pump(const Duration(milliseconds: 60));
    expect(height(tester), inExclusiveRange(0.0, 40.0));
    await tester.pumpAndSettle();
    expect(height(tester), 0.0);
  });

  testWidgets('the page grows the heading in after the low panel', (
    tester,
  ) async {
    await show(tester, page: false);
    await show(tester, page: true);
    expect(height(tester), 0.0);
    await tester.pump(const Duration(milliseconds: 60));
    expect(height(tester), inExclusiveRange(0.0, 40.0));
    await tester.pumpAndSettle();
    expect(height(tester), 40.0);
  });

  testWidgets('a side that arrives long after the other does not animate', (
    tester,
  ) async {
    await show(tester, page: true);
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 500)),
    );
    await show(tester, page: false);
    expect(height(tester), 0.0);
  });
}
