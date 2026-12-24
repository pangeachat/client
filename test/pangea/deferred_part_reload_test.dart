import 'dart:async';

import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/pangea/common/utils/deferred_part_reload.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'sentry_capture_harness.dart';

/// CLIENT-B2J: a web part file that fails to load reloads the page once, and
/// only when nothing would be lost. Every case goes through
/// [ErrorHandler.onUncaughtError], the sink the real failure reaches.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final harness = SentryCaptureHarness();
  late Map<String, String> storage;
  late int reloads;

  /// A page load: what the tab's storage holds outlives it, the rest does not.
  void loadPage({
    bool isWeb = true,
    String build = 'aaaaaaaa',
    bool wouldLoseSomething = false,
    Map<String, String> Function()? sessionStorage,
  }) {
    ErrorHandler.resetUnhandledErrorCountsForTest();
    DeferredPartReload.instance = DeferredPartReload(
      isWeb: isWeb,
      build: build,
      wouldLoseSomething: () => wouldLoseSomething,
      sessionStorage: sessionStorage ?? () => storage,
      reloadPage: () => reloads++,
    );
  }

  void failPart([String part = 'main.dart.js_2.part.js']) =>
      ErrorHandler.onUncaughtError(
        DeferredLoadException('Loading $part failed'),
        StackTrace.current,
      );

  setUp(() async {
    storage = {};
    reloads = 0;
    await harness.init();
  });

  tearDown(() async {
    DeferredPartReload.instance = DeferredPartReload();
    await harness.close();
  });

  test('the first failure reloads the page and reports nothing', () async {
    loadPage();
    await harness.expectNoReport(failPart);
    expect(reloads, 1);
  });

  test('parts that fail while the page is leaving add nothing', () async {
    loadPage();
    await harness.expectNoReport(() {
      failPart();
      failPart('main.dart.js_826.part.js');
    });
    expect(reloads, 1);
  });

  test('a failure after the reload is reported, not reloaded again', () async {
    loadPage();
    await harness.expectNoReport(failPart);
    loadPage();
    final event = await harness.capture(failPart);
    expect(event.throwable, isA<DeferredLoadException>());
    expect(reloads, 1);
  });

  test('another old build in the same tab gets its own reload', () async {
    loadPage();
    await harness.expectNoReport(failPart);
    loadPage(build: 'bbbbbbbb');
    await harness.expectNoReport(failPart);
    expect(reloads, 2);
    // Going back to a build that had its reload does not start a loop.
    loadPage();
    await harness.capture(failPart);
    expect(reloads, 2);
  });

  test('no reload when it would lose something, and the one reload is kept '
      'for later', () async {
    loadPage(wouldLoseSomething: true);
    await harness.capture(failPart);
    expect(reloads, 0);
    expect(storage, isEmpty);
  });

  test('no reload when the browser refuses session storage', () async {
    loadPage(sessionStorage: () => throw StateError('denied'));
    await harness.capture(failPart);
    expect(reloads, 0);
  });

  test('off the web nothing reloads', () async {
    loadPage(isWeb: false);
    await harness.capture(failPart);
    expect(reloads, 0);
    expect(storage, isEmpty);
  });

  test('other errors do not reload', () async {
    loadPage();
    await harness.capture(
      () => ErrorHandler.onUncaughtError(
        StateError('unrelated'),
        StackTrace.current,
      ),
    );
    expect(reloads, 0);
  });

  group('typed text', () {
    Future<void> show(WidgetTester tester, Widget child) => tester.pumpWidget(
      MaterialApp(
        home: Material(child: Column(children: [child])),
      ),
    );

    testWidgets('an empty field does not count', (tester) async {
      await show(tester, const TextField());
      expect(DeferredPartReload.hasTypedText(), isFalse);
    });

    testWidgets('a field with text does', (tester) async {
      await show(tester, TextFormField());
      await tester.enterText(find.byType(TextFormField), 'ada');
      expect(DeferredPartReload.hasTypedText(), isTrue);
    });

    testWidgets('so does one on a page under the open one', (tester) async {
      await show(tester, const TextField());
      await tester.enterText(find.byType(TextField), 'ada');
      final navigator = tester.state<NavigatorState>(find.byType(Navigator));
      unawaited(
        navigator.push(
          MaterialPageRoute<void>(builder: (_) => const Material()),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(TextField), findsNothing);
      expect(DeferredPartReload.hasTypedText(), isTrue);
    });

    testWidgets('selectable text does not', (tester) async {
      await show(tester, const SelectableText('read me'));
      expect(DeferredPartReload.hasTypedText(), isFalse);
    });
  });
}
