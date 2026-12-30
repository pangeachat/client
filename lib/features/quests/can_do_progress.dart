import 'package:fluffychat/features/analytics/construct_use_type_enum.dart';
import 'package:fluffychat/features/quests/quest_progression_resolver.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/construct_analytics_details/learning_skills_enum.dart';

/// One Mission's entry in a course's progress record (client#9643): the
/// learner's one total on it, that XP's parts as its split shows them, and
/// whether it is complete in the course. The JSON names are the teacher
/// dashboard's, which calls Missions Can-Dos.
class CanDoProgress {
  final int xp;
  final MissionXpBreakdown breakdown;

  /// The most XP the learner has ever had on the Mission, which decides
  /// [completed]. Null on an entry an older version of the app wrote, which
  /// is how the two are told apart.
  final int? bestXp;

  /// The message and goal XP in [xp] that the course's own sessions don't
  /// account for (`CanDoTotals.elsewhereXpOf`), so its teacher can see where
  /// the rest came from. Null on an older version's entry.
  final int? elsewhereXp;

  final bool completed;

  /// When the learner first had the XP the record's course asks for. Null
  /// while the Mission is not complete, or until the date is known.
  final DateTime? firstCompletedAt;

  /// The app did not see this Mission reach the number: [firstCompletedAt] is
  /// null until it is replayed from history ([withReplayedDate]), and
  /// reconstructed rather than seen once it is set.
  final bool completedBeforeTracking;

  /// The course's number when the app first saw this Mission complete. Set
  /// once and never changed: what the learner had reached by then, which their
  /// stars record starts from (`CanDoStars.current`). Null when the app never
  /// saw it, or on an entry stored before the record carried it.
  final int? xpToCompleteAtFirstCompletion;

  /// The Mission's XP as its detail page splits it by skill: writing,
  /// speaking, listening and reading ([skillsOf]). Null on an entry stored
  /// before the record carried it, which is not the same as no XP.
  final Map<String, int>? skills;

  /// The Mission's practice XP by construct use type, by the type's name
  /// ([ConstructUseTypeEnum.name]), so the teacher dashboard can show it by
  /// exercise type (admin-dash#434). Covers the same rooms and words as
  /// [MissionXpBreakdown.practice] and adds up to it; a type can net
  /// negative. Null on an entry stored before the record carried it.
  final Map<String, int>? practiceByUse;

  /// The Mission's speaking XP by construct use type, encoded as
  /// [practiceByUse] is, so the teacher dashboard can tell call speech from
  /// voice messages. Adds up to [MissionXpBreakdown.speaking]. Null when
  /// there is none, and on an entry stored before the record carried it.
  final Map<String, int>? speakingByUse;

  /// The XP this Can-Do was completed at in its course, or null if it never
  /// was. An entry stored before [xpToCompleteAtFirstCompletion] was kept
  /// reads the number its record asked for, [recordXpToComplete].
  int? xpAtCompletion(int recordXpToComplete) =>
      xpToCompleteAtFirstCompletion ?? (completed ? recordXpToComplete : null);

  /// The most XP the learner is known to have had on it: [bestXp], or for an
  /// entry stored before that was kept, its XP and what it was completed at,
  /// so a Can-Do completed then stays complete.
  int bestXpIn(int recordXpToComplete) => [
    bestXp ?? 0,
    xp,
    xpAtCompletion(recordXpToComplete) ?? 0,
  ].reduce((a, b) => a > b ? a : b);

  const CanDoProgress({
    required this.xp,
    required this.breakdown,
    required this.completed,
    this.bestXp,
    this.elsewhereXp,
    this.firstCompletedAt,
    this.completedBeforeTracking = false,
    this.xpToCompleteAtFirstCompletion,
    this.skills,
    this.practiceByUse,
    this.speakingByUse,
  });

  static const _xpKey = 'xp';
  static const _chatKey = 'chat';
  static const _speakingKey = 'speaking';
  static const _goalsKey = 'goals';
  static const _practiceKey = 'practice';
  static const _bestXpKey = 'best_xp';
  static const _elsewhereXpKey = 'elsewhere_xp';
  static const _completedKey = 'completed';
  static const _firstCompletedAtKey = 'first_completed_at';
  static const _completedBeforeTrackingKey = 'completed_before_tracking';
  static const _xpToCompleteAtFirstCompletionKey =
      'xp_to_complete_at_first_completion';
  static const _skillsKey = 'skills';
  static const _practiceByUseKey = 'practice_by_use';
  static const _speakingByUseKey = 'speaking_by_use';

