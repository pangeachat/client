import 'dart:async';

import 'package:flutter/widgets.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'sentry_capture_harness.dart';

/// #9887: an error no caller handled that keeps repeating — a broken renderer
/// throws the same one on every frame — is reported at its 1st, 10th, 100th,
/// … occurrence, not every time. One staging tab whose CanvasKit heap filled
/// sent 165,427 events in 3.5 days and used up the org's Sentry quota
/// (CLIENT-EZG).
void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();

  final harness = SentryCaptureHarness();

  setUp(() async {
    ErrorHandler.resetReportedOnceKeysForTest();
    ErrorHandler.resetUnhandledErrorCountsForTest();
    await harness.init();
  });

  tearDown(() => harness.close());

  // A new error object every time, from the same place, as a renderer throws
  // on every frame.
  final stack = StackTrace.current;
  void uncaught() =>
      ErrorHandler.onUncaughtError(StateError('picture is null'), stack);

  Future<void> repeatUnreported(void Function() occur, int times) =>
      harness.expectNoReport(() {
        for (var i = 0; i < times; i++) {
          occur();
        }
      });

  test('reports the first occurrence with no count', () async {
    final event = await harness.capture(uncaught);
    expect(event.tags?['repeat_count'], isNull);
  });

  test('does not report the 2nd to 9th occurrence', () async {
    await harness.capture(uncaught);
    await repeatUnreported(uncaught, 8);
  });

  test('reports the 10th and 100th occurrence with the count', () async {
    await harness.capture(uncaught);
    await repeatUnreported(uncaught, 8);
    expect((await harness.capture(uncaught)).tags?['repeat_count'], '10');
    await repeatUnreported(uncaught, 89);
    expect((await harness.capture(uncaught)).tags?['repeat_count'], '100');
  });

  test('reports the same error thrown from two places once each', () async {
    final fromLayer = StackTrace.fromString(
      '#0      PictureLayer.addToScene '
      '(package:flutter/src/rendering/layer.dart:897:14)',
    );
    final fromEmbedder = StackTrace.fromString(
      '#0      PlatformViewEmbedder._getElement '
      '(package:flutter/src/engine/embedder.dart:553:37)',
    );
    await harness.capture(
      () => ErrorHandler.onUncaughtError(
        StateError('picture is null'),
        fromLayer,
      ),
    );
    final second = await harness.capture(
      () => ErrorHandler.onUncaughtError(
        StateError('picture is null'),
        fromEmbedder,
      ),
    );
    expect(second.tags?['repeat_count'], isNull);
  });

  test('caps a framework error the same way', () async {
    final originalPresenter = FlutterError.presentError;
    FlutterError.presentError = (_) {};
    addTearDown(() => FlutterError.presentError = originalPresenter);

    void framework() => ErrorHandler.onFlutterError(
      FlutterErrorDetails(
        exception: StateError('picture is null'),
        stack: stack,
      ),
      report: true,
    );

    await harness.capture(framework);
    await repeatUnreported(framework, 8);
    expect((await harness.capture(framework)).tags?['repeat_count'], '10');
  });

  test('does not count an occurrence that is never reported', () async {
    addTearDown(
      () => binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed),
    );
    // A timeout while the app is backgrounded is not reported at all
    // (ErrorHandler.shouldReport).
    void timedOut() => ErrorHandler.onUncaughtError(
      TimeoutException(
        'GET /choreo/v2/activity/{id}',
        const Duration(seconds: 10),
      ),
      stack,
    );

    binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await repeatUnreported(timedOut, 9);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);

    final event = await harness.capture(timedOut);
    expect(
      event.tags?['repeat_count'],
      isNull,
      reason: 'the first occurrence reported, not the 10th',
    );
  });

  test('leaves an error a caller reports through logError uncapped', () async {
    for (var i = 0; i < 2; i++) {
      final event = await harness.capture(
        () => ErrorHandler.logError(
          e: StateError('picture is null'),
          s: stack,
          data: {},
        ),
      );
      expect(event.tags?['repeat_count'], isNull);
    }
  });
}
