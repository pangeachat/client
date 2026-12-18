import 'package:fluffychat/features/analytics/construct_use_type_enum.dart';
import 'package:fluffychat/features/analytics/constructs_model.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/construct_analytics_details/learning_skills_enum.dart';

/// The learner's in-room XP by room, one map per part of a session — chat,
/// speaking and practice — plus the skills of the parts that count. Read by
/// the Mission XP cache (quests.instructions.md, "What fills a Mission").
class MissionRoomXp {
  final Map<String, int> chat = {};
  final Map<String, int> speaking = {};
  final Map<String, int> practice = {};
  final Map<String, Map<LearningSkillsEnum, int>> skills = {};

  /// Each room's [practice] split by use type, wrong answers included, so a
  /// room's figures add up to its [practice] (admin-dash#434). A room whose
  /// practice nets to zero or less has none.
  final Map<String, Map<ConstructUseTypeEnum, int>> practiceByUse = {};

  /// Each room's [speaking] split by use type (voice messages, call speech),
  /// the same way, so a room's figures add up to its [speaking]
  /// and the teacher dashboard can tell calls from voice messages.
  final Map<String, Map<ConstructUseTypeEnum, int>> speakingByUse = {};

  /// [uses]' in-room XP, each part kept only where it nets above zero in a
  /// room: wrong answers in one part never take XP earned in another, and no
  /// Mission shows a negative share. Only the parts that count keep their
  /// skills, so a Mission's skill tiles still sum to its split. [uses] are
  /// cap-filtered, as `AnalyticsDataService.getUses` returns them.
  MissionRoomXp.of(Iterable<OneConstructUse> uses) {
    final inRoom = [
      for (final use in uses)
        if (use.xp != 0 && use.metadata.roomId != null) use,
    ];
    for (final use in inRoom) {
      final part = partOf(use);
      final roomId = use.metadata.roomId!;
      part[roomId] = (part[roomId] ?? 0) + use.xp;
    }
    for (final part in [chat, speaking, practice]) {
      part.removeWhere((_, xp) => xp <= 0);
    }
    for (final use in inRoom) {
      final roomId = use.metadata.roomId!;
      final part = partOf(use);
      if (!part.containsKey(roomId)) continue;
      addSkill(skills, roomId, use);
      if (identical(part, practice)) addUse(practiceByUse, roomId, use);
      if (identical(part, speaking)) addUse(speakingByUse, roomId, use);
    }
  }

  /// Each room's XP across its parts.
  Map<String, int> get credited => sumOf([chat, speaking, practice]);

  /// [parts] added up per room.
  static Map<String, int> sumOf(List<Map<String, int>> parts) {
    final sum = <String, int>{};
    for (final part in parts) {
      part.forEach((room, xp) => sum[room] = (sum[room] ?? 0) + xp);
    }
    return sum;
  }

  /// The part [use] counts toward. Everything a practice session recorded is
  /// practice, words it heard read aloud included: only those uses carry a
  /// session id (#10060).
  Map<String, int> partOf(OneConstructUse use) => use.metadata.sessionId != null
      ? practice
      : use.useType.isChatUse
      ? chat
      : use.useType.skillsEnumType == LearningSkillsEnum.speaking
      ? speaking
      : practice;

  /// Adds [use]'s XP to its skill under [key] in [into].
  static void addSkill(
    Map<String, Map<LearningSkillsEnum, int>> into,
    String key,
    OneConstructUse use,
  ) {
    final skills = into[key] ??= {};
    final skill = use.useType.skillsEnumType;
    skills[skill] = (skills[skill] ?? 0) + use.xp;
  }

  /// Adds [use]'s XP to its use type under [key] in [into].
  static void addUse(
    Map<String, Map<ConstructUseTypeEnum, int>> into,
    String key,
    OneConstructUse use,
  ) {
    final byUse = into[key] ??= {};
    byUse[use.useType] = (byUse[use.useType] ?? 0) + use.xp;
  }
}
