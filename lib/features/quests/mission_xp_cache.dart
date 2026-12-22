import 'dart:async';

import 'package:flutter/foundation.dart';

import 'package:async/async.dart';
import 'package:collection/collection.dart';
import 'package:matrix/matrix.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

import 'package:fluffychat/features/analytics/construct_use_type_enum.dart';
import 'package:fluffychat/features/analytics/constructs_model.dart';
import 'package:fluffychat/features/analytics/goal_record.dart';
import 'package:fluffychat/features/analytics_data/analytics_data_service.dart';
import 'package:fluffychat/features/languages/language_model.dart';
import 'package:fluffychat/features/quests/can_do_stars.dart';
import 'package:fluffychat/features/quests/can_do_totals.dart';
import 'package:fluffychat/features/quests/course_progress_room_extension.dart';
import 'package:fluffychat/features/quests/mission_room_xp.dart';
import 'package:fluffychat/features/quests/repo/can_do_merges_repo.dart';
import 'package:fluffychat/features/quests/repo/quest_repo.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/construct_analytics_details/learning_skills_enum.dart';
import 'package:fluffychat/utils/stream_extension.dart';
import 'package:fluffychat/widgets/matrix.dart';

/// The learner's XP in the current target language, split for the
/// next-Mission resolver (quests.instructions.md, "What fills a Mission"): a
/// construct use that names a room credits that room; a room-less use
/// (practice from the analytics page or a Mission's Practice) is kept by
/// word, and counts toward every Mission whose word list holds it — whether
/// or not the learner ever wrote it in a session (#9420).
///
/// One process-wide instance, refreshed from the local analytics database on
/// construct updates and language changes, rate-limited like the sync-tick
/// resolve. Consumers read the map synchronously and listen for changes; a
/// read before the first refresh lands sees an empty map and resolves every
/// Mission as unstarted, which is the same fail-soft the resolver already
/// has for a missing outline.
class MissionXpCache extends ChangeNotifier {
  MissionXpCache._() {
    // Every surface that reads the maps by Can-Do reads them again once the
    // merged ones are known.
    CanDoMergesRepo.merges.addListener(notifyListeners);
  }
  static final MissionXpCache instance = MissionXpCache._();

  Map<String, int> _creditedXpByRoom = const {};
  Map<String, int> _chatXpByRoom = const {};
  Map<String, int> _speakingXpByRoom = const {};
  Map<String, int> _practiceXpByRoom = const {};
  Map<String, int> _practiceXpByLemma = const {};
  Map<String, Map<LearningSkillsEnum, int>> _skillXpByRoom = const {};
  Map<String, Map<LearningSkillsEnum, int>> _skillXpByLemma = const {};
  Map<String, Map<ConstructUseTypeEnum, int>> _practiceXpByUseByRoom = const {};
  Map<String, Map<ConstructUseTypeEnum, int>> _practiceXpByUseByLemma =
      const {};
  Map<String, Map<ConstructUseTypeEnum, int>> _speakingXpByUseByRoom = const {};
  Map<String, int> _goalXpByRoom = const {};

  /// XP credited to each room: everything the learner earned there.
  Map<String, int> get creditedXpByRoom => _creditedXpByRoom;

  /// The chat part of [creditedXpByRoom]: XP from messages the learner wrote
  /// in the room ([ConstructUseTypeEnum.isChatUse]).
  Map<String, int> get chatXpByRoom => _chatXpByRoom;

  /// The speaking part of [creditedXpByRoom]: XP from the learner's voice
  /// messages and calls in the room ([LearningSkillsEnum.speaking] uses).
  Map<String, int> get speakingXpByRoom => _speakingXpByRoom;

  /// The practice part of [creditedXpByRoom]: every other use in the room
  /// (message practice and the like). With [chatXpByRoom] and
  /// [speakingXpByRoom] it sums to [creditedXpByRoom]. Each part is floored at
  /// zero per room ([MissionRoomXp.of]).
  Map<String, int> get practiceXpByRoom => _practiceXpByRoom;

  /// Room-less practice XP by lowercased lemma — what a Mission's word list
  /// is credited from ([practiceXpByLemmaOf]).
  Map<String, int> get practiceXpByLemma => _practiceXpByLemma;

