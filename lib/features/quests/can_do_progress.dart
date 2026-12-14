import 'package:fluffychat/features/analytics/construct_use_type_enum.dart';
import 'package:fluffychat/features/quests/quest_progression_resolver.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/construct_analytics_details/learning_skills_enum.dart';

/// One Mission's entry in a course's progress record (client#9643): its XP as
/// the Mission's ring shows it, that XP's parts as its split shows them, and
/// whether it shows as complete. The JSON names are the teacher dashboard's,
/// which calls Missions Can-Dos.
class CanDoProgress {
  final int xp;
  final MissionXpBreakdown breakdown;
  final bool completed;

  /// When the app first saw this Mission complete. Never cleared or moved
  /// once set, even when its XP falls or the threshold rises.
  final DateTime? firstCompletedAt;

  /// Already complete the first time it was written, so the app never saw it
  /// complete: [firstCompletedAt] is null until it is replayed from history
  /// ([withReplayedDate]), and reconstructed rather than seen once it is set.
  final bool completedBeforeTracking;

  /// The course's threshold when the app first saw this Mission complete, set
  /// with [firstCompletedAt] and never changed after, so the Mission's meter
  /// can keep counting against it (quests.instructions.md, "A completed
  /// Mission stays complete"). Null for a date replayed from history, or one
  /// stored before the record carried it.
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

  const CanDoProgress({
    required this.xp,
    required this.breakdown,
    required this.completed,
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
    _completedKey: completed,
    _firstCompletedAtKey: firstCompletedAt?.toUtc().toIso8601String(),
    if (completedBeforeTracking) _completedBeforeTrackingKey: true,
    if (xpToCompleteAtFirstCompletion != null)
      _xpToCompleteAtFirstCompletionKey: xpToCompleteAtFirstCompletion,
    if (skills != null) _skillsKey: skills,
    if (practiceByUse != null) _practiceByUseKey: practiceByUse,
    if (speakingByUse != null) _speakingByUseKey: speakingByUse,
  };

  /// This entry with its completion date carried over from [before], the
  /// entry stored last time. A stored date is kept, with the threshold stored
  /// beside it. A Mission is dated [now], at [xpToComplete], only when it
  /// changes from not complete to complete; one already complete the first
  /// time it is written gets no date, because its real date is unknown and a
  /// guessed one could never be corrected.
  CanDoProgress datedAfter(
    CanDoProgress? before,
    DateTime now,
    int xpToComplete,
  ) {
    final storedDate = before?.firstCompletedAt;
    if (storedDate != null) {
      return _dated(
        firstCompletedAt: storedDate,
        completedBeforeTracking: before!.completedBeforeTracking,
        xpToCompleteAtFirstCompletion: before.xpToCompleteAtFirstCompletion,
      );
    }
    if (before?.completedBeforeTracking ?? false) {
      return _dated(completedBeforeTracking: true);
    }
    if (!completed) return _dated();
    return before == null
        ? _dated(completedBeforeTracking: true)
        : _dated(
            firstCompletedAt: now,
            xpToCompleteAtFirstCompletion: xpToComplete,
          );
  }

  /// This entry with [other]'s completion date, when [other] has one, or its
  /// before-tracking mark when neither has a date: [other]'s date wins over
  /// this entry's. Used to keep a date another copy of the app stored
  /// (client#9985).
  CanDoProgress withDateOf(CanDoProgress? other) {
    if (other == null) return this;
    final otherDate = other.firstCompletedAt;
    if (otherDate != null) {
      return _dated(
        firstCompletedAt: otherDate,
        completedBeforeTracking: other.completedBeforeTracking,
        xpToCompleteAtFirstCompletion: other.xpToCompleteAtFirstCompletion,
        completed: true,
      );
    }
    if (firstCompletedAt == null &&
        !completedBeforeTracking &&
        other.completedBeforeTracking) {
      return _dated(completedBeforeTracking: true);
    }
    return this;
  }

  /// Whether this entry carries a figure [other] lacks because an older
  /// version wrote it: such an entry is written even at the same XP, or the
  /// field would stay missing until the XP rose.
  bool fillsFieldsOf(CanDoProgress other) =>
      (other.skills == null && skills != null) ||
      (other.practiceByUse == null && practiceByUse != null) ||
      (other.speakingByUse == null && speakingByUse != null);

  /// Complete, but completed before tracking with no date yet: its date is
  /// to be replayed from history.
  bool get awaitsReplay =>
      completed && completedBeforeTracking && firstCompletedAt == null;

  /// This entry dated [at], the moment a replay of the learner's history
  /// found it first complete. Still [completedBeforeTracking], which tells a
  /// reconstructed date from a seen one.
  CanDoProgress withReplayedDate(DateTime at) =>
      _dated(firstCompletedAt: at.toUtc(), completedBeforeTracking: true);

  CanDoProgress _dated({
    DateTime? firstCompletedAt,
    bool completedBeforeTracking = false,
    int? xpToCompleteAtFirstCompletion,
    bool? completed,
  }) => CanDoProgress(
    xp: xp,
    breakdown: breakdown,
    completed: completed ?? this.completed,
    firstCompletedAt: firstCompletedAt,
    completedBeforeTracking: completedBeforeTracking,
    xpToCompleteAtFirstCompletion: xpToCompleteAtFirstCompletion,
    skills: skills,
    practiceByUse: practiceByUse,
    speakingByUse: speakingByUse,
  );
}
