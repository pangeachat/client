import 'dart:convert';

import 'package:http/http.dart' hide Client;
import 'package:matrix/matrix.dart';
import 'package:matrix/matrix_api_lite/generated/api.dart';

import 'package:fluffychat/features/protected_courses/protected_course_status_store.dart';
import 'package:fluffychat/pangea/common/network/pangea_http_exception.dart';
import 'package:fluffychat/pangea/extensions/pangea_room_extension.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';

/// What `course_management/mine` says about the signed-in account
/// (managed-accounts.instructions.md): the courses managing it, its unseen
/// graduations, and the Protected courses asking to manage it.
class ProtectedCourseStatus {
  /// The courses managing the account. A course the student admins keeps its
  /// record, but its controls do not apply, so it is not shown as managing.
  final List<String> managedBy;

  /// Every course with a managed record for the account, those it admins
  /// included: their own controls, which the call button reads.
  final List<ManagingCourse> courses;
  final List<String> graduations;
  final List<String> asked;

  /// Whether the account may take part in its managing courses' chats and
  /// sessions (the effective `in_course.other_courses`); null when `/mine`
  /// did not say.
  final bool? courseChatsAllowed;

  /// Whether the account may browse, join or start other courses (the
  /// effective `outside.other_courses`); null when `/mine` did not say.
  final bool? otherCoursesAllowed;

  /// Whether a managing course has turned off joining other courses, so the
  /// app does not offer what the server would refuse. False until `/mine`
  /// says so: an unread control hides nothing.
  bool get hidesAddCourse =>
      managedBy.isNotEmpty && otherCoursesAllowed == false;

  const ProtectedCourseStatus({
    this.managedBy = const [],
    this.courses = const [],
    this.graduations = const [],
    this.asked = const [],
    this.courseChatsAllowed,
    this.otherCoursesAllowed,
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
        asked: _roomIds(_entries(json['asked'])),
        courseChatsAllowed: switch (json['controls']) {
          {'in_course': {'other_courses': final bool allowed}} => allowed,
          _ => null,
        },
        otherCoursesAllowed: switch (json['controls']) {
          {'outside': {'other_courses': final bool allowed}} => allowed,
          _ => null,
        },
      );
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

  /// Accepts or declines a Protected course's ask to manage the account.
  /// Declining takes the student out of the course.
  Future<void> answerManagement(String roomId, {required bool accept}) =>
      _courseManagement('POST', 'answer', {
        'room_id': roomId,
        'accept': accept,
      });

  Future<void> markGraduationSeen(String roomId) =>
      _courseManagement('POST', 'graduation_seen', {'room_id': roomId});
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
  bool get offersLeave {
    if (!isSpace || !isProtectedCourse || isRoomAdmin) return true;
    final status = ProtectedCourseStatusStore.instance.statusOf(client.userID);
    if (status == null) return false;
    return !status.managedBy.contains(id);
  }
}