  /// [creditedXpByRoom] split by the skill each use exercises
  /// ([ConstructUseTypeEnum.skillsEnumType]) — writing, speaking, listening,
  /// reading — for a Mission's detail page (#9559).
  Map<String, Map<LearningSkillsEnum, int>> get skillXpByRoom => _skillXpByRoom;

  /// [practiceXpByLemma] split the same way.
  Map<String, Map<LearningSkillsEnum, int>> get skillXpByLemma =>
      _skillXpByLemma;

  /// [practiceXpByRoom] split by use type, for the teacher dashboard's
  /// practice by exercise type (admin-dash#434).
  Map<String, Map<ConstructUseTypeEnum, int>> get practiceXpByUseByRoom =>
      _practiceXpByUseByRoom;

  /// [practiceXpByLemma] split by use type, the same way.
  Map<String, Map<ConstructUseTypeEnum, int>> get practiceXpByUseByLemma =>
      _practiceXpByUseByLemma;

  /// [speakingXpByRoom] split by use type, so the teacher dashboard can tell
  /// call speech from voice messages.
  Map<String, Map<ConstructUseTypeEnum, int>> get speakingXpByUseByRoom =>
      _speakingXpByUseByRoom;

  /// What the learner's goals paid in each room when they were met
  /// ([GoalRecord]). No part of [creditedXpByRoom].
  Map<String, int> get goalXpByRoom => _goalXpByRoom;

  /// The analytics room the learner's records are read from, with
  /// its full state loaded.
  Room? _recordRoom;

  /// The learner's best and stars on each Can-Do, from their records raised to
  /// [totals]. Read from room state on each call, so a record written since the
  /// last refresh counts at once.
  CanDoStars starsOver(CanDoTotals totals) => CanDoStars.current(
    stored: _recordRoom?.canDoStars,
    totals: totals,
    courseRecords: _recordRoom?.courseProgressRecords ?? const [],
  );

  bool _wired = false;

  /// The account analytics service the cache is wired to: the maps and the
  /// records are that account's.
  AnalyticsDataService? _wiredAnalytics;
  StreamSubscription? _sub;
  StreamSubscription? _languageSub;
  Future<void>? _inflight;
  bool _dirty = false;

  bool _loading = true;

  /// The current language's XP hasn't been read yet (#9559): from start-up,
  /// and again from the moment the learner switches language, until that
  /// language's first read lands. Progress surfaces shimmer meanwhile rather
  /// than show the empty or half-read maps as if they were final. Ordinary
  /// re-reads as XP lands don't set it, so nothing flickers during play.
  /// Only once wired: an unwired cache has no read coming to clear it.
  bool get loading => _loading && _wired;

  /// The language the maps were last read for.
  String? _readLanguage;

  /// The maps hold [language]'s XP, read in full, for the account now active.
  /// False before the first read, while a re-read for a new language is
  /// pending, for a cache that was never wired — whose empty maps would read
  /// as zero XP — and once another account is active, whose progress record
  /// the previous account's XP would otherwise be written to.
  bool hasReadFor(String language) =>
      _wired &&
      !_loading &&
      _readLanguage == language &&
      identical(
        MatrixState.pangeaController.matrixState.analyticsServiceIfExists,
        _wiredAnalytics,
      );

  void _setLoading(bool value) {
    if (_loading == value) return;
    _loading = value;
    // A notifier fired inside a build marks its listeners dirty mid-build;
    // the microtask runs once the build has unwound (as [_publish] does).
    scheduleMicrotask(notifyListeners);
  }

