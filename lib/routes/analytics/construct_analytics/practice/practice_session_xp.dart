import 'package:fluffychat/features/analytics/construct_use_model.dart';
import 'package:fluffychat/features/analytics/construct_use_type_enum.dart';
import 'package:fluffychat/features/analytics/constructs_model.dart';
import 'package:fluffychat/features/analytics/xp_values.dart';
import 'package:fluffychat/features/quests/mission_xp_cache.dart';
import 'package:fluffychat/features/quests/quest_progression_resolver.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/analytics_practice_session_model.dart';

/// What a finished practice session's XP did, read back from the learner's
/// analytics by the rules the Mission meters read it by, rather than summed
/// from the answers: XP past a word's flower cap counts nowhere, and a
/// read-aloud item pays words outside the Mission's list (#9633).
class PracticeSessionXp {
  /// XP from right answers, each at least 0.
  final int answers;

  /// XP wrong answers took off, 0 or less.
  final int wrongAnswers;

  /// XP hints took off, 0 or less.
  final int hints;

  final int accuracyBonus;
  final int speedBonus;

  /// What the exercises the learner was given could have paid: every answer
  /// right, no hints, both bonuses. Unlike the start page's best case
  /// ([AnalyticsPracticeSessionModel.maxXp]) it is worked out from what came
  /// up, and leaves out words at their flower cap, so a perfect session
  /// reaches it.
  final int possible;

  /// How far the Mission's practice share moved. Null outside Objective
  /// practice.
  final int? missionGain;

  /// XP the session's uses earned within each word's flower cap: the sum of
  /// the sources above.
  int get counted =>
      answers + wrongAnswers + hints + accuracyBonus + speedBonus;

  const PracticeSessionXp({
    required this.answers,
    required this.wrongAnswers,
    required this.hints,
    required this.accuracyBonus,
    required this.speedBonus,
    required this.possible,
    this.missionGain,
  });

  /// [sessionUses] are the uses the session recorded; [learnerUses] the
  /// learner's uses in its language as `AnalyticsDataService.getUses` returns
  /// them, cap-filtered and including the session's. [missionLemmas] is the
  /// Mission's credited word list, for Objective practice. [missedUses] are
  /// what better reads would have added, and [accuracyBonus] and [speedBonus]
  /// say which bonuses the session earned.
  factory PracticeSessionXp.measure({
    required Iterable<OneConstructUse> sessionUses,
    required Iterable<OneConstructUse> learnerUses,
    Set<String>? missionLemmas,
    Iterable<OneConstructUse> missedUses = const [],
    bool accuracyBonus = false,
    bool speedBonus = false,
  }) {
    // Matched by what a use is and when, to the millisecond the store keeps.
    // An answer's accuracy and speed bonuses can share all of that, so
    // matches are counted rather than looked up.
    final unmatched = <String, int>{};
    for (final use in sessionUses) {
      unmatched.update(_key(use), (n) => n + 1, ifAbsent: () => 1);
    }
    final counted = <OneConstructUse>[];
    final wordXp = <String, int>{};
    final others = <OneConstructUse>[];
    for (final use in learnerUses) {
      wordXp.update(
        use.identifier.string,
        (xp) => xp + use.xp,
        ifAbsent: () => use.xp,
      );
      final key = _key(use);
      final left = unmatched[key] ?? 0;
      if (left == 0) {
        others.add(use);
        continue;
      }
      unmatched[key] = left - 1;
      counted.add(use);
    }

    var answers = 0;
    var wrong = 0;
    var hints = 0;
    var bonuses = 0;
    for (final use in counted) {
      if (use.useType == ConstructUseTypeEnum.bonus) {
        bonuses += use.xp;
      } else if (use.useType == ConstructUseTypeEnum.hint) {
        hints += use.xp;
      } else if (use.xp < 0) {
        wrong += use.xp;
      } else {
        answers += use.xp;
      }
    }
    // The two bonuses are recorded as the same uses, so where both were
    // earned they share what counted.
    final speed = !speedBonus
        ? 0
        : accuracyBonus
        ? bonuses ~/ 2
        : bonuses;

    // A right answer that did not count is one past its word's cap; below the
    // cap, it is of a word that earns nothing, which could not have paid.
    final countedKeys = counted.map(_key).toSet();
    final right = sessionUses.where(
      (use) =>
          use.xp > 0 &&
          use.useType != ConstructUseTypeEnum.bonus &&
          (countedKeys.contains(_key(use)) ||
              (wordXp[use.identifier.string] ?? 0) >= kXpForFlower),
    );

    int? missionGain;
    if (missionLemmas != null) {
      int missionPractice(Iterable<OneConstructUse> uses) =>
          MissionXpBreakdown.practiceFor(
            missionLemmas,
            MissionXpCache.practiceXpByLemmaOf(uses),
          );
      missionGain = missionPractice(learnerUses) - missionPractice(others);
    }
    return PracticeSessionXp(
      answers: answers,
      wrongAnswers: wrong,
      hints: hints,
      accuracyBonus: bonuses - speed,
      speedBonus: speed,
      possible: _perfectXp([...right, ...missedUses], before: others),
      missionGain: missionGain,
    );
  }

  /// What [answers] would have added, with no hint or wrong answer among them
  /// and both bonuses for each, to words that had [before]. Each word stops
  /// earning once it has reached its flower cap, and the use that crosses the
  /// cap counts whole, as in [ConstructUses.cappedUses].
  static int _perfectXp(
    List<OneConstructUse> answers, {
    required Iterable<OneConstructUse> before,
  }) {
    final wordXp = <String, int>{};
    for (final use in before) {
      wordXp.update(
        use.identifier.string,
        (xp) => xp + use.xp,
        ifAbsent: () => use.xp,
      );
    }
    var earned = 0;
    void earn(OneConstructUse use, int xp) {
      final word = use.identifier.string;
      final total = wordXp[word] ?? 0;
      if (total >= kXpForFlower) return;
      wordXp[word] = total + xp;
      earned += xp;
    }

    final inOrder = [...answers]
      ..sort((a, b) => a.timeStamp.compareTo(b.timeStamp));
    for (final use in inOrder) {
      earn(use, use.xp);
    }
    // Bonuses are recorded when the session finishes, after every answer.
    for (final use in [...inOrder, ...inOrder]) {
      earn(use, ConstructUseTypeEnum.bonus.pointValue);
    }
    return earned;
  }

  static String _key(OneConstructUse use) =>
      '${use.identifier.string}|${use.useType.name}|'
      '${use.timeStamp.millisecondsSinceEpoch}';
}
