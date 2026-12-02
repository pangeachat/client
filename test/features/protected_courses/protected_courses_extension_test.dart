import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:matrix/matrix.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:fluffychat/features/protected_courses/protected_courses_extension.dart';
import 'package:fluffychat/features/protected_courses/protected_refusal.dart';
import 'package:fluffychat/pangea/common/network/pangea_http_exception.dart';
import 'package:fluffychat/pangea/spaces/public_course_extension.dart';

/// The course_management routes as synapse-pangea-chat serves them
/// (student_invitations/protected_api.py): the path, method and body each
/// call sends.
void main() {
  late List<http.Request> sent;

  setUpAll(sqfliteFfiInit);

  Future<Client> clientAnswering(int status, Object body) async {
    final client = Client(
      'protected-courses-test',
      httpClient: MockClient((request) async {
        sent.add(request);
        return http.Response(jsonEncode(body), status);
      }),
      database: await MatrixSdkDatabase.init(
        'protected-courses-test',
        database: await databaseFactoryFfi.openDatabase(':memory:'),
        sqfliteFactory: databaseFactoryFfi,
      ),
    );
    // A homeserver URL with a path: the module routes sit at the server
    // root, never under it.
    client.homeserver = Uri.parse('http://localhost:8008/matrix/');
    client.accessToken = 'token';
    return client;
  }

  setUp(() => sent = []);

  const base = '/_synapse/client/pangea/v1/course_management';

  test('reads /mine', () async {
    final client = await clientAnswering(200, {
      'courses': [
        {'room_id': '!a:x', 'admin': false},
      ],
      'controls': {},
      'graduations': [],
      'asked': [
        {'room_id': '!q:x'},
      ],
    });
    final status = await client.protectedCourseStatus();
    expect(sent.single.method, 'GET');
    expect(sent.single.url.path, '$base/mine');
    expect(sent.single.headers['authorization'], 'Bearer token');
    expect(status.managedBy, ['!a:x']);
    expect(status.asked, ['!q:x']);
  });

  test('answers with room_id and accept', () async {
    final client = await clientAnswering(200, {'status': 'declined'});
    await client.answerManagement('!q:x', accept: false);
    expect(sent.single.method, 'POST');
    expect(sent.single.url.path, '$base/answer');
    expect(jsonDecode(sent.single.body), {'room_id': '!q:x', 'accept': false});
  });

  test('marks a graduation seen', () async {
    final client = await clientAnswering(200, {});
    await client.markGraduationSeen('!g:x');
    expect(sent.single.method, 'POST');
    expect(sent.single.url.path, '$base/graduation_seen');
    expect(jsonDecode(sent.single.body), {'room_id': '!g:x'});
  });

  test('a failed call raises the typed failure', () async {
    final client = await clientAnswering(404, {
      'errcode': 'M_NOT_FOUND',
      'error': 'Not found',
    });
    await expectLater(
      client.answerManagement('!q:x', accept: true),
      throwsA(
        isA<PangeaHttpException>().having((e) => e.statusCode, 'status', 404),
      ),
    );
  });

  group('Browse (public_courses)', () {
    test('a refusal arrives as the refusal, so the list can say why', () async {
      final client = await clientAnswering(403, {
        'errcode': 'M_FORBIDDEN',
        'error': 'Browsing courses is off for this account',
        'org.pangea.control': 'outside.other_courses',
      });
      await expectLater(
        client.requestPublicCourses(),
        throwsA(
          predicate(
            (e) =>
                ProtectedRefusal.fromError(e)?.control ==
                'outside.other_courses',
          ),
        ),
      );
    });

    test('any other failure stays the typed HTTP failure', () async {
      final client = await clientAnswering(403, {
        'errcode': 'M_FORBIDDEN',
        'error': 'Forbidden',
      });
      await expectLater(
        client.requestPublicCourses(),
        throwsA(isA<PangeaHttpException>()),
      );
    });
  });

  test('a course is Protected only when its own state says so', () async {
    sent = [];
    final client = await clientAnswering(200, {});
    Room course(Map<String, Object?>? management) {
      final room = Room(id: '!c:x', client: client);
      if (management != null) {
        room.setState(
          StrippedStateEvent(
            type: 'pangea.course_management',
            content: management,
            stateKey: '',
            senderId: '@t:x',
          ),
        );
      }
      return room;
    }

    expect(course({'protected': true}).isProtectedCourse, isTrue);
    expect(course({'protected': false}).isProtectedCourse, isFalse);
    expect(course(null).isProtectedCourse, isFalse);
    await client.dispose(closeDatabase: true);
  });
}
