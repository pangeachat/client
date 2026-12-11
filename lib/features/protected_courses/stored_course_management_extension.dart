import 'package:collection/collection.dart';
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';

/// Loads the `pangea.course_management` state a device stored before the type
/// was an important state event (`ClientManager.importantStateEvents`).
///
/// The SDK keeps an event with the important state only if its type was
/// important when the event arrived. Startup loads only that state, and
/// `Room.postLoad` skips today's important types, so an earlier copy is read
/// by nothing until the server sends the event again.
extension StoredCourseManagementExtension on Client {
  static const String _loadedKeyPrefix = 'pangea.stored_course_management';

  String get _loadedKey => '$_loadedKeyPrefix.$clientName';

  /// Gives each joined course its stored copy, once per account, and stores it
  /// again with the important state so later starts load it.
  Future<void> loadStoredCourseManagement(SharedPreferences store) async {
    if (!isLogged() || store.getBool(_loadedKey) == true) return;
    try {
      await roomsLoading;
      // One transaction, so no sync runs in between: a copy a sync brought is
      // newer, and a course holding one keeps it.
      await database.transaction(() async {
        final courses = rooms
            .where((room) => room.membership == Membership.join && room.isSpace)
            .toList();
        for (final course in courses) {
          await course._loadStoredCourseManagement();
        }
      });
      await store.setBool(_loadedKey, true);
    } catch (e, s) {
      // Not marked as loaded, so the next start tries again.
      ErrorHandler.logError(e: e, s: s, data: {'client_name': clientName});
    }
  }
}

extension on Room {
  Future<void> _loadStoredCourseManagement() async {
    if (getState(PangeaEventTypes.courseManagement) != null) return;
    final stored = await client.database.getUnimportantRoomEventStatesForRoom(
      const [],
      this,
    );
    final management = stored.firstWhereOrNull(
      (event) =>
          event.type == PangeaEventTypes.courseManagement &&
          event.stateKey == '',
    );
    if (management == null) return;
    setState(management);
    await client.database.storeEventUpdate(
      id,
      management,
      EventUpdateType.state,
      client,
    );
  }
}
