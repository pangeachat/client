import 'dart:convert';

import 'package:http/http.dart' hide Client;
import 'package:matrix/matrix.dart';
import 'package:matrix/matrix_api_lite/generated/api.dart';

import 'package:fluffychat/features/protected_courses/protected_course_status_store.dart';
import 'package:fluffychat/pangea/common/network/pangea_http_exception.dart';
import 'package:fluffychat/pangea/extensions/pangea_room_extension.dart';
import 'package:fluffychat/pangea/spaces/space_constants.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';

/// What `course_management/mine` says about the signed-in account
/// (managed-accounts.instructions.md): the courses managing it, its unseen
/// graduations, and the courses made Protected with the student in them.
class ProtectedCourseStatus {
  /// The courses managing the account. A course the student admins keeps its
  /// record, but its controls do not apply, so it is not shown as managing.
  final List<String> managedBy;

  /// Every course with a managed record for the account, those it admins
  /// included: their own controls, which the call button reads.
  final List<ManagingCourse> courses;
  final List<String> graduations;

  /// The courses that manage the account since they were made Protected with
  /// the student already in them, which the app has not told them yet.
  final List<MadeProtected> madeProtected;

  /// Whether the account may take part in its managing courses' chats and
  /// sessions (the effective `in_course.other_courses`); null when `/mine`
  /// did not say.
  final bool? courseChatsAllowed;

  /// Whether the account may browse, join or start other courses (the
  /// effective `outside.other_courses`); null when `/mine` did not say.
  final bool? otherCoursesAllowed;

  /// Whether the account is suspended and, when a course did it, which
  /// (`/mine`'s `suspension`); null when `/mine` did not say.
  final AccountSuspension? suspension;

  /// Whether the account is suspended (managed-accounts.instructions.md,
  /// "Suspending an account"). False until `/mine` says so.
  bool get isSuspended => suspension?.suspended == true;

  /// Whether a managing course has turned off joining other courses, or the
  /// account is suspended, so the app does not offer what the server would
  /// refuse. False until `/mine` says so: an unread control hides nothing.
  bool get hidesAddCourse =>
      (managedBy.isNotEmpty && otherCoursesAllowed == false) || isSuspended;

  const ProtectedCourseStatus({
    this.managedBy = const [],
    this.courses = const [],
    this.graduations = const [],
    this.madeProtected = const [],
    this.courseChatsAllowed,
    this.otherCoursesAllowed,
    this.suspension,
  });

  static List<Map> _entries(Object? list) =>
      list is List ? list.whereType<Map>().toList() : const [];

  static List<String> _roomIds(Iterable<Map> entries) =>
      entries.map((e) => e['room_id']).whereType<String>().toList();

  factory ProtectedCourseStatus.fromJson(Map<String, Object?> json) =>
      ProtectedCourseStatus(
        managedBy: _roomIds(
          _entries(json['courses']).where((c) => c['admin'] != true),
        ),
        courses: [
          for (final c in _entries(json['courses']))
            if (c['room_id'] case final String roomId)
              ManagingCourse.fromJson(roomId, c),
        ],
        graduations: _roomIds(_entries(json['graduations'])),
        madeProtected: [
          for (final c in _entries(json['made_protected']))
            if (c case {
              'room_id': final String roomId,
              'protected_by': final String by,
            })
              MadeProtected(roomId, by: by),
        ],
        courseChatsAllowed: switch (json['controls']) {
          {'in_course': {'other_courses': final bool allowed}} => allowed,
          _ => null,
        },
        otherCoursesAllowed: switch (json['controls']) {
          {'outside': {'other_courses': final bool allowed}} => allowed,
          _ => null,
        },
        suspension: AccountSuspension.read(json['suspension']),
      );
}

/// A course made Protected with the student in it, and the educator who did.
class MadeProtected {
  final String roomId;
  final String by;

  const MadeProtected(this.roomId, {required this.by});
}

/// `/mine`'s `suspension` (synapse-pangea-chat student_invitations
/// suspension.py `mine`): whether the account is suspended, and the course
/// that did it, or that Pangea's team did (`room_id: null`).
class AccountSuspension {
  final bool suspended;

  /// The course that suspended the account; null when Pangea's team did it
  /// ([byPangea]) or `/mine` did not say which.
  final String? roomId;

  /// Whether `/mine` said Pangea's team did it: `room_id` present and null.
  final bool byPangea;

  const AccountSuspension({
    required this.suspended,
    this.roomId,
    this.byPangea = false,
  });

  /// Null without a boolean `suspended`.
  static AccountSuspension? read(Object? json) => switch (json) {
    {'suspended': final bool suspended} => AccountSuspension(
      suspended: suspended,
      roomId: json['room_id'] is String ? json['room_id'] as String : null,
      byPangea: json.containsKey('room_id') && json['room_id'] == null,
    ),
    _ => null,
  };
}

