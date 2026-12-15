import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/pangea/common/network/concurrent_read_limit.dart';

void main() {
  late ConcurrentReadLimit limit;
  late List<String> started;
  late Map<String, Completer<String>> reads;

  setUp(() {
    limit = ConcurrentReadLimit(
      maxRunning: 2,
      maxHold: const Duration(seconds: 20),
    );
    started = [];
    reads = {};
  });

  Future<String> ask(String key) => limit.run(key, () {
    started.add(key);
    return (reads[key] = Completer<String>()).future;
  });

  test('runs only as many as the limit, the last asked for next', () {
    fakeAsync((async) {
      final results = <String>[];
      for (final key in ['a', 'b', 'c', 'd']) {
        ask(key).then(results.add);
      }
      async.flushMicrotasks();
      expect(started, ['a', 'b']);

      reads['a']!.complete('A');
      async.flushMicrotasks();
      expect(started, ['a', 'b', 'd']);

      reads['b']!.complete('B');
      async.flushMicrotasks();
      reads['c']!.complete('C');
      reads['d']!.complete('D');
      async.flushMicrotasks();
      expect(results, unorderedEquals(['A', 'B', 'C', 'D']));
    });
  });

  test('a waiting read asked for again goes next', () {
    fakeAsync((async) {
      ['a', 'b', 'c', 'd'].forEach(ask);
      limit.moveToFront('c');
      reads['a']!.complete('A');
      async.flushMicrotasks();
      expect(started, ['a', 'b', 'c']);
    });
  });

  test('a read that throws gives its place to the next', () {
    fakeAsync((async) {
      Object? error;
      ask('a').catchError((Object e) {
        error = e;
        return '';
      });
      ['b', 'c'].forEach(ask);
      reads['a']!.completeError(Exception('failed'));
      async.flushMicrotasks();
      expect(error, isException);
      expect(started, ['a', 'b', 'c']);
    });
  });

  test('a read that hangs stops holding its place, and gives it up once', () {
    fakeAsync((async) {
      String? answer;
      ask('a').then((value) => answer = value);
      ['b', 'c', 'd', 'e'].forEach(ask);
      async.elapse(const Duration(seconds: 20));
      expect(started, ['a', 'b', 'e', 'd']);

      // It still answers whoever asked, and frees no second place.
      reads['a']!.complete('A');
      async.flushMicrotasks();
      expect(answer, 'A');
      expect(started, ['a', 'b', 'e', 'd']);
    });
  });
}
