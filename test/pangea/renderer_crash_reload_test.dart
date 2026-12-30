import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/pangea/common/utils/renderer_crash_reload.dart';
import 'sentry_capture_harness.dart';

/// CLIENT-FCJ: when the web drawing engine crashes, the page reloads itself
/// instead of staying frozen.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const aborted =
      'RuntimeError: Aborted(). Build with -sASSERTIONS for more info.';
  // As Chrome gave it in CLIENT-FCJ.
  final canvasKitStack = StackTrace.fromString(
    'RuntimeError: Aborted()\n'
    '    at Pa (https://app.staging.pangea.chat/canvaskit.js:92:49)\n'
    '    at Surface._flush (https://app.staging.pangea.chat/canvaskit.js:109:393)',
  );

  late Map<String, String> storage;
  late int reloads;
  late bool busy;
  late DateTime clock;

  void loadPage({
    bool isWeb = true,
    Map<String, String> Function()? sessionStorage,
  }) {
    RendererCrashReload.instance = RendererCrashReload(
      isWeb: isWeb,
      wouldLoseSomething: () => busy,
      sessionStorage: sessionStorage ?? () => storage,
      reloadPage: () => reloads++,
      now: () => clock,
    );
  }

  /// Throws [error] and lets the page's short wait pass.
  void crash({Object error = aborted, StackTrace? stack}) => fakeAsync((async) {
    RendererCrashReload.instance.handle(error, stack ?? canvasKitStack);
    async.elapse(RendererCrashReload.reportGrace);
  });

  setUp(() {
    storage = {};
    reloads = 0;
    busy = false;
    clock = DateTime(2026, 12, 30, 9);
    loadPage();
  });

  tearDown(() => RendererCrashReload.instance = RendererCrashReload());

  test('a crash reloads the page once, however often it throws', () {
    crash();
    crash(error: 'RuntimeError: memory access out of bounds');
    expect(reloads, 1);
  });

  test('a page that crashes again at once stays, and one that crashes hours '
      'later reloads', () {
    crash();
    loadPage();
    clock = clock.add(const Duration(minutes: 1));
    crash();
    expect(reloads, 1);
    clock = clock.add(const Duration(hours: 8));
    crash();
    expect(reloads, 2);
  });

  test('it waits while a reload would lose something, then reloads', () {
    busy = true;
    crash();
    expect(reloads, 0);
    expect(storage, isEmpty);
    busy = false;
    crash();
    expect(reloads, 1);
  });

  test('text typed during the short wait stops the reload', () {
    fakeAsync((async) {
      RendererCrashReload.instance.handle(aborted, canvasKitStack);
      busy = true;
      async.elapse(RendererCrashReload.reportGrace);
    });
    expect(reloads, 0);
  });

  test('other errors do not reload', () {
    crash(error: StateError('RenderBox was not laid out'));
    // The encryption library is WebAssembly too.
    crash(
      stack: StackTrace.fromString('at https://app.pangea.chat/vodozemac.js'),
    );
    expect(reloads, 0);
  });

  test('no reload off the web or without session storage', () {
    loadPage(isWeb: false);
    crash();
    loadPage(sessionStorage: () => throw StateError('denied'));
    crash();
    // Readable but full.
    loadPage(sessionStorage: () => const {});
    crash();
    expect(reloads, 0);
  });

  test('the crash is still reported', () async {
    final harness = SentryCaptureHarness();
    await harness.init();
    addTearDown(harness.close);
    ErrorHandler.resetUnhandledErrorCountsForTest();
    final event = await harness.capture(
      () => ErrorHandler.onUncaughtError(aborted, canvasKitStack),
    );
    expect(event.throwable, aborted);
    await Future<void>.delayed(RendererCrashReload.reportGrace * 1.1);
    expect(reloads, 1);
  });
}