  /// Subscribe to the active account's analytics streams and take the first
  /// read. Idempotent; every consumer calls it, and the first one to run wires
  /// the cache. Once another account is active it drops the previous one's
  /// read ([clear]) and wires to the new one. A no-op before the Pangea
  /// controller or the account's analytics service exists (widget tests); the
  /// next consumer retries.
  void ensureWired() {
    if (!MatrixState.isPangeaControllerInitialized) return;
    final controller = MatrixState.pangeaController;
    // Never the trigger for analytics initialisation: the active-client
    // getter creates the service on a miss and its constructor starts init.
    final analytics = controller.matrixState.analyticsServiceIfExists;
    if (_wired) {
      if (identical(analytics, _wiredAnalytics)) return;
      clear();
    }
    if (analytics == null) return;
    _sub = StreamGroup.merge([
      analytics.updateDispatcher.constructUpdateStream.stream,
      controller.userController.languageStream.stream,
    ]).rateLimit(const Duration(seconds: 2)).listen((_) => refresh());
    // Unthrottled: the switch is loading the moment it happens, even though
    // the re-read itself waits on the rate limit above.
    // A read already in flight is for the old language: run once more after
    // it, so it can't clear the flag with the old language's maps.
    _languageSub = controller.userController.languageStream.stream.listen((_) {
      _setLoading(true);
      if (_inflight != null) _dirty = true;
    });
    // Marked wired only once the subscription holds, so a throw above leaves
    // the next caller to try again rather than a cache that never reads.
    _wiredAnalytics = analytics;
    _wired = true;
    refresh();
  }

  /// Drops the maps, the records and the subscriptions, which are the
  /// account's that is signing out or no longer active. The next
  /// [ensureWired] wires the cache to the account then active.
  void clear() {
    _sub?.cancel();
    _languageSub?.cancel();
    _sub = null;
    _languageSub = null;
    _wired = false;
    _wiredAnalytics = null;
    _readLanguage = null;
    _recordRoom = null;
    _loading = true;
    _dirty = false;
    _creditedXpByRoom = const {};
    _chatXpByRoom = const {};
    _speakingXpByRoom = const {};
    _practiceXpByRoom = const {};
    _practiceXpByLemma = const {};
    _skillXpByRoom = const {};
    _skillXpByLemma = const {};
    _practiceXpByUseByRoom = const {};
    _practiceXpByUseByLemma = const {};
    _speakingXpByUseByRoom = const {};
    _goalXpByRoom = const {};
    scheduleMicrotask(notifyListeners);
  }

  /// Whether the maps are read from [analytics]' store.
  bool isWiredTo(AnalyticsDataService analytics) =>
      _wired && identical(analytics, _wiredAnalytics);

  /// Re-read the learner's uses and regroup. A refresh asked for while one is
  /// in flight runs once more after it, so the last update is never lost, and
  /// the returned future completes with that later read.
  Future<void> refresh() {
    final inflight = _inflight;
    if (inflight != null) {
      _dirty = true;
      return inflight;
    }
    return _inflight = _runRefresh();
  }

  Future<void> _runRefresh() async {
    try {
      var settled = true;
      do {
        _dirty = false;
        settled = true;
        try {
          settled = await _refresh();
        } catch (e, s) {
          // The previous maps stand and the meters stop waiting; the failure
          // is reported rather than left to wedge the cache in flight.
          ErrorHandler.logError(
            e: e,
            s: s,
            data: {},
            level: SentryLevel.warning,
          );
        }
      } while (_dirty);
      if (settled) _setLoading(false);
    } finally {
      _inflight = null;
    }
  }

