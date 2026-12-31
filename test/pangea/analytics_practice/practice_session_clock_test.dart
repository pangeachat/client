import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/features/analytics/construct_type_enum.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/analytics_practice_session_model.dart';

/// The practice clock's zero is the first exercise on screen, not the moment
/// the session's targets were selected — a slow first generation must not
/// spend the learner's speed bonus (#8966). See
/// practice-exercises.instructions.md, "A session's life".
void main() {
  AnalyticsPracticeSessionModel session() => AnalyticsPracticeSessionModel(
    type: ConstructTypeEnum.vocab,
    practiceTargets: const [],
    userL1: 'en',
    userL2: 'de',
  );

  group('practice session clock', () {
    test('has not started when the session is built', () {
      expect(session().startedAt, isNull);
    });

    test('time on read-aloud items stays on the clock but off the speed '
        'bonus', () {
      final model = session();
      model.setElapsedSeconds(80);
      model.addReadAloudSeconds(25);

      expect(model.state.elapsedSeconds, 80);
      expect(model.state.bonusClockSeconds, 55);
      expect(
        AnalyticsPracticeSessionState.fromJson(
          model.state.toJson(),
        ).readAloudSeconds,
        25,
      );
    });

    // Will, 2026-12-30.
    for (final (size, limit) in [(5, 30), (10, 60), (20, 120)]) {
      test('the speed bonus allows $limit seconds for $size exercises', () {
        AnalyticsPracticeSessionModel after(int seconds) =>
            AnalyticsPracticeSessionModel(
              type: ConstructTypeEnum.vocab,
              practiceTargets: const [],
              userL1: 'en',
              userL2: 'de',
              size: size,
            )..setElapsedSeconds(seconds);
        expect(after(limit).earnsTimeBonus, isTrue);
        expect(after(limit + 1).earnsTimeBonus, isFalse);
        expect(
          AnalyticsPracticeSessionModel.fromJson(
            after(limit).toJson(),
          ).secondsForBonus,
          limit,
        );
      });
    }

    test('markStarted stamps the clock', () {
      final model = session();
      final before = DateTime.now();
      model.markStarted();

      expect(model.startedAt, isNotNull);
      expect(
        model.startedAt!.isBefore(before.subtract(const Duration(seconds: 1))),
        isFalse,
      );
    });

    test('markStarted is idempotent — later exercises never restart it', () {
      final model = session();
      model.markStarted();
      final first = model.startedAt;

      model.markStarted();
      expect(model.startedAt, first);
    });
  });
}
