import 'package:fluffychat/features/quests/can_do_merges.dart';
import 'package:fluffychat/features/quests/lo_progression.dart';
import 'package:fluffychat/features/quests/quest_progression_resolver.dart';
import 'package:fluffychat/features/quests/session_xp.dart';

/// The learner's one XP total on each Can-Do, whichever course it is seen in
/// (#10087). The single home of what counts toward a Can-Do: the shared
/// resolver, the split and skills, the course progress record and its replayed
/// dates all read the sessions and words assigned here, so they agree.
///
/// A session counts toward the one Can-Do it saved when it started, wherever
/// it was played, and toward none when it saved none. An older session that
/// saved nothing counts toward each Can-Do any of [courses] credits its
/// activity to, once per Can-Do however many courses do. Practice outside
/// sessions counts by the Can-Do's words in all of [courses] together.
///
/// A Can-Do merged into another ([merges]) is that one: either id reads the
/// one total. Pure.
class CanDoTotals {
  /// The learner's joined courses in the language the XP is of: the courses
  /// whose lists credit older sessions and name each Can-Do's words.
  final List<CourseLoOutline> courses;

  final CanDoMerges merges;

  final Map<String, List<SessionXp>> _sessions;
  final Map<String, Set<String>> _words;
  final Map<String, int> _chatXpByRoom;
  final Map<String, int> _speakingXpByRoom;
  final Map<String, int> _practiceXpByRoom;
  final Map<String, int> _practiceXpByLemma;

  const CanDoTotals._(
    this.courses,
    this.merges,
    this._sessions,
    this._words,
    this._chatXpByRoom,
    this._speakingXpByRoom,
    this._practiceXpByRoom,
    this._practiceXpByLemma,
  );

  static const CanDoTotals none = CanDoTotals._(
    [],
    CanDoMerges.none,
    {},
    {},
    {},
    {},
    {},
    {},
  );

  /// [sessions] as `Client.sessionXpOf` lists the learner's counted ones, and
  /// the XP maps as `MissionXpCache` holds them.
  factory CanDoTotals.of({
    required Iterable<SessionXp> sessions,
    required Iterable<CourseLoOutline> courses,
    CanDoMerges merges = CanDoMerges.none,
    Map<String, int> chatXpByRoom = const {},
    Map<String, int> speakingXpByRoom = const {},
    Map<String, int> practiceXpByRoom = const {},
    Map<String, int> practiceXpByLemma = const {},
  }) {
    final joined = courses.toList();
    final creditedByActivity = <String, Set<String>>{};
    Set<String> creditedBy(String activityId) =>
        creditedByActivity[activityId] ??= {
          for (final course in joined)
            ...course.missionsCrediting(activityId).map(merges.currentOf),
        };

    final sessionsByCanDo = <String, List<SessionXp>>{};
    for (final session in sessions) {
      final canDoIds = session.hasSavedCanDo
          ? {if (session.savedCanDoId case final id?) merges.currentOf(id)}
          : creditedBy(session.activityId);
      for (final id in canDoIds) {
        (sessionsByCanDo[id] ??= []).add(session);
      }
    }
    final words = <String, Set<String>>{};
    for (final course in joined) {
      for (final entry in course.lemmasByLo.entries) {
        (words[merges.currentOf(entry.key)] ??= {}).addAll(entry.value);
      }
    }
    return CanDoTotals._(
      joined,
      merges,
      sessionsByCanDo,
      words,
      chatXpByRoom,
      speakingXpByRoom,
      practiceXpByRoom,
      practiceXpByLemma,
    );
  }

  /// Every Can-Do that can have XP: one with a session or with words. A
  /// merged one is listed by its new id.
  Set<String> get canDoIds => {..._sessions.keys, ..._words.keys};

  /// The sessions that count toward [canDoId], each once.
  List<SessionXp> sessionsOf(String canDoId) =>
      _sessions[merges.currentOf(canDoId)] ?? const [];

  /// The words whose practice outside a session counts toward [canDoId].
  Set<String> wordsOf(String canDoId) =>
      _words[merges.currentOf(canDoId)] ?? const {};

  /// The learner's one total on [canDoId], by source.
  MissionXpBreakdown xpOf(String canDoId) {
    var sum = MissionXpBreakdown(
      practice: MissionXpBreakdown.practiceFor(
        wordsOf(canDoId),
        _practiceXpByLemma,
      ),
    );
    for (final session in sessionsOf(canDoId)) {
      sum = sum + _sessionXp(session);
    }
    return sum;
  }

  MissionXpBreakdown _sessionXp(SessionXp session) => MissionXpBreakdown(
    chat: _chatXpByRoom[session.roomId] ?? 0,
    speaking: _speakingXpByRoom[session.roomId] ?? 0,
    goals: session.goalXp,
    practice: _practiceXpByRoom[session.roomId] ?? 0,
  );

  /// [canDoId]'s XP split another way, by skill or by kind of use: [byRoom]
  /// over its sessions and [byLemma] over its words, the maps
  /// `MissionXpCache` keeps beside the ones [xpOf] reads.
  Map<K, int> splitOf<K>(
    String canDoId, {
    required Map<String, Map<K, int>> byRoom,
    Map<String, Map<K, int>> byLemma = const {},
  }) {
    final split = <K, int>{};
    void add(Map<K, int>? part) =>
        part?.forEach((key, xp) => split[key] = (split[key] ?? 0) + xp);
    for (final session in sessionsOf(canDoId)) {
      add(byRoom[session.roomId]);
    }
    for (final word in wordsOf(canDoId)) {
      add(byLemma[word]);
    }
    return split;
  }

  /// The part of [canDoId]'s message and goal XP that [course]'s own room list
  /// does not explain, for its teacher's dashboard: from sessions that are not
  /// in the course's space ([courseRoomIds]), and older ones whose activity
  /// the course itself does not count toward the Can-Do. Practice is never
  /// part of it.
  int elsewhereXpOf(
    String canDoId, {
    required CourseLoOutline course,
    required Set<String> courseRoomIds,
  }) {
    final current = merges.currentOf(canDoId);
    var xp = 0;
    for (final session in sessionsOf(canDoId)) {
      final fromCourse =
          courseRoomIds.contains(session.roomId) &&
          (session.hasSavedCanDo ||
              course
                  .missionsCrediting(session.activityId)
                  .any((id) => merges.currentOf(id) == current));
      if (!fromCourse) xp += _sessionXp(session).conversation;
    }
    return xp;
  }
}