  /// Re-read and publish. True when the maps now reflect the current
  /// language, or when nothing more is coming (no language, analytics that
  /// failed to start, a failed read) — either way the surfaces stop
  /// shimmering; false while analytics is still starting or loading a newly
  /// switched language, whose construct update calls [refresh] again.
  Future<bool> _refresh() async {
    final controller = MatrixState.pangeaController;
    final l2 = controller.userController.userL2;
    final language = l2?.langCodeShort;
    if (l2 == null || language == null) {
      _readLanguage = null;
      _recordRoom = null;
      _publish(
        const {},
        const {},
        const {},
        const {},
        const {},
        const {},
        const {},
        const {},
        const {},
      );
      return true;
    }
    final analytics = controller.matrixState.analyticsServiceIfExists;
    // Another account is active: its read is the next [ensureWired]'s.
    if (!identical(analytics, _wiredAnalytics)) return false;
    // silent-ok: analytics that failed to start reports itself; the meters
    // fall back to what they hold rather than shimmering forever.
    if (analytics != null && analytics.hasInitError) {
      // Only a read of this language is worth holding: another language's
      // maps would credit its rooms and words here, and the course progress
      // record would file them as this language's (#9678).
      if (_readLanguage != language) {
        _readLanguage = null;
        _recordRoom = null;
        _publish(
          const {},
          const {},
          const {},
          const {},
          const {},
          const {},
          const {},
          const {},
          const {},
        );
      }
      return true;
    }
    // A read before init completes would start it from here; init's own
    // first construct update calls [refresh] once it is done.
    if (analytics == null || !analytics.initCompleter.isCompleted) {
      return false;
    }
    // A language switch reaches here before the store re-initialises: the
    // completed init is the old language's, and the store holds none of this
    // one's uses yet, so a read now would publish no XP as its full read. The
    // re-init's construct update calls [refresh] again (#9678).
    if (analytics.initializedLanguage != language) return false;
    unawaited(CanDoMergesRepo.read());
    final List<OneConstructUse> uses;
    final List<GoalRecord> goalRecords;
    try {
      uses = await analytics.getUses(language);
      goalRecords = await analytics.getGoalRecords(language);
    } catch (e, s) {
      // The previous maps stand; a failed read must not blank every Mission
      // meter, but it must be seen (error-handling.instructions.md).
      ErrorHandler.logError(
        e: e,
        s: s,
        data: {'language': language},
        level: SentryLevel.warning,
      );
      return true;
    }
    // Read with the XP, so the surfaces that wait for the XP also wait for the
    // records.
    final recordRoom = await _loadedRecordRoom(analytics, l2);
    // The learner switched language while this read ran: its maps are the
    // old language's. Read again rather than publish them.
    if (controller.userController.userL2?.langCodeShort != language) {
      _dirty = true;
      return false;
    }
    // The account changed while this read ran: it is the previous account's.
    if (!identical(analytics, _wiredAnalytics)) return false;
    _readLanguage = language;
    _recordRoom = recordRoom;
    _publishUses(uses, goalRecords);
    return true;
  }

  /// Publishes the maps read from [uses], the learner's cap-filtered uses in
  /// the current language, and [goalRecords], theirs in it.
  void _publishUses(List<OneConstructUse> uses, List<GoalRecord> goalRecords) {
    final byRoom = MissionRoomXp.of(uses);
    final byLemma = practiceXpByLemmaOf(uses);
    final skillByLemma = <String, Map<LearningSkillsEnum, int>>{};
    final practiceByUseByLemma = <String, Map<ConstructUseTypeEnum, int>>{};
    for (final use in uses) {
      if (use.xp == 0 || use.metadata.roomId != null) continue;
      final lemma = QuestObjectiveGroup.lemmaKey(use.lemma);
      // A word that credits nothing has no skills to show either, so the
      // detail page's tiles still sum to its Practice share.
      if (byLemma.containsKey(lemma)) {
        MissionRoomXp.addSkill(skillByLemma, lemma, use);
        MissionRoomXp.addUse(practiceByUseByLemma, lemma, use);
      }
    }
    _publish(
      byRoom.chat,
      byRoom.speaking,
      byRoom.practice,
      byLemma,
      byRoom.skills,
      skillByLemma,
      byRoom.practiceByUse,
      practiceByUseByLemma,
      byRoom.speakingByUse,
      goalXpByRoom: {
        for (final MapEntry(:key, :value)
            in goalRecords.groupListsBy((record) => record.chatId!).entries)
          key: GoalRecord.xpOf(value),
      },
    );
  }

  /// [l2]'s analytics room with its full state loaded, since the progress
  /// records don't load with the room at startup; null when the learner has
  /// none yet. A failed load is reported and leaves the records unread, so
  /// completion falls back to XP alone.
  static Future<Room?> _loadedRecordRoom(
    AnalyticsDataService analytics,
    LanguageModel l2,
  ) async {
    final room = analytics.getAnalyticsRoomLocal(l2);
    if (room == null || !room.partial) return room;
    try {
      await room.postLoad();
    } catch (e, s) {
      ErrorHandler.logError(
        e: e,
        s: s,
        data: {'analyticsRoomId': room.id},
        level: SentryLevel.warning,
      );
    }
    return room;
  }

