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

  /// The client of each account's last read, asked or answered, so a refusal
  /// can read who set a course's controls from the course's current state,
  /// and read `/mine` again.
  final Map<String, Client> _clients = {};

  /// Who last set [viewer]'s course [roomId]'s controls: the sender of the
  /// course's `pangea.course_management` state event, named from the member
  /// state already loaded (no request). Null when the sender is unknown, is
  /// the bot, or has no loaded name, so a refusal then names no one.
  ({String id, String name})? setterOf(String? viewer, String roomId) {
    final room = _clients[viewer]?.getRoomById(roomId);
    final sender = room?.getState(PangeaEventTypes.courseManagement)?.senderId;
    if (room == null || sender == null || sender == BotName.byEnvironment) {
      return null;
    }
    final displayname = room
        .getState(EventTypes.RoomMember, sender)
        ?.content['displayname'];
    return displayname is String && displayname.isNotEmpty
        ? (id: sender, name: displayname)
        : null;
  }

  /// The name of [viewer]'s room [roomId] as the app shows it; null when the
  /// room is not loaded or has no name of its own yet.
  String? roomName(String? viewer, String roomId) {
    final room = _clients[viewer]?.getRoomById(roomId);
    final name = room?.getLocalizedDisplayname();
    return name == null || name.isEmpty || name == roomId ? null : name;
  }

  /// Whether [userId]'s account is suspended, as last read.
  bool isSuspended(String? userId) => statusOf(userId)?.isSuspended == true;

  /// Reads `/mine` again for [viewer], once any read has been asked for it:
  /// a refusal said something the last read did not. Failures are reported.
  void refreshFor(String? viewer) {
    final client = _clients[viewer];
    if (client == null) return;
    refresh(client).then<void>(
      (_) {},
      onError: (Object e, StackTrace s) =>
          ErrorHandler.logError(e: e, s: s, data: {}),
    );
  }

  ProtectedCourseStatus? statusOf(String? userId) =>
      userId == null ? null : _byUser[userId];

  /// Whether [userId] is managed by any course: null until a read has come
  /// back for them.
  bool? isManaged(String? userId) => statusOf(userId)?.managedBy.isNotEmpty;

  /// Whether the add-course actions are hidden for [userId], as last read:
  /// they show until a read has come back for them.
  bool hidesAddCourse(String? userId) =>
      statusOf(userId)?.hidesAddCourse ?? false;

  /// Reads `/mine` for [client]'s account. A refresh asked for while one is
  /// out runs once more after it, so the last read reflects the last change.
  Future<ProtectedCourseStatus> refresh(Client client) {
    final userId = client.userID!;
    // Kept from the first ask, not the first answer: a refusal that follows
    // a failed read can then read `/mine` again ([refreshFor]).
    _clients[userId] = client;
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

  @visibleForTesting
  void debugSet(String userId, ProtectedCourseStatus status, {Client? client}) {
    _byUser[userId] = status;
    if (client != null) _clients[userId] = client;
    notifyListeners();
  }

  @visibleForTesting
  void clear() {
    _byUser.clear();
    _inFlight.clear();
    _again.clear();
    _clients.clear();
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