  /// The record's skills and their JSON names: goals are no skill, and XP no
  /// skill claims ([LearningSkillsEnum.other]) is not stored.
  static const _skillKeys = {
    LearningSkillsEnum.writing: 'writing',
    LearningSkillsEnum.speaking: 'speaking',
    LearningSkillsEnum.hearing: 'listening',
    LearningSkillsEnum.reading: 'reading',
  };

  /// [xp] as an entry's [skills], every skill present.
  static Map<String, int> skillsOf(Map<LearningSkillsEnum, int> xp) => {
    for (final entry in _skillKeys.entries) entry.value: xp[entry.key] ?? 0,
  };

  /// [xp] as an entry's [practiceByUse], types with no XP left out.
  static Map<String, int> practiceByUseOf(Map<ConstructUseTypeEnum, int> xp) =>
      {
        for (final entry in xp.entries)
          if (entry.value != 0) entry.key.name: entry.value,
      };

  /// [xp] as an entry's [speakingByUse]: encoded as [practiceByUseOf], and
  /// null when no type has XP, so the key is left out.
  static Map<String, int>? speakingByUseOf(Map<ConstructUseTypeEnum, int> xp) {
    final byUse = practiceByUseOf(xp);
    return byUse.isEmpty ? null : byUse;
  }

  /// Whole figures by name out of a stored by-use map; null for anything else.
  static Map<String, int>? _byUseFrom(Object? json) => json is Map
      ? {
          for (final entry in json.entries)
            if (entry.key is String && entry.value is num)
              entry.key as String: (entry.value as num).toInt(),
        }
      : null;

  /// Null for anything that isn't an entry: the record is read from room
  /// state another device may have written.
  static CanDoProgress? fromJson(Object? json) {
    if (json is! Map) return null;
    final bestXp = json[_bestXpKey];
    final elsewhereXp = json[_elsewhereXpKey];
    final firstCompletedAt = json[_firstCompletedAtKey];
    final xpToCompleteAtFirstCompletion =
        json[_xpToCompleteAtFirstCompletionKey];
    final skills = json[_skillsKey];
    return CanDoProgress(
      xp: _intOf(json[_xpKey]),
      breakdown: MissionXpBreakdown(
        chat: _intOf(json[_chatKey]),
        speaking: _intOf(json[_speakingKey]),
        goals: _intOf(json[_goalsKey]),
        practice: _intOf(json[_practiceKey]),
      ),
      bestXp: bestXp is num ? bestXp.toInt() : null,
      elsewhereXp: elsewhereXp is num ? elsewhereXp.toInt() : null,
      completed: json[_completedKey] == true,
      firstCompletedAt: firstCompletedAt is String
          ? DateTime.tryParse(firstCompletedAt)?.toUtc()
          : null,
      completedBeforeTracking: json[_completedBeforeTrackingKey] == true,
      xpToCompleteAtFirstCompletion: xpToCompleteAtFirstCompletion is num
          ? xpToCompleteAtFirstCompletion.toInt()
          : null,
      skills: skills is Map
          ? {for (final key in _skillKeys.values) key: _intOf(skills[key])}
          : null,
      practiceByUse: _byUseFrom(json[_practiceByUseKey]),
      speakingByUse: _byUseFrom(json[_speakingByUseKey]),
    );
  }

  static int _intOf(Object? value) => value is num ? value.toInt() : 0;

  Map<String, Object?> toJson() => {
    _xpKey: xp,
    _chatKey: breakdown.chat,
    _speakingKey: breakdown.speaking,
    _goalsKey: breakdown.goals,
    _practiceKey: breakdown.practice,
    _bestXpKey: ?bestXp,
    _elsewhereXpKey: ?elsewhereXp,
    _completedKey: completed,
    _firstCompletedAtKey: ?firstCompletedAt?.toUtc().toIso8601String(),
    if (completedBeforeTracking) _completedBeforeTrackingKey: true,
    if (xpToCompleteAtFirstCompletion != null)
      _xpToCompleteAtFirstCompletionKey: xpToCompleteAtFirstCompletion,
    if (skills != null) _skillsKey: skills,
    if (practiceByUse != null) _practiceByUseKey: practiceByUse,
    if (speakingByUse != null) _speakingByUseKey: speakingByUse,
  };

  /// The number this entry's date is for, in a record whose course asked for
  /// [recordNumber]: that one, or for an older version's entry the one it was
  /// first completed at, which its date was never moved from.
  int? _dateNumber(int recordNumber) =>
      bestXp == null ? xpToCompleteAtFirstCompletion : recordNumber;