/// Why `course_management/suspended_message` did not send.
enum SuspendedSendFailure {
  /// The account is not suspended (409): send normally.
  notSuspended,

  /// Not a chat a suspended account may write in (403).
  notAllowed,

  /// Throttled (429) or the server could not check or send (503).
  retry,
}

class SuspendedSendException implements Exception {
  final SuspendedSendFailure kind;

  const SuspendedSendException(this.kind);

  @override
  String toString() => 'SuspendedSendException: ${kind.name}';
}

/// One course managing the account, as `/mine` lists it.
class ManagingCourse {
  final String roomId;

  /// Whether the account admins this course, so its controls do not apply.
  final bool isAdmin;

  /// The course's controls, by group (`in_course`, `outside`) and name
  /// (`other_courses`, `dms`, `calls`), as `/mine` gives them.
  final Map<String, Map<String, bool>> controls;

  const ManagingCourse(
    this.roomId, {
    this.isAdmin = false,
    this.controls = const {},
  });

  /// Whether the course allows [name] in [group]; null when `/mine` did not
  /// say.
  bool? allows(String group, String name) => controls[group]?[name];

  bool? get inCourseCalls => allows(ProtectedControls.inCourse, 'calls');
  bool? get outsideCalls => allows(ProtectedControls.outside, 'calls');

  factory ManagingCourse.fromJson(String roomId, Map json) => ManagingCourse(
    roomId,
    isAdmin: json['admin'] == true,
    controls: ProtectedControls.read(json['management']),
  );
}

/// The controls of a `pangea.course_management` event or a `/mine` entry
/// (synapse-pangea-chat student_invitations/protected.py `management`).
abstract final class ProtectedControls {
  static const String inCourse = 'in_course';
  static const String outside = 'outside';
  static const String otherCourses = 'other_courses';
  static const String dms = 'dms';
  static const String calls = 'calls';

  /// Sending images and videos (stickers too). Unlike the other outside
  /// controls it is on when a course leaves it out, so read only a `false`
  /// as off.
  static const String media = 'media';

  /// Each group's boolean controls; anything else is left out, so a reader
  /// that cannot tell keeps what it shows.
  static Map<String, Map<String, bool>> read(Object? management) {
    if (management is! Map) return const {};
    return {
      for (final group in const [inCourse, outside])
        if (management[group] case final Map controls)
          group: {
            for (final entry in controls.entries)
              if (entry.key is String && entry.value is bool)
                entry.key as String: entry.value as bool,
          },
    };
  }

  /// A course's own `in_course` control from its state, as the server reads
  /// it: on unless the event turns it off.
  static bool inCourseAllows(Room course, String name) =>
      read(
        course.getState(PangeaEventTypes.courseManagement)?.content,
      )[inCourse]?[name] !=
      false;
}

extension on Api {
  Future<Map<String, Object?>> _courseManagement(
    String method,
    String route, [
    Map<String, Object?>? body,
    bool rawFailure = false,
  ]) async {
    final requestUri = Uri(
      path: '/_synapse/client/pangea/v1/course_management/$route',
    );
    final request = Request(method, baseUri!.resolveUri(requestUri));
    request.headers['authorization'] = 'Bearer ${bearerToken!}';
    if (body != null) {
      request.headers['content-type'] = 'application/json';
      request.bodyBytes = utf8.encode(jsonEncode(body));
    }
    final response = await Response.fromStream(await httpClient.send(request));
    if (response.statusCode != 200) {
      if (rawFailure) throw _ModuleFailure(response);
      // A Synapse module route outside `Requests`: raise the typed failure
      // (repos-and-error-handling.instructions.md).
      throw PangeaHttpException.fromResponse(response);
    }
    return jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, Object?>;
  }
}

extension ProtectedCoursesExtension on Client {
  Future<ProtectedCourseStatus> protectedCourseStatus() async =>
      ProtectedCourseStatus.fromJson(await _courseManagement('GET', 'mine'));

  /// The student has read that this course manages their account.
  Future<void> markMadeProtectedSeen(String roomId) =>
      _courseManagement('POST', 'protected_seen', {'room_id': roomId});

  Future<void> markGraduationSeen(String roomId) =>
      _courseManagement('POST', 'graduation_seen', {'room_id': roomId});

