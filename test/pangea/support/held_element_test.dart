import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/features/support/report/held_element.dart';

/// The outline in a report's picture goes around the nearest button, field or
/// labeled element under the finger.
void main() {
  final screenKey = GlobalKey();

  Future<HeldElement?> heldAt(
    WidgetTester tester,
    Widget child,
    Finder finder,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: RepaintBoundary(
          key: screenKey,
          child: Scaffold(body: Center(child: child)),
        ),
      ),
    );
    return HeldElement.find(
      screenKey.currentContext!.findRenderObject()! as RenderBox,
      tester.getCenter(finder),
    );
  }

  testWidgets('a word on a button outlines the button', (tester) async {
    final held = await heldAt(
      tester,
      FilledButton(onPressed: () {}, child: const Text('Send')),
      find.text('Send'),
    );
    expect(held!.bounds.width, tester.getSize(find.byType(FilledButton)).width);
    expect(
      held.bounds.width,
      greaterThan(tester.getSize(find.text('Send')).width),
    );
  });

  testWidgets('a text field is outlined', (tester) async {
    final held = await heldAt(
      tester,
      const SizedBox(width: 200, child: TextField()),
      find.byType(EditableText),
    );
    expect(held, isNotNull);
  });

  testWidgets('plain text outlines itself, not the page around it', (
    tester,
  ) async {
    final held = await heldAt(
      tester,
      Semantics(
        label: 'Whole page',
        child: const SizedBox.expand(child: Center(child: Text('Score: 3'))),
      ),
      find.text('Score: 3'),
    );
    expect(held!.bounds, tester.getRect(find.text('Score: 3')));
  });

  testWidgets('empty background has no element', (tester) async {
    final held = await heldAt(
      tester,
      Container(width: 40, height: 40, color: Colors.red),
      find.byType(Container),
    );
    expect(held, isNull);
  });

  testWidgets('a picture is outlined only when it has a label', (tester) async {
    // The map is drawn as a grid of pictures without one.
    final tile = await tester.runAsync(() {
      final recorder = ui.PictureRecorder();
      Canvas(recorder).drawColor(Colors.blue, BlendMode.src);
      return recorder.endRecording().toImage(40, 40);
    });
    addTearDown(tile!.dispose);
    final picture = RawImage(image: tile, width: 40, height: 40);
    expect(await heldAt(tester, picture, find.byType(RawImage)), isNull);
    final labeled = await heldAt(
      tester,
      Semantics(label: 'Ana at the market', image: true, child: picture),
      find.byType(RawImage),
    );
    expect(labeled!.bounds.size, const Size(40, 40));
  });

  testWidgets('an element that has gone keeps the place it had', (
    tester,
  ) async {
    final held = await heldAt(
      tester,
      FilledButton(onPressed: () {}, child: const Text('Send')),
      find.text('Send'),
    );
    final before = held!.bounds;
    await tester.pumpWidget(const SizedBox());
    expect(held.bounds, before);
  });
}
