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
  /// again with the important state so later starts load it. A course whose
  /// copy cannot be read is reported and leaves the account to try again at
  /// the next start; the other courses still get theirs.
  Future<void> loadStoredCourseManagement(SharedPreferences store) async {
    if (!isLogged() || store.getBool(_loadedKey) == true) return;
    var complete = true;
    try {
      await roomsLoading;
      // Read outside the transaction, so a bad row cannot leave the SDK's
      // write batch open, and the first sync does not wait on the reads. The
      // stored copy no longer changes: new copies go to the important state.
      final copies = <Room, Event>{};
      // A copy of the list: a sync can add or remove rooms while this reads.
      final courses = rooms
          .where((room) => room.membership == Membership.join && room.isSpace)
          .toList();
      for (final course in courses) {
        if (course.getState(PangeaEventTypes.courseManagement) != null) {
          continue;
        }
        try {
          final copy = await course._storedCourseManagement();
          if (copy != null) copies[course] = copy;
        } catch (e, s) {
          complete = false;
          ErrorHandler.logError(e: e, s: s, data: {'room_id': course.id});
        }
      }
      // One transaction, so no sync runs between the check and the write: a
      // copy a sync brought is newer, and a course holding one keeps it.
      if (copies.isNotEmpty) {
        await database.transaction(() async {
          for (final MapEntry(key: course, value: copy) in copies.entries) {
            if (course.getState(PangeaEventTypes.courseManagement) != null) {
              continue;
            }
            course.setState(copy);
            await database.storeEventUpdate(
              course.id,
              copy,
              EventUpdateType.state,
              this,
            );
          }
        });
      }
    } catch (e, s) {
      complete = false;
      ErrorHandler.logError(e: e, s: s, data: {'client_name': clientName});
    }
    if (complete) await store.setBool(_loadedKey, true);
  }
}

extension on Room {
  Future<Event?> _storedCourseManagement() async {
    final stored = await client.database.getUnimportantRoomEventStatesForRoom(
      const [],
      this,
    );
    return stored.firstWhereOrNull(
      (event) =>
          event.type == PangeaEventTypes.courseManagement &&
          event.stateKey == '',
    );
  }
}
