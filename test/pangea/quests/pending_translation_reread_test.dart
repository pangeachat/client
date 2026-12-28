import 'dart:async';

import 'package:flutter/widgets.dart';

import 'package:async/async.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/features/quests/repo/pending_translation_reread.dart';
import 'package:fluffychat/pangea/common/network/pangea_http_exception.dart';
import 'package:fluffychat/pangea/common/network/rate_limit_pause.dart';
import 'package:fluffychat/pangea/common/utils/suspension_gate.dart';

/// When a page repeats its activity read while cards are being translated
/// (pangeachat/2-step-choreographer#3104). Here an answer is just "is anything
/// still pending".
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  /// Seconds after the first answer at which each re-read went out.
  late List<int> readAt;
  late List<bool> shown;

  setUp(() {
    readAt = [];
    shown = [];
    RateLimitPause.choreoReads.reset();
    SuspensionGate.instance.resetForTest();
  });

  tearDown(() {
    RateLimitPause.now = DateTime.now;
    RateLimitPause.choreoReads.reset();
    SuspensionGate.instance.resetForTest();
  });

  /// Runs [body] with a re-read whose nth read answers [answers]`(n)`.
  void withReread(
    Result<bool> Function(int read) answers,
    void Function(FakeAsync async, PendingTranslationReread<bool> reread)
    body, {
    bool Function()? isShowing,
  }) => fakeAsync((async) {
    RateLimitPause.now = async.getClock(DateTime(2026, 12, 24)).now;
    body(
      async,
      PendingTranslationReread<bool>(
        read: () async {
          readAt.add(async.elapsed.inSeconds);
          return answers(readAt.length);
        },
        pendingCount: (pending) => pending ? 1 : 0,
        onRead: shown.add,
        isShowing: isShowing,
      ),
    );
  });

  test(
    're-reads every 15 seconds while pending, and stops once nothing is',
    () {
      withReread((read) => Result.value(read < 3), (async, reread) {
        reread.follow(true);
        async.elapse(const Duration(minutes: 10));
      });
      expect(readAt, [15, 30, 45]);
      expect(shown, [true, true, false]);
    },
  );

  test('never reads when nothing is pending', () {
    withReread((_) => Result.value(true), (async, reread) {
      reread.follow(false);
      async.elapse(const Duration(minutes: 10));
    });
    expect(readAt, isEmpty);
  });

  test('stops after 2 minutes with translations still pending', () {
    withReread((_) => Result.value(true), (async, reread) {
      reread.follow(true);
      async.elapse(const Duration(minutes: 10));
    });
    expect(readAt, [15, 30, 45, 60, 75, 90, 105]);
  });

  group('with several entries waiting', () {
    /// Seconds at which reads went out when the first answer leaves [first]
    /// entries waiting and the nth read leaves [left]`(n)`.
    List<int> readTimes(int first, int Function(int read) left) {
      fakeAsync((async) {
        RateLimitPause.now = async.getClock(DateTime(2026, 12, 24)).now;
        PendingTranslationReread<int>(
          read: () async {
            readAt.add(async.elapsed.inSeconds);
            return Result.value(left(readAt.length));
          },
          pendingCount: (pending) => pending,
          onRead: (_) {},
        ).follow(first);
        async.elapse(const Duration(hours: 1));
      });
      return readAt;
    }

    test('goes on past 2 minutes while translations arrive', () {
      expect(readTimes(20, (read) => 20 - read), hasLength(20));
    });

    test('stops 2 minutes after the last translation arrived', () {
      expect(readTimes(3, (read) => read < 4 ? 3 : 2).last, 60 + 105);
    });

    test('a count that goes up and back down does not keep it going', () {
      expect(readTimes(3, (read) => read.isOdd ? 4 : 3).last, 105);
    });
  });

  test('is active until it stops, and shows the last answer again then', () {
    withReread((_) => Result.error('offline'), (async, reread) {
      expect(reread.isActive, isFalse);
      reread.follow(true);
      async.elapse(const Duration(seconds: 119));
      expect(reread.isActive, isTrue);
      expect(shown, isEmpty);

      async.elapse(const Duration(seconds: 2));
      expect(reread.isActive, isFalse);
      expect(shown, [true]);
    });
  });

  for (final (name, late) in [
    ('still pending', Result.value(true)),
    ('translated', Result.value(false)),
    ('a failure', Result<bool>.error('timed out')),
  ]) {
    test('a read that hangs does not hold it past 2 minutes, and its late '
        'answer ($name) does not start it again', () {
      fakeAsync((async) {
        RateLimitPause.now = async.getClock(DateTime(2026, 12, 24)).now;
        final hanging = Completer<Result<bool>>();
        final reread = PendingTranslationReread<bool>(
          read: () {
            readAt.add(async.elapsed.inSeconds);
            return hanging.future;
          },
          pendingCount: (pending) => pending ? 1 : 0,
          onRead: shown.add,
        )..follow(true);

        async.elapse(const Duration(seconds: 119));
        expect(reread.isActive, isTrue);
        async.elapse(const Duration(seconds: 1));
        expect(reread.isActive, isFalse);
        expect(shown, [true]);

        hanging.complete(late);
        async.elapse(const Duration(minutes: 10));
        expect(reread.isActive, isFalse);
        expect(shown, [true, if (late.asValue case final value?) value.value]);
        expect(readAt, [15]);
      });
    });
  }

  test('is no longer active when it shows the finished answer', () {
    fakeAsync((async) {
      RateLimitPause.now = async.getClock(DateTime(2026, 12, 24)).now;
      final activeWhenShown = <bool>[];
      late final PendingTranslationReread<bool> reread;
      reread = PendingTranslationReread(
        read: () async => Result.value(false),
        pendingCount: (pending) => pending ? 1 : 0,
        onRead: (_) => activeWhenShown.add(reread.isActive),
      )..follow(true);
      async.elapse(const Duration(minutes: 10));
      expect(activeWhenShown, [false]);
    });
  });

  test('is not active once the learner left', () {
    withReread((_) => Result.value(true), (async, reread) {
      reread
        ..follow(true)
        ..cancel();
      expect(reread.isActive, isFalse);
      async.elapse(const Duration(minutes: 10));
    });
    expect(shown, isEmpty);
  });

  test('stops when the learner leaves', () {
    withReread((_) => Result.value(true), (async, reread) {
      reread.follow(true);
      async.elapse(const Duration(seconds: 20));
      reread.cancel();
      async.elapse(const Duration(minutes: 10));
    });
    expect(readAt, [15]);
  });

  test('an answer that lands after the learner left is not shown', () {
    fakeAsync((async) {
      RateLimitPause.now = async.getClock(DateTime(2026, 12, 24)).now;
      final reread = PendingTranslationReread<bool>(
        read: () async {
          readAt.add(async.elapsed.inSeconds);
          await Future<void>.delayed(const Duration(seconds: 5));
          return Result.value(true);
        },
        pendingCount: (pending) => pending ? 1 : 0,
        onRead: shown.add,
      )..follow(true);
      async.elapse(const Duration(seconds: 17));
      reread.cancel();
      async.elapse(const Duration(minutes: 10));
    });
    expect(readAt, [15]);
    expect(shown, isEmpty);
  });

  Result<bool> throttled(Duration retryAfter) {
    final error = PangeaHttpException(
      statusCode: 429,
      method: 'GET',
      path: '/choreo',
      retryAfter: retryAfter,
    );
    // What the repos do with a failed read.
    RateLimitPause.choreoReads.recordFailure(error);
    return Result.error(error);
  }

  test('a 429 waits as long as Retry-After says', () {
    withReread(
      (read) => read == 1
          ? throttled(const Duration(seconds: 40))
          : Result.value(false),
      (async, reread) {
        reread.follow(true);
        async.elapse(const Duration(minutes: 10));
      },
    );
    expect(readAt, [15, 55]);
    expect(shown, [false]);
  });

  test('a Retry-After past the 2 minutes ends it', () {
    withReread((_) => throttled(const Duration(minutes: 5)), (async, reread) {
      reread.follow(true);
      async.elapse(const Duration(minutes: 10));
    });
    expect(readAt, [15]);
  });

  test('a failed read shows nothing and is tried again', () {
    withReread(
      (read) => read == 1 ? Result.error('no connection') : Result.value(false),
      (async, reread) {
        reread.follow(true);
        async.elapse(const Duration(minutes: 10));
      },
    );
    expect(readAt, [15, 30]);
    expect(shown, [false]);
  });

  test(
    'reads nothing while the page is covered, and goes on once it is not',
    () {
      var showing = false;
      withReread((_) => Result.value(false), (async, reread) {
        reread.follow(true);
        async.elapse(const Duration(seconds: 40));
        expect(readAt, isEmpty);
        showing = true;
        async.elapse(const Duration(minutes: 10));
      }, isShowing: () => showing);
      expect(readAt, [45]);
    },
  );

  group('time the learner is away does not count toward the 2 minutes:', () {
    test('a covered page', () {
      var showing = true;
      withReread((_) => Result.value(true), (async, reread) {
        reread.follow(true);
        async.elapse(const Duration(seconds: 50));
        showing = false;
        async.elapse(const Duration(minutes: 10));
        expect(readAt, [15, 30, 45]);
        expect(reread.isActive, isTrue);

        showing = true;
        async.elapse(const Duration(minutes: 10));
        expect(reread.isActive, isFalse);
      }, isShowing: () => showing);
      // The hold is noticed at 60 seconds, with 60 left.
      expect(readAt.skip(3), [660, 675, 690, 705]);
    });

    test('a page covered as the 2 minutes run out is read once more', () {
      var showing = true;
      withReread((_) => Result.value(true), (async, reread) {
        reread.follow(true);
        async.elapse(const Duration(seconds: 110));
        showing = false;
        async.elapse(const Duration(minutes: 10));
        expect(reread.isActive, isTrue);
        showing = true;
        async.elapse(const Duration(minutes: 10));
        expect(reread.isActive, isFalse);
      }, isShowing: () => showing);
      expect(readAt.where((at) => at > 110), isNotEmpty);
    });

    /// Runs [during] with a clock that can jump ahead of the timers, as it
    /// does when the device or the OS froze the app.
    void withSleep(
      Future<Result<bool>> Function() read,
      void Function(
        FakeAsync async,
        PendingTranslationReread<bool> reread,
        void Function(Duration) sleep,
      )
      during,
    ) => fakeAsync((async) {
      var slept = Duration.zero;
      final clock = async.getClock(DateTime(2026, 12, 24));
      RateLimitPause.now = () => clock.now().add(slept);
      during(
        async,
        PendingTranslationReread<bool>(
          read: () {
            readAt.add(async.elapsed.inSeconds);
            return read();
          },
          pendingCount: (pending) => pending ? 1 : 0,
          onRead: shown.add,
        ),
        (time) => slept += time,
      );
    });

    test('a device asleep', () {
      withSleep(() async => Result.value(true), (async, reread, sleep) {
        reread.follow(true);
        async.elapse(const Duration(seconds: 50));
        sleep(const Duration(hours: 1));
        async.elapse(const Duration(minutes: 10));
        expect(reread.isActive, isFalse);
      });
      expect(readAt, [15, 30, 45, 60, 75, 90, 105]);
    });

    test('a device asleep that wakes as the 2 minutes run out', () {
      withSleep(() async => Result.value(true), (async, reread, sleep) {
        reread.follow(true);
        async.elapse(const Duration(seconds: 106));
        sleep(const Duration(hours: 1));
        async.elapse(const Duration(seconds: 60));
        expect(reread.isActive, isFalse);
      });
      expect(readAt.skip(7), [120]);
    });

    test('a device asleep during a read', () {
      var reads = 0;
      withSleep(
        () async {
          if (++reads == 3) {
            await Future<void>.delayed(const Duration(seconds: 2));
          }
          return Result.value(true);
        },
        (async, reread, sleep) {
          reread.follow(true);
          async.elapse(const Duration(seconds: 46));
          sleep(const Duration(hours: 1));
          async.elapse(const Duration(seconds: 30));
          expect(reread.isActive, isTrue);
          expect(readAt, [15, 30, 45, 62]);
          async.elapse(const Duration(minutes: 10));
          expect(reread.isActive, isFalse);
        },
      );
    });
  });

  test('reads nothing while the OS may suspend the app', () {
    withReread((_) => Result.value(true), (async, reread) {
      reread.follow(true);
      SuspensionGate.instance.opensIn = (_) => false;
      SuspensionGate.instance.didChangeAppLifecycleState(
        AppLifecycleState.paused,
      );
      async.elapse(const Duration(minutes: 10));
    });
    expect(readAt, isEmpty);
  });
}
