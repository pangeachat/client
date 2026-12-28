import 'dart:math';

import 'package:fluffychat/features/analytics/constructs_model.dart';
import 'package:fluffychat/features/quests/can_do_totals.dart';
import 'package:fluffychat/features/quests/mission_room_xp.dart';
import 'package:fluffychat/features/quests/repo/quest_repo.dart';

/// When a Mission's XP first reached the number a course asks for, replayed
/// from the learner's history, for a completion the app did not see happen
/// (client#9643).
///
/// The XP at each moment is what the Mission's total counts now, over only
/// what existed then: the uses recorded by that moment and the goals awarded
/// by it. A word's XP cap keeps its earliest uses, so the uses up to a moment
/// are the ones the app counted then. The number, and which sessions and words
/// count, are today's.
class MissionCompletionReplay {
  /// Cap-filtered uses in the learner's current language, as
  /// `AnalyticsDataService.getUses` returns them.
  final List<OneConstructUse> _uses;

  /// Which sessions and words count toward each Mission.
  final CanDoTotals _totals;

  MissionCompletionReplay({
    required Iterable<OneConstructUse> uses,
    required CanDoTotals totals,
  }) : _uses = [
         for (final use in uses)
           if (use.xp != 0) use,
       ],
       _totals = totals;

  /// When [missionId]'s XP first reached [xpToComplete], or null when its
  /// history never does. One pass over the Mission's own history in time
  /// order — its sessions and the practice on its words, since nothing else
  /// moves its XP.
  DateTime? firstReached(String missionId, int xpToComplete) {
    final sessions = _totals.sessionsOf(missionId);
    final rooms = {for (final session in sessions) session.roomId};
    final words = _totals.wordsOf(missionId);
    final steps = [
      for (final session in sessions)
        if (session.goalsAt case final at? when session.goalXp != 0)
          _ReplayStep.goals(session.goalXp, at),
      for (final use in _uses)
        if (use.metadata.roomId == null
            ? words.contains(QuestObjectiveGroup.lemmaKey(use.lemma))
            : rooms.contains(use.metadata.roomId))
          _ReplayStep.use(use),
    ]..sort((a, b) => a.at.compareTo(b.at));
    final tally = _MissionXpTally();
    for (var i = 0; i < steps.length; i++) {
      steps[i].applyTo(tally);
      // Everything recorded at one moment counts together.
      final lastAtMoment =
          i == steps.length - 1 || steps[i + 1].at.isAfter(steps[i].at);
      if (lastAtMoment && tally.xp >= xpToComplete) return steps[i].at;
    }
    return null;
  }
}

/// One step of a Mission's history: a use recorded, or a session's goals
/// awarded.
class _ReplayStep {
  final DateTime at;
  final OneConstructUse? _use;
  final int _goalXp;

  _ReplayStep.use(OneConstructUse use)
    : at = use.timeStamp,
      _use = use,
      _goalXp = 0;

  _ReplayStep.goals(int goalXp, this.at) : _use = null, _goalXp = goalXp;

  void applyTo(_MissionXpTally tally) {
    final use = _use;
    if (use != null) {
      tally.addUse(use);
    } else {
      tally.xp += _goalXp;
    }
  }
}

/// A Mission's XP as its history is replayed: running sums per room and part
/// and per word, each counted at no less than zero, as the ring counts them
/// (`MissionRoomXp.of`, `MissionXpCache.practiceXpByLemmaOf`).
class _MissionXpTally {
  /// Running sums, not floored: [xp] counts each at no less than zero.
  final MissionRoomXp _roomSums = MissionRoomXp.of(const []);
  final Map<String, int> _wordSums = {};
  int xp = 0;

  void addUse(OneConstructUse use) {
    final roomId = use.metadata.roomId;
    xp += roomId == null
        ? _add(_wordSums, QuestObjectiveGroup.lemmaKey(use.lemma), use.xp)
        : _add(_roomSums.partOf(use), roomId, use.xp);
  }

  /// Adds [delta] to [key]'s running sum in [sums], and returns how far the
  /// sum moved once floored at zero.
  static int _add(Map<String, int> sums, String key, int delta) {
    final before = sums[key] ?? 0;
    final after = before + delta;
    sums[key] = after;
    return max(0, after) - max(0, before);
  }
}
