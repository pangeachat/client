import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' hide Client;
import 'package:http/testing.dart';
import 'package:matrix/matrix_api_lite/generated/api.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

import 'package:fluffychat/features/join_codes/knock_with_code_extension.dart';
import 'package:fluffychat/features/join_codes/request_room_code_extension.dart';
import 'package:fluffychat/features/room_summaries/activity_session_previews_extension.dart';
import 'package:fluffychat/features/room_summaries/room_summary_extension.dart';
import 'package:fluffychat/pangea/common/network/pangea_http_exception.dart';
import 'package:fluffychat/pangea/common/network/undecodable_response_exception.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/pangea/spaces/public_course_extension.dart';
import 'sentry_capture_harness.dart';

/// A Synapse module answered 200 with a body that is not JSON: in production a
/// previews response that stopped partway through a string, which reached
/// Sentry as a bare `FormatException` titled with the JavaScript parser's
/// message and carrying nothing about the response (#9912 / CLIENT-F7E).
///
/// Safari hands over a gzip body whose stream ends early but cleanly with no
/// fetch error, so the cut body arrives looking like a success. These tests
/// pin the typed failure each module call raises for it, what the report
/// carries, and that the body itself never rides along.
void main() {
  const learnerText = 'Mañana voy a encender el ordenador';
  final whole = utf8.encode(
    jsonEncode({
      'rooms': {
        '!s:server': {'name': learnerText},
      },
    }),
  );

  /// Stops inside the room's name: an unterminated string.
  final cutInString = whole.sublist(0, whole.length - 12);

  /// Stops between the two bytes of `ñ`: not valid UTF-8 either.
  final cutInCharacter = whole.sublist(
    0,
    whole.indexOf(0xC3) + 1, // the first byte of `ñ`
  );

  Api api(List<int> body, {Map<String, String> headers = const {}}) => Api(
    httpClient: MockClient(
      (_) async => Response.bytes(body, 200, headers: headers),
    ),
    baseUri: Uri.parse('https://matrix.staging.pangea.chat'),
    bearerToken: 'syt_test_token',
  );

  /// Each site, as (name, method, path, call).
  final sites = <String, (String, String, Future<void> Function(Api))>{
    'room_preview': (
      'GET',
      '/_synapse/client/unstable/org.pangea/room_preview',
      (a) => a.getRoomSummaries(['!r:server'], l1Code: 'en'),
    ),
    'activity_session_previews': (
      'GET',
      '/_synapse/client/pangea/v1/activity_session_previews',
      (a) => a.getActivitySessionPreviews(['!s:server'], l1Code: 'en'),
    ),
    'request_room_code': (
      'GET',
      '/_synapse/client/pangea/v1/request_room_code',
      (a) => a.getSpaceCode(),
    ),
    'public_courses': (
      'GET',
      '/_synapse/client/unstable/org.pangea/public_courses',
      (a) => a.getPublicCourses(),
    ),
    'knock_with_code': (
      'POST',
      '/_synapse/client/pangea/v1/knock_with_code',
      (a) => a.knockSpace('vldcde1'),
    ),
  };

  Future<UndecodableResponseException> thrownBy(Future<void> call) async {
    try {
      await call;
    } on UndecodableResponseException catch (e) {
      return e;
    }
    fail('expected an UndecodableResponseException');
  }

  sites.forEach((name, site) {
    final (method, path, call) = site;

    test('$name — a body cut inside a string is a typed failure', () async {
      final e = await thrownBy(call(api(cutInString)));
      expect(e.statusCode, 200);
      expect(e.bodyLength, cutInString.length);
      expect(e.toString(), 'UndecodableResponseException: 200 $method $path');
    });

    test('$name — a body cut inside a character is the same failure', () async {
      final e = await thrownBy(call(api(cutInCharacter)));
      expect(e.bodyLength, cutInCharacter.length);
    });
  });

  group('what the failure carries', () {
    test('the declared length, when the server sent one', () async {
      final e = await thrownBy(
        api(
          cutInString,
          headers: {'content-length': '${whole.length}'},
        ).getActivitySessionPreviews(['!s:server'], l1Code: 'en'),
      );
      expect(e.declaredLength, whole.length);
      expect(e.bodyLength, lessThan(whole.length));
    });

    test('no declared length when the header is absent', () async {
      final e = await thrownBy(
        api(
          cutInString,
        ).getActivitySessionPreviews(['!s:server'], l1Code: 'en'),
      );
      expect(e.declaredLength, isNull);
    });

    test('never the body', () async {
      final e = await thrownBy(
        api(
          cutInString,
        ).getActivitySessionPreviews(['!s:server'], l1Code: 'en'),
      );
      expect(e.toString(), isNot(contains('Mañana')));
      expect('${e.reportData}', isNot(contains('Mañana')));
    });
  });

  test(
    'the next read succeeds: one cut body breaks nothing after it',
    () async {
      var calls = 0;
      final recovering = Api(
        httpClient: MockClient(
          (_) async => Response.bytes(calls++ == 0 ? cutInString : whole, 200),
        ),
        baseUri: Uri.parse('https://matrix.staging.pangea.chat'),
        bearerToken: 'syt_test_token',
      );
      await thrownBy(
        recovering.getActivitySessionPreviews(['!s:server'], l1Code: 'en'),
      );
      final second = await recovering.getActivitySessionPreviews([
        '!s:server',
      ], l1Code: 'en');
      expect(second.summaries.keys, ['!s:server']);
    },
  );

  group('the report', () {
    final sentry = SentryCaptureHarness();
    setUp(sentry.init);
    tearDown(sentry.close);

    test(
      'groups per endpoint and carries status and lengths, no body',
      () async {
        final e = await thrownBy(
          api(
            cutInString,
            headers: {'content-length': '${whole.length}'},
          ).getActivitySessionPreviews(['!s:server'], l1Code: 'en'),
        );
        final event = await sentry.capture(
          () => ErrorHandler.logError(e: e, data: const {}),
        );
        expect(event.fingerprint, [
          UndecodableResponseException.fingerprintNamespace,
          'GET',
          '/_synapse/client/pangea/v1/activity_session_previews',
        ]);
        expect(event.level, SentryLevel.error);
        final data = event.breadcrumbs!.last.data!;
        expect(data['status'], 200);
        expect(data['body_length'], cutInString.length);
        expect(data['declared_length'], whole.length);
        expect('${event.breadcrumbs}', isNot(contains('Mañana')));
      },
    );

    test('an HTTP failure keeps its own grouping', () {
      expect(
        PangeaHttpException.fingerprintOf(
          PangeaHttpException(statusCode: 500, method: 'GET', path: '/x'),
        ),
        ['pangea-http', '500', 'GET', '/x'],
      );
    });
  });
}