  /// [uses]' room-less XP by lowercased lemma, keeping only words that net
  /// above zero: wrong picks cost XP, and a word that nets nothing or less
  /// credits a Mission nothing rather than taking XP off it (#9607). [uses]
  /// are cap-filtered, as `AnalyticsDataService.getUses` returns them.
  static Map<String, int> practiceXpByLemmaOf(Iterable<OneConstructUse> uses) {
    final byLemma = <String, int>{};
    for (final use in uses) {
      if (use.metadata.roomId != null) continue;
      final lemma = QuestObjectiveGroup.lemmaKey(use.lemma);
      byLemma[lemma] = (byLemma[lemma] ?? 0) + use.xp;
    }
    return byLemma..removeWhere((_, xp) => xp <= 0);
  }

  void _publish(
    Map<String, int> chat,
    Map<String, int> speaking,
    Map<String, int> practice,
    Map<String, int> byLemma,
    Map<String, Map<LearningSkillsEnum, int>> skillByRoom,
    Map<String, Map<LearningSkillsEnum, int>> skillByLemma,
    Map<String, Map<ConstructUseTypeEnum, int>> practiceByUseByRoom,
    Map<String, Map<ConstructUseTypeEnum, int>> practiceByUseByLemma,
    Map<String, Map<ConstructUseTypeEnum, int>> speakingByUseByRoom, {
    Map<String, int> goalXpByRoom = const {},
  }) {
    final credited = MissionRoomXp.sumOf([chat, speaking, practice]);
    if (mapEquals(chat, _chatXpByRoom) &&
        mapEquals(speaking, _speakingXpByRoom) &&
        mapEquals(practice, _practiceXpByRoom) &&
        mapEquals(byLemma, _practiceXpByLemma) &&
        const DeepCollectionEquality().equals(skillByRoom, _skillXpByRoom) &&
        const DeepCollectionEquality().equals(skillByLemma, _skillXpByLemma) &&
        const DeepCollectionEquality().equals(
          practiceByUseByRoom,
          _practiceXpByUseByRoom,
        ) &&
        const DeepCollectionEquality().equals(
          practiceByUseByLemma,
          _practiceXpByUseByLemma,
        ) &&
        const DeepCollectionEquality().equals(
          speakingByUseByRoom,
          _speakingXpByUseByRoom,
        ) &&
        mapEquals(goalXpByRoom, _goalXpByRoom)) {
      return;
    }
    _creditedXpByRoom = credited;
    _chatXpByRoom = chat;
    _speakingXpByRoom = speaking;
    _practiceXpByRoom = practice;
    _practiceXpByLemma = byLemma;
    _skillXpByRoom = skillByRoom;
    _skillXpByLemma = skillByLemma;
    _practiceXpByUseByRoom = practiceByUseByRoom;
    _practiceXpByUseByLemma = practiceByUseByLemma;
    _speakingXpByUseByRoom = speakingByUseByRoom;
    _goalXpByRoom = goalXpByRoom;
    // A loader wires this cache from its constructor, which a context bar
    // runs inside a build; notifying there would mark its builders dirty
    // mid-build. The microtask runs once the build has unwound.
    scheduleMicrotask(notifyListeners);
  }

  /// Test seam: set the inputs directly, bypassing the analytics read.
  @visibleForTesting
  void seed({
    Map<String, int> xpByRoom = const {},
    Map<String, int> practiceXpByLemma = const {},
    Map<String, Map<LearningSkillsEnum, int>> skillXpByRoom = const {},
    Map<String, Map<ConstructUseTypeEnum, int>> practiceXpByUseByRoom =
        const {},
    Map<String, Map<ConstructUseTypeEnum, int>> practiceXpByUseByLemma =
        const {},
    Map<String, Map<ConstructUseTypeEnum, int>> speakingXpByUseByRoom =
        const {},
  }) {
    // Seeded maps are the whole read: nothing is loading.
    _loading = false;
    _publish(
      xpByRoom,
      const {},
      const {},
      practiceXpByLemma,
      skillXpByRoom,
      const {},
      practiceXpByUseByRoom,
      practiceXpByUseByLemma,
      speakingXpByUseByRoom,
    );
  }

  /// Test seam: publish the maps a read of [uses] and [goalRecords] would,
  /// bypassing the analytics read.
  @visibleForTesting
  void seedUses(
    List<OneConstructUse> uses, [
    List<GoalRecord> goalRecords = const [],
  ]) {
    _loading = false;
    _publishUses(uses, goalRecords);
  }

  @override
  void dispose() {
    _sub?.cancel();
    _languageSub?.cancel();
    super.dispose();
  }
}
