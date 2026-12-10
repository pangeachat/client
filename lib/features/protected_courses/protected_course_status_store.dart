import 'package:flutter/foundation.dart';

import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/bot/utils/bot_name.dart';
import 'package:fluffychat/features/protected_courses/protected_courses_extension.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';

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

  /// Who last set each managing course's controls, by course room id: the
  /// sender of the course's `pangea.course_management` state event, named
  /// as the course's members are. Kept here so the refusal wording can say
  /// "Set by Ms Lee"; a course whose sender is unknown or is the bot has no
  /// entry.
  final Map<String, ({String id, String name})> _setters = {};

  /// The teacher who set [roomId]'s controls, null when not known.
  ({String id, String name})? setterOf(String roomId) => _setters[roomId];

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
      _nameSetters(client, status);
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

  /// Names who set each managing course's controls, from the course's own
  /// state: no request, and it follows the state as the sync updates it.
  void _nameSetters(Client client, ProtectedCourseStatus status) {
    for (final course in status.courses.where((c) => !c.isAdmin)) {
      final room = client.getRoomById(course.roomId);
      final sender = room
          ?.getState(PangeaEventTypes.courseManagement)
          ?.senderId;
      if (room == null || sender == null || sender == BotName.byEnvironment) {
        _setters.remove(course.roomId);
        continue;
      }
      // The name the member state already holds: no request, and no name
      // rather than a guessed one when the sender is not loaded.
      final name = room.getState(EventTypes.RoomMember, sender)?.content;
      final displayname = name?['displayname'];
      if (displayname is String && displayname.isNotEmpty) {
        _setters[course.roomId] = (id: sender, name: displayname);
      } else {
        _setters.remove(course.roomId);
      }
    }
  }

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
    _setters.clear();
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
