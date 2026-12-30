import 'package:fluffychat/features/analytics/construct_type_enum.dart';
import 'package:fluffychat/features/navigation/room_id_url.dart';
import 'package:fluffychat/features/navigation/token_params/token_param.dart';

/// The practice panel's param: `practice:vocab` for the learner's usual
/// weak-word session, `practice:vocab/<missionId>` for one scoped to a
/// Mission's target vocabulary (#9438), or `practice:vocab/room/<roomId>` for
/// one scoped to a finished activity session's words (#10060). The scope rides the URL, as every
/// open panel's state does (routing.instructions.md), so a scoped session
/// survives a panel swap and a link to it opens the same scoped practice.
class AnalyticsPracticeTokenParam extends TokenParam {
  final ConstructTypeEnum constructType;
  final String? missionId;
  final String? activityRoomId;

  const AnalyticsPracticeTokenParam({
    required this.constructType,
    this.missionId,
    this.activityRoomId,
  }) : assert(missionId == null || activityRoomId == null);

  /// Marks the scope as an activity session's room. A Mission id holds no `/`,
  /// so it never reads as one.
  static const String _roomScope = 'room/';

  @override
  String build() {
    final activityRoomId = this.activityRoomId;
    final scope = activityRoomId == null
        ? missionId
        : '$_roomScope${shortRoomId(activityRoomId)}';
    final section = constructType.canonicalTokenParam;
    return scope == null ? section : '$section/$scope';
  }

  factory AnalyticsPracticeTokenParam.parse(String param) {
    final parts = param.split('/');
    final scope = parts.length > 1 ? parts.sublist(1).join('/') : '';
    final constructType = ConstructTypeEnum.fromTokenParam(parts.first);
    if (scope.startsWith(_roomScope)) {
      final roomId = scope.substring(_roomScope.length);
      return AnalyticsPracticeTokenParam(
        constructType: constructType,
        activityRoomId: roomId.isEmpty ? null : fullRoomId(roomId),
      );
    }
    return AnalyticsPracticeTokenParam(
      constructType: constructType,
      missionId: scope.isEmpty ? null : scope,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is AnalyticsPracticeTokenParam &&
      other.constructType == constructType &&
      other.missionId == missionId &&
      other.activityRoomId == activityRoomId;

  @override
  int get hashCode => Object.hash(constructType, missionId, activityRoomId);
}
