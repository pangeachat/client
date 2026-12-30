import 'dart:convert';

import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:matrix/matrix.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:fluffychat/features/authentication/delete_account_exception.dart';
import 'package:fluffychat/features/authentication/delete_account_extension.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/network/pangea_http_exception.dart';
import 'package:fluffychat/routes/chat/chat_details/delete_room_extension.dart';
import 'package:fluffychat/utils/localized_exception_extension.dart';
import 'get_test_client.dart';

/// Answers the two delete endpoints with [status] and [body], and records
/// nothing else: every other request is [FakeMatrixApi]'s.
class _Server extends http.BaseClient {
  final _matrix = FakeMatrixApi();
  int status = 200;
  String body = '{}';

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (!request.url.path.contains('/pangea/v1/delete_')) {
      return _matrix.send(request);
    }
    // No `request:`, so an error that names the endpoint read it off the
    // request the caller built.
    return http.StreamedResponse(Stream.value(utf8.encode(body)), status);
  }
}

const _errorPage = '<html><h1>502 Bad Gateway</h1></html>';

/// A refused or failed delete call reaches the caller typed, whatever the body.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _Server server;
  late Client client;

  setUpAll(sqfliteFfiInit);

  setUp(() async {
    server = _Server();
    client = await getTestClient(httpClient: server);
  });

  tearDown(() => client.dispose(closeDatabase: true));

  Future<DeleteAccountException> failedAccountDeletion() async {
    try {
      await client.deleteAccount();
    } on DeleteAccountException catch (e) {
      return e;
    }
    fail('the deletion succeeded');
  }

  group('deleting an account', () {
    test(
      'an error page that is not JSON is a DeleteAccountException',
      () async {
        server
          ..status = 502
          ..body = _errorPage;
        final error = await failedAccountDeletion();
        expect(error.statusCode, 502);
        expect(error.serverMessage, isNull);
        expect(error.error, DeleteAccountError.P_UNKNOWN);
        expect(error.toString(), 'DeleteAccountException: 502 P_UNKNOWN');
      },
    );

    test('JSON that is not an object is a DeleteAccountException', () async {
      server
        ..status = 500
        ..body = '"down"';
      expect((await failedAccountDeletion()).serverMessage, isNull);
    });

    test("the server's own error is kept", () async {
      server
        ..status = 429
        ..body = '{"error": "Too many requests"}';
      final error = await failedAccountDeletion();
      expect(error.statusCode, 429);
      expect(error.error, DeleteAccountError.P_LIMIT_EXCEEDED);
    });

    testWidgets('an error page reads as the generic sentence in the app '
        "language, and the server's sentence is shown when there is one", (
      tester,
    ) async {
      late BuildContext context;
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: Builder(
            builder: (c) {
              context = c;
              return const SizedBox();
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        DeleteAccountException.fromBody(
          502,
          utf8.encode(_errorPage),
        ).toLocalizedString(context),
        L10n.of(context).oopsSomethingWentWrong,
      );
      expect(
        DeleteAccountException.fromBody(
          400,
          utf8.encode('{"error": "Can only delete local users"}'),
        ).toLocalizedString(context),
        'Can only delete local users',
      );
    });
  });

  group('deleting a room', () {
    Future<void> deleteRoom() =>
        Room(id: '!room:fakeServer.notExisting', client: client).delete();

    test('a refusal names its status and endpoint', () async {
      server
        ..status = 403
        ..body = '{"error": "Forbidden. Not a member of the room"}';
      await expectLater(
        deleteRoom(),
        throwsA(
          isA<PangeaHttpException>()
              .having((e) => e.statusCode, 'statusCode', 403)
              .having((e) => e.method, 'method', 'POST')
              .having(
                (e) => e.path,
                'path',
                '/_synapse/client/pangea/v1/delete_room',
              ),
        ),
      );
    });

    test('an error page that is not JSON keeps its status', () async {
      server
        ..status = 502
        ..body = _errorPage;
      await expectLater(
        deleteRoom(),
        throwsA(
          isA<PangeaHttpException>().having(
            (e) => e.statusCode,
            'statusCode',
            502,
          ),
        ),
      );
    });
  });
}
