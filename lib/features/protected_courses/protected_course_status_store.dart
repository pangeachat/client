import 'package:flutter/foundation.dart';

import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/protected_courses/protected_courses_extension.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/pangea/extensions/pangea_room_extension.dart';

/// The last `course_management/mine` read for each signed-in account, shared
/// by the prompt, the settings line and the refusal wording, so a change the
/// server makes reaches all three from one read.
class ProtectedCourseStatusStore extends ChangeNotifier {
  ProtectedCourseStatusStore._();

  static final ProtectedCourseStatusStore instance =
      ProtectedCourseStatusStore._();

  final Map<String, ProtectedCourseStatus> _byUser = {};
  final Map<String, Future<ProtectedCourseStatus>> _inFlight = {};
  final Set<String> _again = {};

  /// Each managing course's teachers (its admins), as "Ms Lee, Mr Ortiz",
  /// by course room id: the names the managed page lists, kept here so the
  /// refusal wording can name who set a control.
  final Map<String, String> _teachers = {};

  /// The newest teacher lookup of each course, so an older one that finishes
  /// late cannot overwrite a newer answer.
  final Map<String, int> _lookups = {};

  /// The teachers of [roomId], null until they are known.
  String? teachersOf(String roomId) => _teachers[roomId];

  ProtectedCourseStatus? statusOf(String? userId) =>
      userId == null ? null : _byUser[userId];

  /// Whether [userId] is managed by any course: null until a read has come
  /// back for them.
  bool? isManaged(String? userId) => statusOf(userId)?.managedBy.isNotEmpty;

  /// Reads `/mine` for [client]'s account. A refresh asked for while one is
  /// out runs once more after it, so the last read reflects the last change.
  Future<ProtectedCourseStatus> refresh(Client client) {
    final userId = client.userID!;
    final running = _inFlight[userId];
    if (running != null) {
      _again.add(userId);
      return running;
    }
    final read = _read(client, userId);
    _inFlight[userId] = read;
    return read;
  }

  Future<ProtectedCourseStatus> _read(Client client, String userId) async {
    try {
      final status = await client.protectedCourseStatus();
      _byUser[userId] = status;
      _nameTeachers(client, status);
      notifyListeners();
      return status;
    } finally {
      _inFlight.remove(userId);
      if (_again.remove(userId)) {
        // Nobody awaits the re-run: it only keeps the store current, so its
        // failure is reported here.
        refresh(client).then<void>(
          (_) {},
          onError: (Object e, StackTrace s) =>
              ErrorHandler.logError(e: e, s: s, data: {}),
        );
      }
    }
  }

  /// Names the teachers of every course in [status] from the members the
  /// client has, then asks for the full list and replaces them with it, since
  /// a course's member list is often only partly loaded. Best effort: a course whose
  /// teachers cannot be read is simply not named.
  void _nameTeachers(Client client, ProtectedCourseStatus status) {
    for (final course in status.courses.where((c) => !c.isAdmin)) {
      final room = client.getRoomById(course.roomId);
      if (room == null) continue;
      final lookup = _lookups[course.roomId] =
          (_lookups[course.roomId] ?? 0) + 1;
      final local = _names(room.nonBotRoomAdminsLocal);
      // What is loaded is used at once, but a lazily loaded member list can
      // hold only some of the teachers, so the full list always follows.
      if (local.isNotEmpty) _teachers[course.roomId] = local;
      room.nonBotRoomAdmins.then<void>(
        (admins) {
          // A successful read that finds no teacher drops the old name: a
          // teacher who was removed is no longer named. A failed read (below)
          // keeps what is known.
          if (_lookups[course.roomId] != lookup) return;
          final names = _names(admins);
          if (_teachers[course.roomId] == (names.isEmpty ? null : names)) {
            return;
          }
          if (names.isEmpty) {
            _teachers.remove(course.roomId);
          } else {
            _teachers[course.roomId] = names;
          }
          notifyListeners();
        },
        onError: (Object e, StackTrace s) {
          ErrorHandler.logError(e: e, s: s, data: {'room_id': course.roomId});
        },
      );
    }
  }

  static String _names(List<User> admins) =>
      admins.map((a) => a.calcDisplayname()).join(', ');

  @visibleForTesting
  void debugSet(String userId, ProtectedCourseStatus status) {
    _byUser[userId] = status;
    notifyListeners();
  }

  @visibleForTesting
  void clear() {
    _byUser.clear();
    _inFlight.clear();
    _again.clear();
    _teachers.clear();
    _lookups.clear();
  }
}

/// Whether [update] may have changed what `/mine` says for [userId]: a course
/// turned Protected or changed its controls, graduation's power-level change,
/// or the account joining or leaving a course. [isSpace] answers for a room
/// the client knows; a room it does not know yet counts.
bool touchesProtectedStatus(
  SyncUpdate update,
  String userId,
  bool? Function(String roomId) isSpace,
) {
  bool relevant(String roomId, Iterable<StrippedStateEvent> events) {
    if (isSpace(roomId) == false) return false;
    return events.any(
      (e) =>
          e.type == 'pangea.course_management' ||
          e.type == EventTypes.RoomPowerLevels ||
          (e.type == EventTypes.RoomMember && e.stateKey == userId),
    );
  }

  final rooms = update.rooms;
  if (rooms == null) return false;
  for (final entry in (rooms.join ?? {}).entries) {
    final events = [...?entry.value.state, ...?entry.value.timeline?.events];
    if (relevant(entry.key, events)) return true;
  }
  for (final entry in (rooms.leave ?? {}).entries) {
    final events = [...?entry.value.state, ...?entry.value.timeline?.events];
    if (relevant(entry.key, events)) return true;
  }
  return false;
}
