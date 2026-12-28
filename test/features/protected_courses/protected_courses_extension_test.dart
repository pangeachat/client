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
      'made_protected': [
        {'room_id': '!a:x', 'protected_by': '@t:x'},
      ],
    });
    final status = await client.protectedCourseStatus();
    expect(sent.single.method, 'GET');
    expect(sent.single.url.path, '$base/mine');
    expect(sent.single.headers['authorization'], 'Bearer token');
    expect(status.managedBy, ['!a:x']);
    expect(status.madeProtected.single.roomId, '!a:x');
    expect(status.madeProtected.single.by, '@t:x');
  });

  test('marks a course made Protected as read', () async {
    final client = await clientAnswering(200, {});
    await client.markMadeProtectedSeen('!q:x');
    expect(sent.single.method, 'POST');
    expect(sent.single.url.path, '$base/protected_seen');
    expect(jsonDecode(sent.single.body), {'room_id': '!q:x'});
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
      client.markMadeProtectedSeen('!q:x'),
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

  group('suspended_message', () {
    test('posts room_id, body and txn_id; returns the event', () async {
      final client = await clientAnswering(200, {'event_id': r'$e'});
      final eventId = await client.sendSuspendedMessage(
        '!dm:x',
        'hello',
        txnId: 'txn1',
      );
      expect(eventId, r'$e');
      expect(sent.single.method, 'POST');
      expect(sent.single.url.path, '$base/suspended_message');
      expect(jsonDecode(sent.single.body), {
        'room_id': '!dm:x',
        'body': 'hello',
        'txn_id': 'txn1',
      });
    });

    Future<Object?> failure(int status, Map<String, Object?> body) async {
      final client = await clientAnswering(status, body);
      try {
        await client.sendSuspendedMessage('!dm:x', 'hi', txnId: 't');
      } catch (e) {
        return e;
      }
      return null;
    }

    test('409 not suspended: send normally', () async {
      final e = await failure(409, {'errcode': 'ORG.PANGEA.NOT_SUSPENDED'});
      expect(
        e,
        isA<SuspendedSendException>().having(
          (e) => e.kind,
          'kind',
          SuspendedSendFailure.notSuspended,
        ),
      );
    });

    test('403 not an allowed chat', () async {
      final e = await failure(403, {
        'errcode': 'ORG.PANGEA.SUSPENDED_MESSAGE_NOT_ALLOWED',
      });
      expect(
        (e as SuspendedSendException).kind,
        SuspendedSendFailure.notAllowed,
      );
    });

    test('429 and 503: try again', () async {
      for (final (status, errcode) in [
        (429, 'M_LIMIT_EXCEEDED'),
        (503, 'ORG.PANGEA.SUSPENDED_MESSAGE_UNAVAILABLE'),
      ]) {
        final e = await failure(status, {'errcode': errcode});
        expect((e as SuspendedSendException).kind, SuspendedSendFailure.retry);
      }
    });

    test('403 moderation refusal arrives as the Matrix refusal', () async {
      final e = await failure(403, {
        'errcode': 'M_FORBIDDEN',
        'error': 'no',
        'chat.pangea.moderation.rule': 'profanity',
      });
      expect(e, isA<MatrixException>());
      expect((e as MatrixException).error, MatrixError.M_FORBIDDEN);
      expect(e.raw['chat.pangea.moderation.rule'], 'profanity');
    });

    test('any other failure stays the typed HTTP failure', () async {
      final e = await failure(400, {'errcode': 'M_INVALID_PARAM'});
      expect(
        e,
        isA<PangeaHttpException>().having((e) => e.statusCode, 's', 400),
      );
    });
  });
}
