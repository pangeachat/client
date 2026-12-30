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
}
