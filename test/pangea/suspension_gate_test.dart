import 'dart:async';

import 'package:flutter/widgets.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/pangea/common/utils/suspension_gate.dart';

/// #9885: network work waits while the OS may suspend the app, and work a
/// suspension cut off runs again once the app is back.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final gate = SuspensionGate.instance;

  setUp(() {
    gate.resetForTest();
    gate.opensIn = (state) =>
        SuspensionGate.isOpenIn(state, iOS: true, android: false);
  });

  tearDown(gate.resetForTest);

  group('which states let network work start', () {
    bool openOnIOS(AppLifecycleState? state) =>
        SuspensionGate.isOpenIn(state, iOS: true, android: false);
    bool openOnAndroid(AppLifecycleState? state) =>
        SuspensionGate.isOpenIn(state, iOS: false, android: true);
    bool openElsewhere(AppLifecycleState? state) =>
        SuspensionGate.isOpenIn(state, iOS: false, android: false);

    test('on iOS, only resumed', () {
      expect(openOnIOS(AppLifecycleState.resumed), isTrue);
      expect(openOnIOS(null), isTrue, reason: 'no state reported yet');
      expect(
        openOnIOS(AppLifecycleState.inactive),
        isFalse,
        reason: 'requests failed on wake out of the foreground while inactive',
      );
      expect(openOnIOS(AppLifecycleState.hidden), isFalse);
      expect(openOnIOS(AppLifecycleState.paused), isFalse);
      expect(openOnIOS(AppLifecycleState.detached), isFalse);
    });

    test('on Android, until the app is stopped', () {
      expect(openOnAndroid(AppLifecycleState.resumed), isTrue);
      expect(
        openOnAndroid(AppLifecycleState.inactive),
        isTrue,
        reason: 'an unfocused window in split screen keeps running',
      );
      expect(openOnAndroid(AppLifecycleState.hidden), isFalse);
      expect(openOnAndroid(AppLifecycleState.paused), isFalse);
      expect(openOnAndroid(AppLifecycleState.detached), isFalse);
    });

    test('on the web and computers, always', () {
      for (final state in [null, ...AppLifecycleState.values]) {
        expect(openElsewhere(state), isTrue, reason: '$state');
      }
    });
  });

  test('closes and opens with the app lifecycle', () {
    var changes = 0;
    void count() => changes++;
    gate.open.addListener(count);
    addTearDown(() => gate.open.removeListener(count));

    gate.didChangeAppLifecycleState(AppLifecycleState.inactive);
    expect(gate.open.value, isFalse);
    gate.didChangeAppLifecycleState(AppLifecycleState.paused);
    expect(gate.open.value, isFalse);
    gate.didChangeAppLifecycleState(AppLifecycleState.resumed);
    expect(gate.open.value, isTrue);
    expect(changes, 2, reason: 'listeners hear each change, not each state');
  });

  test('untilOpen waits for the gate to open', () async {
    var opened = false;
    gate.didChangeAppLifecycleState(AppLifecycleState.paused);
    unawaited(gate.untilOpen().then((_) => opened = true));
    await pumpEventQueue();
    expect(opened, isFalse);

    gate.didChangeAppLifecycleState(AppLifecycleState.resumed);
    await pumpEventQueue();
    expect(opened, isTrue);
  });

  group('run', () {
    test('waits for the gate before the work starts', () async {
      var started = false;
      gate.didChangeAppLifecycleState(AppLifecycleState.paused);
      final done = gate.run(() async {
        started = true;
        return 'ok';
      }, cutOff: (_) => false);
      await pumpEventQueue();
      expect(started, isFalse);

      gate.didChangeAppLifecycleState(AppLifecycleState.resumed);
      expect(await done, 'ok');
      expect(started, isTrue);
    });

    test('runs the work again when a closing cut it off', () async {
      final attempts = <Completer<String>>[];
      final done = gate.run(() {
        final attempt = Completer<String>();
        attempts.add(attempt);
        return attempt.future;
      }, cutOff: (result) => result == 'no answer');
      await pumpEventQueue();

      // The app leaves the foreground with the read in flight, which fails on
      // the next wake.
      gate.didChangeAppLifecycleState(AppLifecycleState.paused);
      attempts.single.complete('no answer');
      await pumpEventQueue();
      expect(attempts, hasLength(1), reason: 'no second try in the background');

      gate.didChangeAppLifecycleState(AppLifecycleState.resumed);
      await pumpEventQueue();
      expect(attempts, hasLength(2));
      attempts.last.complete('answered');
      expect(await done, 'answered');
    });

    test('returns a failure the gate had no part in', () async {
      var attempts = 0;
      final result = await gate.run(() async {
        attempts++;
        return 'no answer';
      }, cutOff: (result) => result == 'no answer');

      expect(result, 'no answer');
      expect(
        attempts,
        1,
        reason: 'the gate stayed open, so the failure stands',
      );
    });

    test('returns a result the closing did not cause', () async {
      final attempt = Completer<String>();
      final done = gate.run(
        () => attempt.future,
        cutOff: (result) => result == 'no answer',
      );
      await pumpEventQueue();
      gate.didChangeAppLifecycleState(AppLifecycleState.paused);
      attempt.complete('a server error');

      expect(
        await done,
        'a server error',
        reason: 'an answer from the server is not the suspension\'s doing',
      );
    });
  });
}