  /// This entry dated from [before], the entry stored last time in a record
  /// whose course asked for [numberBefore]; [number] is what it asks for now.
  /// A date for the same number is kept. A Mission is dated [now] only when it
  /// changes from not complete to complete at one number; any other completion
  /// happened at a moment the app did not see, and awaits its replay, because
  /// a guessed date could not be told from a real one.
  CanDoProgress datedAfter(
    CanDoProgress? before, {
    required int? numberBefore,
    required int number,
    required DateTime now,
  }) {
    final firstNumber = before?.xpToCompleteAtFirstCompletion;
    if (!completed) return _dated(xpToCompleteAtFirstCompletion: firstNumber);
    if (before == null || numberBefore == null) {
      return _dated(completedBeforeTracking: true);
    }
    if (before.firstCompletedAt != null &&
        before._dateNumber(numberBefore) == number) {
      return _dated(
        firstCompletedAt: before.firstCompletedAt,
        completedBeforeTracking: before.completedBeforeTracking,
        xpToCompleteAtFirstCompletion: firstNumber,
      );
    }
    final seen =
        before.bestXp != null && !before.completed && numberBefore == number;
    return _dated(
      firstCompletedAt: seen ? now : null,
      completedBeforeTracking: !seen,
      xpToCompleteAtFirstCompletion: firstNumber ?? (seen ? number : null),
    );
  }

  /// This entry, in a record whose course asked for [number], with what
  /// [other] holds that must not be lost: the higher best XP, the number it
  /// was first completed at, and its date when both are for one number.
  /// [other]'s wins over this entry's. [otherNumber] is what the course asked
  /// for in [other]'s record. Used to keep what another copy of the app stored
  /// (client#9985).
  CanDoProgress keepingFrom(
    CanDoProgress? other, {
    required int number,
    required int otherNumber,
  }) {
    if (other == null) return this;
    final dated =
        other.firstCompletedAt != null &&
        other._dateNumber(otherNumber) == _dateNumber(number);
    final kept = raisedTo(other.bestXp ?? 0, number: number);
    return kept._dated(
      firstCompletedAt: dated ? other.firstCompletedAt : firstCompletedAt,
      completedBeforeTracking: dated
          ? other.completedBeforeTracking
          : completedBeforeTracking,
      xpToCompleteAtFirstCompletion:
          other.xpToCompleteAtFirstCompletion ?? xpToCompleteAtFirstCompletion,
    );
  }

  /// This entry with [best] as its best XP when that is higher, and complete
  /// by it. An older version's entry stays as it is.
  CanDoProgress raisedTo(int best, {required int number}) {
    final own = bestXp;
    if (own == null || own >= best) return this;
    return _dated(
      bestXp: best,
      completed: best >= number,
      firstCompletedAt: firstCompletedAt,
      completedBeforeTracking: completedBeforeTracking,
      xpToCompleteAtFirstCompletion: xpToCompleteAtFirstCompletion,
    );
  }

  /// Whether this entry carries a figure [other] lacks because an older
  /// version wrote it: such an entry is written even at the same XP, or the
  /// field would stay missing until the XP rose.
  bool fillsFieldsOf(CanDoProgress other) =>
      (other.bestXp == null && bestXp != null) ||
      (other.skills == null && skills != null) ||
      (other.practiceByUse == null && practiceByUse != null) ||
      (other.speakingByUse == null && speakingByUse != null);

  /// Complete with no date: the app did not see it happen, so its date is to be
  /// replayed from history.
  bool get awaitsReplay => completed && firstCompletedAt == null;

  /// This entry dated [at], the moment a replay of the learner's history
  /// found it first complete. Still [completedBeforeTracking], which tells a
  /// reconstructed date from a seen one.
  CanDoProgress withReplayedDate(DateTime at) => _dated(
    firstCompletedAt: at.toUtc(),
    completedBeforeTracking: true,
    xpToCompleteAtFirstCompletion: xpToCompleteAtFirstCompletion,
  );

  CanDoProgress _dated({
    DateTime? firstCompletedAt,
    bool completedBeforeTracking = false,
    int? xpToCompleteAtFirstCompletion,
    int? bestXp,
    bool? completed,
  }) => CanDoProgress(
    xp: xp,
    breakdown: breakdown,
    bestXp: bestXp ?? this.bestXp,
    elsewhereXp: elsewhereXp,
    completed: completed ?? this.completed,
    firstCompletedAt: firstCompletedAt,
    completedBeforeTracking: completedBeforeTracking,
    xpToCompleteAtFirstCompletion: xpToCompleteAtFirstCompletion,
    skills: skills,
    practiceByUse: practiceByUse,
    speakingByUse: speakingByUse,
  );
}
