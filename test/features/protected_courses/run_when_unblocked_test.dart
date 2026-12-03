import 'package:flutter/foundation.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/features/protected_courses/run_when_unblocked.dart';

/// The Protected course prompt gives way to the world-map tour and must still
/// show once the tour ends, in the same session.
void main() {
  late ValueNotifier<int> tourEnded;
  late bool tourRunning;
  late int runs;

  RunWhenUnblocked gate() => RunWhenUnblocked(
    blocked: () => tourRunning,
    retry: tourEnded,
    run: () => runs++,
  )..start();

  setUp(() {
    tourEnded = ValueNotifier(0);
    tourRunning = false;
    runs = 0;
  });

  test('runs at once when nothing blocks it', () {
    gate();
    expect(runs, 1);
  });

  test('waits while blocked, then runs when the tour ends', () {
    tourRunning = true;
    gate();
    expect(runs, 0);

    tourRunning = false;
    tourEnded.value++;
    expect(runs, 1);
  });

  test('a tour end that hands off to another tour keeps waiting', () {
    tourRunning = true;
    gate();
    tourEnded.value++;
    expect(runs, 0);

    tourRunning = false;
    tourEnded.value++;
    expect(runs, 1);
  });

  test('runs once only, however many tours end afterwards', () {
    gate();
    tourEnded.value++;
    tourEnded.value++;
    expect(runs, 1);
  });

  test('a disposed gate never runs', () {
    tourRunning = true;
    gate().dispose();
    tourRunning = false;
    tourEnded.value++;
    expect(runs, 0);
  });
}
