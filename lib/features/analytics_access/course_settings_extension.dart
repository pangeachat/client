import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/analytics_access/course_settings_model.dart';
import 'package:fluffychat/features/bot/utils/bot_name.dart';
import 'package:fluffychat/pangea/extensions/pangea_room_extension.dart';
import 'package:fluffychat/pangea/spaces/space_constants.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';

extension CourseSettingsExtension on Room {
  bool get requireAnalyticsAccess => _courseSettings.requireAnalyticsAccess;

  /// Whether the signed-in member shares their analytics with this course's
  /// teachers by being in it: it requires that, and they are not one of those
  /// teachers themselves.
  bool get requiresMyAnalytics => requireAnalyticsAccess && !isRoomAdmin;

  /// This course's teachers by power level, which is always in local state,
  /// unlike the member list: everyone at admin level but the bot and the
  /// signed-in member.
  Set<String> get teacherIds {
    final users = getState(
      EventTypes.RoomPowerLevels,
    )?.content.tryGetMap<String, Object?>('users');
    return {
      for (final entry in users?.entries ?? <MapEntry<String, Object?>>[])
        if (entry.value is int &&
            (entry.value as int) >= SpaceConstants.powerLevelOfAdmin &&
            entry.key != BotName.byEnvironment &&
            entry.key != client.userID)
          entry.key,
    };
  }

  CourseSettingsModel get _courseSettings {
    final event = getState(PangeaEventTypes.courseSettings);
    if (event != null) {
      return CourseSettingsModel.fromJson(event.content);
    }
    return CourseSettingsModel();
  }

  Future<void> setRequireAnalyticsAccess(bool value) async {
    final current = _courseSettings;
    if (current.requireAnalyticsAccess == value) return;
    await _setCourseSettings(current.copyWith(requireAnalyticsAccess: value));
  }

  Future<void> toggleRequireAnalyticsAccess() async {
    final current = _courseSettings;
    await _setCourseSettings(
      current.copyWith(requireAnalyticsAccess: !current.requireAnalyticsAccess),
    );
  }

  Future<void> _setCourseSettings(CourseSettingsModel model) async {
    if (model == _courseSettings) return;
    final syncFuture = client.waitForRoomInSync(id);
    await client.setRoomStateWithKey(
      id,
      PangeaEventTypes.courseSettings,
      '',
      // Keys the model doesn't know, such as a central course's `central`
      // mark, belong to others; write them back unchanged (#9589).
      {
        ...?getState(PangeaEventTypes.courseSettings)?.content,
        ...model.toJson(),
      },
    );
    await syncFuture;
  }
}
