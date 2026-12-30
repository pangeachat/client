import 'dart:math';

import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/routes/analytics/construct_analytics/practice/practice_target_lookup.dart';

void main() {
  group('lookUpPracticeTargets', () {
    test('looks up ten at once and keeps the order', () async {
      var running = 0;
      var most = 0;
      final found = await lookUpPracticeTargets(
        List.generate(25, (i) => i),
        limit: 50,
        targetsOf: (i) async {
          running++;
          if (running > most) most = running;
          // Later ones answer first.
          await Future<void>.delayed(Duration(milliseconds: 25 - i));
          running--;
          return [i];
        },
      );
      expect(found, List.generate(25, (i) => i));
      expect(most, 10);
    });

    test('stops once there are enough, passing over what has none', () async {
      var asked = 0;
      final found = await lookUpPracticeTargets(
        List.generate(100, (i) => i),
        limit: 12,
        targetsOf: (i) async {
          asked++;
          return i.isEven ? [i] : <int>[];
        },
      );
      expect(found, List.generate(12, (i) => i * 2));
      expect(asked, 30);
    });
  });

  group('lookUpRankedTargets', () {
    test('a form goes to the best-ranked item that needs it', () async {
      // The first item's own form has no example, so it falls back to the one
      // the second item would otherwise take.
      final found = await lookUpRankedTargets(
        [
          (name: 'best', forms: ['a', 'b']),
          (name: 'next', forms: ['b', 'c']),
        ],
        limit: 10,
        candidatesOf: (item) => item.forms,
        lookUp: (item, form) async {
          await Future<void>.delayed(
            Duration(milliseconds: form == 'a' ? 9 : 1),
          );
          return form == 'a' ? null : '${item.name} $form';
        },
      );
      expect(found, ['best b', 'next c']);
    });

    test('gives what one at a time would', () async {
      for (var seed = 0; seed < 200; seed++) {
        final random = Random(seed);
        final items = [
          for (var i = 0; i < 35; i++)
            {for (var f = 0; f < 3; f++) random.nextInt(40)}.toList(),
        ];
        final missing = {
          for (var i = 0; i < 35; i++)
            for (var f = 0; f < 40; f++)
              if (random.nextInt(3) == 0) (i, f),
        };
        final limit = 5 + random.nextInt(30);

        final expected = <(int, int)>[];
        final tried = <int>{};
        for (var i = 0; i < items.length && expected.length < limit; i++) {
          for (final form in items[i]) {
            if (!tried.add(form) || missing.contains((i, form))) continue;
            expected.add((i, form));
            break;
          }
        }

        expect(
          await lookUpRankedTargets(
            List.generate(items.length, (i) => i),
            limit: limit,
            candidatesOf: (i) => items[i],
            lookUp: (i, form) async =>
                missing.contains((i, form)) ? null : (i, form),
          ),
          expected,
          reason: 'seed $seed',
        );
      }
    });

    test('looks up ten at once when all are found', () async {
      var running = 0;
      var most = 0;
      final found = await lookUpRankedTargets(
        List.generate(20, (i) => i),
        limit: 20,
        // Every item shares its first form with the one before it.
        candidatesOf: (i) => [i ~/ 2, 100 + i],
        lookUp: (i, form) async {
          most = max(most, ++running);
          await Future<void>.delayed(const Duration(milliseconds: 1));
          running--;
          return form;
        },
      );
      expect(found.length, 20);
      expect(most, 10);
    });
  });
}
