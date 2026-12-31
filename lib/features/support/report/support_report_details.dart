import 'package:flutter/foundation.dart';

import 'package:go_router/go_router.dart';
import 'package:matrix/matrix.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

import 'package:fluffychat/features/activity_sessions/activity_room_extension.dart';
import 'package:fluffychat/features/navigation/panel_token.dart';
import 'package:fluffychat/features/navigation/room_id_url.dart';
import 'package:fluffychat/features/navigation/route_facts.dart';
import 'package:fluffychat/features/navigation/screen_names.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';

/// Where the user was when they started a report. It holds no message text
/// and no other person's name (report-an-issue.instructions.md).
class SupportReportDetails {
  final String screen;
  final String appVersion;
  final String build;
  final String platform;
  final String? l1;
  final String? l2;
  final String? roomId;
  final String? activityId;
  final String? sentryEventId;

  const SupportReportDetails({
    required this.screen,
    required this.appVersion,
    required this.build,
    required this.platform,
    this.l1,
    this.l2,
    this.roomId,
    this.activityId,
    this.sentryEventId,
  });

  static const String _unknown = 'unknown';
  static const String _web = 'web';

  /// Everything but the app version is read before the first await, so the
  /// details describe the screen the report started on.
  static Future<SupportReportDetails> gather({
    required GoRouter router,
    required Client client,
    required String? l1,
    required String? l2,
  }) async {
    final screen = screenNameOf(router);
    final open = openIn(router.routeInformationProvider.value.uri, client);
    final lastError = Sentry.lastEventId;
    final package = await _packageInfo();
    return SupportReportDetails(
      screen: screen,
      appVersion: package?.version ?? _unknown,
      build: package?.buildNumber ?? _unknown,
      platform: kIsWeb ? _web : defaultTargetPlatform.name.toLowerCase(),
      l1: l1,
      l2: l2,
      roomId: open.roomId,
      activityId: open.activityId,
      sentryEventId: lastError == const SentryId.empty()
          ? null
          : lastError.toString(),
    );
  }

  /// The name product analytics gives the screen. Pages outside the workspace
  /// are named by their route, never by the address, which can hold an id.
  @visibleForTesting
  static String screenNameOf(GoRouter router) {
    final uri = router.routeInformationProvider.value.uri;
    if (uri.path == '/') return ScreenNames.forWorkspace(uri);
    return router.routerDelegate.currentConfiguration.fullPath;
  }

  /// The chat and the activity open in the workspace at [uri].
  @visibleForTesting
  static ({String? roomId, String? activityId}) openIn(Uri uri, Client client) {
    final panels = parseOpenPanels(uri);
    String? roomId;
    String? activityId;
    for (final token in [...panels.left, ...panels.right]) {
      switch (token) {
        case RoomPanelToken(:final param) ||
            SessionPanelToken(:final param) ||
            ArchivedRoomPanelToken(:final param):
          roomId ??= param == null ? null : fullRoomId(param.id);
        case ActivityPanelToken(:final param):
          activityId ??= param?.activityId;
          roomId ??= param?.roomId;
        default:
          break;
      }
    }
    return (
      roomId: roomId,
      activityId:
          activityId ??
          (roomId == null ? null : client.getRoomById(roomId)?.activityId),
    );
  }

  static Future<PackageInfo?> _packageInfo() async {
    try {
      return await PackageInfo.fromPlatform();
    } catch (e, s) {
      // The report still goes, with the version marked unknown.
      ErrorHandler.logError(e: e, s: s, data: {'reason': 'package_info'});
      return null;
    }
  }

  Map<String, Object> toJson() => {
    'screen': screen,
    'app_version': appVersion,
    'build': build,
    'platform': platform,
    'l1': ?l1,
    'l2': ?l2,
    'room_id': ?roomId,
    'activity_id': ?activityId,
    'sentry_event_id': ?sentryEventId,
  };
}