  /// A suspended account's plain text into a chat with a managing course's
  /// admin or Pangea support (synapse-pangea-chat student_invitations
  /// suspended_message.py). [txnId] is the local echo's id: the event syncs
  /// back with it, so the echo is replaced. Returns the event id. Throws
  /// [SuspendedSendException] for a 409, a not-allowed 403, a 429 or a 503;
  /// any other refusal with a Matrix body (moderation, a course control) as
  /// that [MatrixException], so the chat says why as for a normal send; the
  /// rest as the typed HTTP failure.
  Future<String> sendSuspendedMessage(
    String roomId,
    String body, {
    required String txnId,
  }) async {
    try {
      final json = await _courseManagement('POST', 'suspended_message', {
        'room_id': roomId,
        'body': body,
        'txn_id': txnId,
      }, true);
      final eventId = json['event_id'];
      if (eventId is! String) {
        throw const FormatException('suspended_message: no event_id');
      }
      return eventId;
    } on _ModuleFailure catch (failure) {
      final errcode = failure.json?['errcode'];
      switch ((failure.response.statusCode, errcode)) {
        case (409, 'ORG.PANGEA.NOT_SUSPENDED'):
          throw const SuspendedSendException(SuspendedSendFailure.notSuspended);
        case (403, 'ORG.PANGEA.SUSPENDED_MESSAGE_NOT_ALLOWED'):
          throw const SuspendedSendException(SuspendedSendFailure.notAllowed);
        case (429, _) || (503, _):
          throw const SuspendedSendException(SuspendedSendFailure.retry);
        case (403, String _):
          throw MatrixException.fromJson(failure.json!);
      }
      throw PangeaHttpException.fromResponse(failure.response);
    }
  }
}

/// A module route's non-200 answer, for a caller that reads its body
/// before raising the typed failure.
class _ModuleFailure implements Exception {
  final Response response;
  final Map<String, Object?>? json;

  _ModuleFailure(this.response)
    : json = switch (_decode(response)) {
        final Map<String, Object?> map => map,
        _ => null,
      };

  static Object? _decode(Response response) {
    try {
      return jsonDecode(utf8.decode(response.bodyBytes));
    } on FormatException {
      // silent-ok: a body that is not JSON has no errcode; the caller raises
      // the typed HTTP failure.
      return null;
    }
  }
}

extension ProtectedCourseRoom on Room {
  /// Whether this course is Protected, from its own state.
  bool get isProtectedCourse =>
      getState(PangeaEventTypes.courseManagement)?.content['protected'] == true;

  /// Whether the app offers Leave on this room. Not on a course that manages
  /// the signed-in student: they cannot leave it, and the homeserver refuses
  /// it (managed-accounts.instructions.md). Before `/mine` has been read, a
  /// Protected course's member who is not its admin is taken to be managed.
  /// A course whose Protected setting the app has not loaded yet reads as not
  /// Protected, so Leave can still show on it until the setting loads.
  /// Nor to a course's teacher when no other teacher holds her level: the
  /// homeserver refuses that leave, since a level stays listed after its
  /// holder leaves (a sole owner leaving only admins could not be replaced).
  bool get offersLeave {
    if (isSpace && _isCourse && isRoomAdmin && !_anotherTeacherAtMyLevel) {
      return false;
    }
    if (!isSpace || !isProtectedCourse || isRoomAdmin) return true;
    final status = ProtectedCourseStatusStore.instance.statusOf(client.userID);
    if (status == null) return false;
    return !status.managedBy.contains(id);
  }

  /// A course, as the homeserver tells one: a non-empty course plan.
  bool get _isCourse =>
      getState(PangeaEventTypes.coursePlan)?.content.isNotEmpty ?? false;

  /// Another teacher at or above the user's level who is still joined, the
  /// homeserver's leave rule: on this homeserver, at instructor power or
  /// above, and not a bot (`bot`, `bot-*`, `*-bot`, as the server reads one).
  /// One whose membership the app has not loaded (members load lazily)
  /// counts, as does one the server knows is deactivated: Leave is hidden
  /// only when the app can tell nobody else would hold the course, and the
  /// server refuses the rest.
  bool get _anotherTeacherAtMyLevel {
    final me = client.userID;
    final users = getState(EventTypes.RoomPowerLevels)?.content['users'];
    if (me == null || users is! Map) return true;
    final mine = ownPowerLevel;
    final server = me.domain;
    return users.entries.any((entry) {
      final userId = entry.key;
      final level = entry.value;
      if (userId is! String || level is! int) return false;
      if (userId == me || userId.domain != server) return false;
      final local = userId.localpart ?? '';
      if (local == 'bot' ||
          local.startsWith('bot-') ||
          local.endsWith('-bot')) {
        return false;
      }
      if (level < mine || level < SpaceConstants.powerLevelOfAdmin) {
        return false;
      }
      final membership = getState(
        EventTypes.RoomMember,
        userId,
      )?.content['membership'];
      return membership == null || membership == Membership.join.name;
    });
  }
}
