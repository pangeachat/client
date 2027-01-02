import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_storage/get_storage.dart';
import 'package:http/http.dart' as http;
import 'package:matrix/matrix.dart';

import 'package:fluffychat/widgets/avatar.dart';
import 'get_test_client.dart';

/// A photo drawn much smaller than its file must average the pixels it drops.
/// `FilterQuality.low` skips them instead, which left avatars jagged on
/// standard-density screens: the server answers a 44px request with 240px.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    final tempDir = await Directory.systemTemp.createTemp(
      'small_photo_smoothing_test',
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

  for (final size in [32.0, Avatar.defaultSize]) {
    testWidgets('a 240px photo is smooth in a ${size.round()}px avatar', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final client = (await tester.runAsync(() async {
        final png = await _stripes(240);
        final client = await getTestClient(httpClient: _ThumbnailServer(png));
        // The SDK keeps this answer for an hour on a timer; asked for first
        // by the widget, that timer would outlive the test.
        await client.authenticatedMediaSupported();
        return client;
      }))!;
      addTearDown(() => tester.runAsync(client.dispose));

      await tester.pumpWidget(
        MaterialApp(
          home: Center(
            child: RepaintBoundary(
              child: Avatar(
                // Square, so every pixel sampled below is the photo's.
                borderRadius: BorderRadius.zero,
                mxContent: Uri.parse('mxc://example.org/stripes'),
                name: 'Amy',
                size: size,
                client: client,
              ),
            ),
          ),
        ),
      );
      final photo = find.byType(RawImage);
      for (var i = 0; i < 50; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 20));
        if (photo.evaluate().isNotEmpty &&
            tester.widget<RawImage>(photo).image != null) {
          break;
        }
      }
      expect(tester.widget<RawImage>(photo).image?.width, 240);
      await tester.pumpAndSettle();

      final pixels = (await tester.runAsync(() async {
        final boundary = tester.renderObject<RenderRepaintBoundary>(
          find
              .ancestor(
                of: find.byType(Avatar),
                matching: find.byType(RepaintBoundary),
              )
              .first,
        );
        final image = await boundary.toImage();
        return (await image.toByteData())!.buffer.asUint8List();
      }))!;

      // Alternating black and white lines average to mid grey. Skipping
      // source pixels lands on one line or the other instead.
      final reds = [for (var i = 0; i < pixels.length; i += 4) pixels[i]];
      expect(reds, everyElement(inInclusiveRange(96, 160)));
    });
  }

  testWidgets('a course picture from a web address is smoothed too', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Avatar(
          mxContent: Uri.parse('https://content.pangea.chat/media/course.jpg'),
          name: 'Course',
        ),
      ),
    );

    final image = tester.widget<CachedNetworkImage>(
      find.byType(CachedNetworkImage),
    );
    expect(image.filterQuality, FilterQuality.medium);
  });
}

/// One-pixel black and white lines: the finest detail a photo can hold.
Future<Uint8List> _stripes(int size) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder)..drawColor(Colors.white, BlendMode.src);
  final black = Paint()
    ..color = Colors.black
    ..isAntiAlias = false;
  for (var x = 0; x < size; x += 2) {
    canvas.drawRect(Rect.fromLTWH(x.toDouble(), 0, 1, size.toDouble()), black);
  }
  final image = await recorder.endRecording().toImage(size, size);
  final png = await image.toByteData(format: ui.ImageByteFormat.png);
  return png!.buffer.asUint8List();
}

/// Answers every thumbnail request with [png], whatever size was asked for,
/// and everything else as [FakeMatrixApi] does.
class _ThumbnailServer extends http.BaseClient {
  _ThumbnailServer(this.png);

  final Uint8List png;
  final _matrix = FakeMatrixApi();

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async =>
      request.url.path.contains('/thumbnail/')
      ? http.StreamedResponse(Stream.value(png), 200)
      : _matrix.send(request);
}
