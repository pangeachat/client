import 'package:fluffychat/features/activity_sessions/play_level.dart';
import 'package:fluffychat/features/analytics/construct_type_enum.dart';
import 'package:fluffychat/features/analytics/construct_use_type_enum.dart';
import 'package:fluffychat/features/analytics/constructs_model.dart';
import 'package:fluffychat/features/analytics/xp_values.dart';

/// A goal the learner met in an activity session and what it paid, kept with
/// their uses in their `pangea.construct` events (client#10088).
///
/// It is a use only so that it is stored and uploaded like one. It is of no
/// word: it counts toward the learner's XP and level, with no cap, and toward
/// no figure about words, grammar, skills, messages or practice. Its
/// `constructType: "g"` makes an app that does not know it skip it, as with an
/// audio row (`DosageAudioEntry`), and its empty [lemma] here hides it from
/// every reader of words.
class GoalRecord extends OneConstructUse {
  /// Its `useType`, which no [ConstructUseTypeEnum] stands for: it is not a
  /// way of using a word.
  static const String recordType = 'goal';

  /// The goal, by the id its award names.
  final String goalId;
  final String? activityId;
  final String? versionId;
  final PlayLevel? playLevel;

  /// The Can-Do its session saved.
  final String? canDoId;

  GoalRecord({
    required String roomId,
    required this.goalId,
    required DateTime seenAt,
    required super.xp,
    this.activityId,
    this.versionId,
    this.playLevel,
    this.canDoId,
  }) : super(
         useType: ConstructUseTypeEnum.nan,
         lemma: '',
         constructType: ConstructTypeEnum.vocab,
         category: recordType,
         form: null,
         id: '$recordType:$roomId:$goalId',
         metadata: ConstructUseMetaData(
           roomId: roomId,
           timeStamp: seenAt.toUtc(),
         ),
       );

  static bool isRecord(Map<dynamic, dynamic> json) =>
      json['useType'] == recordType;

  /// Throws on a row that is not a whole record, as [OneConstructUse.fromJson]
  /// does. The server counts the same range of XP.
  factory GoalRecord.fromJson(Map<String, dynamic> json) {
    final xp = json['xp'];
    if (xp is! int || xp < 1 || xp > goalXpAt(PlayLevel.hard)) {
      throw FormatException('Goal record with no goal XP', xp);
    }
    return GoalRecord(
      roomId: json['chatId'],
      goalId: json['lemma'],
      seenAt: DateTime.parse(json['timeStamp']),
      xp: xp,
      activityId: json['activityId'],
      versionId: json['versionId'],
      playLevel: json['playLevel'] == null
          ? null
          : PlayLevel.fromValue(json['playLevel']),
      canDoId: json['canDoId'],
    );
  }

  @override
  Map<String, dynamic> toJson() => {
    'useType': recordType,
    'constructType': 'g',
    'id': id,
    'lemma': goalId,
    'categories': recordType,
    'chatId': metadata.roomId,
    'timeStamp': metadata.timeStamp.toIso8601String(),
    'xp': xp,
    'activityId': ?activityId,
    'versionId': ?versionId,
    'playLevel': ?playLevel?.value,
    'canDoId': ?canDoId,
  };

  /// [records] with each id once: written twice, as by two devices, the first
  /// one counts.
  static List<GoalRecord> eachOnce(Iterable<GoalRecord> records) {
    final byId = <String?, GoalRecord>{};
    for (final record in records) {
      final held = byId[record.id];
      if (held == null || record.timeStamp.isBefore(held.timeStamp)) {
        byId[record.id] = record;
      }
    }
    return byId.values.toList();
  }

  /// What [records] paid together, each id once.
  static int xpOf(Iterable<GoalRecord> records) =>
      eachOnce(records).fold(0, (sum, record) => sum + record.xp);
}
