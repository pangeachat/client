import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/pangea/common/utils/repeated_error_counter.dart';

/// #9887: the global error sinks count each error by its type, its message
/// and the top of its stack, so one that repeats is reported at its 1st, 10th,
/// 100th, … occurrence.
void main() {
  late RepeatedErrorCounter counter;

  setUp(() => counter = RepeatedErrorCounter());

  StackTrace vmTrace(List<String> functions) => StackTrace.fromString(
    [
      for (var i = 0; i < functions.length; i++)
        '#$i      ${functions[i]} (package:fluffychat/x.dart:${i + 1}:1)',
    ].join('\n'),
  );

  StackTrace v8Trace(String header, List<String> functions) =>
      StackTrace.fromString(
        [
          header,
          for (final function in functions)
            '    at $function (https://app.pangea.chat/main.dart.js:1:1)',
        ].join('\n'),
      );

  group('isReported', () {
    test('is true for the first occurrence and each power of ten', () {
      for (final occurrences in [1, 10, 100, 1000, 1000000]) {
        expect(
          RepeatedErrorCounter.isReported(occurrences),
          isTrue,
          reason: '$occurrences',
        );
      }
    });

    test('is false for every other occurrence', () {
      for (final occurrences in [0, 2, 9, 11, 20, 99, 101, 110, 1001]) {
        expect(
          RepeatedErrorCounter.isReported(occurrences),
          isFalse,
          reason: '$occurrences',
        );
      }
    });
  });

  group('record', () {
    test('counts each occurrence of the same error', () {
      final stack = vmTrace(['PictureLayer.addToScene']);
      expect(
        [
          for (var i = 0; i < 3; i++)
            counter.record(StateError('picture is null'), stack),
        ],
        [1, 2, 3],
      );
    });

    test('keeps the same message thrown from two places apart', () {
      expect(counter.record(StateError('x'), vmTrace(['renderA'])), 1);
      expect(counter.record(StateError('x'), vmTrace(['renderB'])), 1);
    });

    test('keeps two types with the same message apart', () {
      final stack = vmTrace(['render']);
      expect(counter.record(_FirstError(), stack), 1);
      expect(counter.record(_SecondError(), stack), 1);
    });

    test('keeps two messages from the same place apart', () {
      final stack = vmTrace(['render']);
      expect(counter.record(StateError('x'), stack), 1);
      expect(counter.record(StateError('y'), stack), 1);
    });

    test('counts an error with no stack by its type and message', () {
      expect(counter.record(StateError('x'), null), 1);
      expect(counter.record(StateError('x'), null), 2);
    });

    test('a frame within the top of the stack tells two errors apart', () {
      final top = [
        for (var i = 1; i < RepeatedErrorCounter.signatureFrames; i++) 'f$i',
      ];
      expect(counter.record(StateError('x'), vmTrace([...top, 'here'])), 1);
      expect(counter.record(StateError('x'), vmTrace([...top, 'there'])), 1);
    });

    test('a frame below the top of the stack does not', () {
      final top = [
        for (var i = 0; i < RepeatedErrorCounter.signatureFrames; i++) 'f$i',
      ];
      expect(counter.record(StateError('x'), vmTrace([...top, 'here'])), 1);
      expect(counter.record(StateError('x'), vmTrace([...top, 'there'])), 2);
    });

    test('reads a V8 trace from its first frame, not the error text above '
        'it', () {
      // The text is the error's own message, here longer than the frames
      // compared: read as frames, it would merge the two places.
      final header = List.filled(
        RepeatedErrorCounter.signatureFrames + 1,
        'Null check operator used on a null value',
      ).join('\n');
      expect(counter.record(StateError('x'), v8Trace(header, ['renderA'])), 1);
      expect(counter.record(StateError('x'), v8Trace(header, ['renderB'])), 1);
    });
  });

  test('forgets the least recently seen error past maxEntries', () {
    for (var i = 0; i < RepeatedErrorCounter.maxEntries; i++) {
      counter.record(StateError('error $i'), null);
    }
    // Seen again, so it is now the most recent; error 1 is the least.
    counter.record(StateError('error 0'), null);
    counter.record(StateError('one too many'), null);

    expect(counter.record(StateError('error 0'), null), 3);
    expect(counter.record(StateError('error 1'), null), 1);
  });
}

class _FirstError {
  @override
  String toString() => 'the same message';
}

class _SecondError {
  @override
  String toString() => 'the same message';
}
