import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/routes/analytics/construct_analytics/practice/practice_parts.dart';

const _heading = Key('heading');
const _message = Key('message');
const _choices = Key('choices');

Future<void> _pump(
  WidgetTester tester, {
  required double panel,
  required double message,
  double? room = 180.0,
}) => tester.pumpWidget(
  Directionality(
    textDirection: TextDirection.ltr,
    child: Align(
      alignment: Alignment.topCenter,
      child: SizedBox(
        height: panel,
        child: SingleChildScrollView(
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: panel),
            child: PracticeParts(
              heading: const SizedBox(key: _heading, width: 50, height: 10),
              message: SizedBox(key: _message, width: 50, height: message),
              messageRoom: room == null
                  ? null
                  : SizedBox(width: 50, height: room),
              choices: const SizedBox(key: _choices, width: 50, height: 150),
            ),
          ),
        ),
      ),
    ),
  ),
);

/// What a message will grow to is held for it, but the choices come first.
void main() {
  double top(WidgetTester tester, Key key) =>
      tester.getTopLeft(find.byKey(key)).dy;

  testWidgets('a message that grows into its room moves nothing', (
    tester,
  ) async {
    await _pump(tester, panel: 500, message: 100);
    final before = [
      for (final key in [_heading, _message, _choices]) top(tester, key),
    ];
    await _pump(tester, panel: 500, message: 180);
    expect([
      for (final key in [_heading, _message, _choices]) top(tester, key),
    ], before);
  });

  testWidgets('a short panel holds only the room it can spare, with every '
      'choice in view', (tester) async {
    await _pump(tester, panel: 300, message: 100);
    expect(top(tester, _choices), 150);
    expect(tester.getBottomLeft(find.byKey(_choices)).dy, 300);
  });

  testWidgets('a panel too short for the parts holds no room and scrolls', (
    tester,
  ) async {
    await _pump(tester, panel: 200, message: 100);
    expect(top(tester, _choices), 110);
    await tester.drag(find.byType(Scrollable), const Offset(0, -300));
    await tester.pump();
    expect(tester.getBottomLeft(find.byKey(_choices)).dy, 200);
  });

  testWidgets('parts without a room are spread evenly', (tester) async {
    await _pump(tester, panel: 500, message: 100, room: null);
    // 240 to spare, in four gaps.
    expect(top(tester, _heading), 60);
    expect(top(tester, _message), 130);
    expect(top(tester, _choices), 290);
  });
}
