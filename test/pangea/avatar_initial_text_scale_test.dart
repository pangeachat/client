import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_storage/get_storage.dart';

import 'package:fluffychat/widgets/avatar.dart';

/// #9921 — a photo-less avatar's initial grows with the device text size up
/// to twice its size, then stops, and stays inside its circle, which keeps
/// its size at every text size.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    final tempDir = await Directory.systemTemp.createTemp(
      'avatar_initial_text_scale_test',
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (methodCall) async => tempDir.path,
        );
    await GetStorage.init('svg_cache');
    // Avatar reads Environment.botName from dotenv.
    dotenv.testLoad(mergeWith: {'BOT_NAME': '@bot:example.com'});
  });

  Future<void> pumpAvatar(
    WidgetTester tester, {
    required double size,
    required double textScale,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(textScaler: TextScaler.linear(textScale)),
          child: Scaffold(
            body: Center(
              child: Avatar(name: 'Amy', size: size),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  RenderParagraph initial(WidgetTester tester) =>
      tester.renderObject<RenderParagraph>(find.text('A'));

  /// The size the letter is drawn at: its font size, scaled.
  double letterSize(WidgetTester tester) {
    final paragraph = initial(tester);
    return paragraph.textScaler.scale(paragraph.text.style!.fontSize!);
  }

  /// Where the letter's glyph is drawn. The test font's glyphs fill their
  /// ascent and descent, so the tight box round the letter is its ink.
  Rect glyphRect(WidgetTester tester) {
    final paragraph = initial(tester);
    final box = paragraph
        .getBoxesForSelection(
          const TextSelection(baseOffset: 0, extentOffset: 1),
        )
        .single
        .toRect();
    return Rect.fromPoints(
      paragraph.localToGlobal(box.topLeft),
      paragraph.localToGlobal(box.bottomRight),
    );
  }

  testWidgets('the initial grows with the text up to twice its size, then '
      'stops', (tester) async {
    // A 28px avatar's initial is 11px.
    final expected = {1.0: 11.0, 1.5: 16.5, 2.0: 22.0, 3.0: 22.0};
    for (final MapEntry(key: textScale, value: size) in expected.entries) {
      await pumpAvatar(tester, size: 28, textScale: textScale);
      expect(letterSize(tester), size, reason: 'at ${textScale}x');
    }
  });

  testWidgets('an initial stays centred in its circle at every text size', (
    tester,
  ) async {
    for (final size in [16.0, 28.0, 44.0, 120.0]) {
      for (final textScale in [1.0, 2.0, 3.0]) {
        await pumpAvatar(tester, size: size, textScale: textScale);
        final at = '${size}px at ${textScale}x';

        final circle = tester.getRect(find.byType(Avatar));
        expect(circle.size, Size.square(size), reason: at);
        // The test font's glyph fills its whole em square, so it is held to
        // the circle's box; a real letter is narrower and shorter.
        final glyph = glyphRect(tester);
        expect(
          circle.inflate(0.01).contains(glyph.topLeft) &&
              circle.inflate(0.01).contains(glyph.bottomRight),
          isTrue,
          reason: '$at: $glyph leaves $circle',
        );
        // Within half a pixel, as the engine rounds the line's metrics. Once
        // the letter's line box grew taller than the circle, the letter used
        // to hang from the circle's top and sink.
        expect(
          (glyph.center - circle.center).distance,
          lessThanOrEqualTo(0.5),
          reason: '$at: $glyph is off the centre of $circle',
        );
      }
    }
  });
}
