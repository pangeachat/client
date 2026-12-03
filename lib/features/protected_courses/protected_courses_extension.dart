import 'dart:convert';

import 'package:http/http.dart' hide Client;
import 'package:matrix/matrix.dart';
import 'package:matrix/matrix_api_lite/generated/api.dart';

import 'package:fluffychat/pangea/common/network/pangea_http_exception.dart';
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

  const ProtectedCourseStatus({
    this.managedBy = const [],
    this.courses = const [],
    this.graduations = const [],
    this.asked = const [],
    this.courseChatsAllowed,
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
      );
}

/// One course managing the account, as `/mine` lists it.
class ManagingCourse {
  final String roomId;

  /// Whether the account admins this course, so its controls do not apply.
  final bool isAdmin;

  /// The course's `calls` control inside it and outside it; null when
  /// `/mine` did not say.
  final bool? inCourseCalls;
  final bool? outsideCalls;

  const ManagingCourse(
    this.roomId, {
    this.isAdmin = false,
    this.inCourseCalls,
    this.outsideCalls,
  });

  factory ManagingCourse.fromJson(String roomId, Map json) {
    final management = json['management'];
    bool? calls(String group) {
      if (management is! Map) return null;
      final controls = management[group];
      if (controls is! Map) return null;
      final allowed = controls['calls'];
      return allowed is bool ? allowed : null;
    }

    return ManagingCourse(
      roomId,
      isAdmin: json['admin'] == true,
      inCourseCalls: calls('in_course'),
      outsideCalls: calls('outside'),
    );
  }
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
}
