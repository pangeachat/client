import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:matrix/matrix.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:fluffychat/features/room_summaries/activity_session_previews_extension.dart';

/// The query the space-scoped session read sends (synapse-pangea-chat
/// activity_session_previews): the map asks for live sessions only; the
/// start page, scoped to one activity, asks for every session.
void main() {
  late List<http.BaseRequest> sent;

  setUpAll(sqfliteFfiInit);
  setUp(() => sent = []);

  Future<Client> client() async {
    final client = Client(
      'activity-session-previews-test',
      httpClient: MockClient((request) async {
        sent.add(request);
        return http.Response(jsonEncode({'rooms': {}}), 200);
      }),
      database: await MatrixSdkDatabase.init(
        'activity-session-previews-test',
        database: await databaseFactoryFfi.openDatabase(':memory:'),
        sqfliteFactory: databaseFactoryFfi,
      ),
    );
    client.homeserver = Uri.parse('http://localhost:8008');
    client.accessToken = 'token';
    return client;
  }

  test('live asks for live sessions only', () async {
    final c = await client();
    await c.loadActivitySessionPreviews(
      ['!a:x', '!b:x'],
      live: true,
      l1Code: null,
    );
    expect(
      sent.single.url.path,
      '/_synapse/client/pangea/v1/activity_session_previews',
    );
    expect(sent.single.url.queryParameters, {
      'rooms': '!a:x,!b:x',
      'live': 'true',
    });
  });

  test(
    'without live, every session; the activity scope passes through',
    () async {
      final c = await client();
      await c.loadActivitySessionPreviews(
        ['!a:x'],
        activityId: 'act',
        l1Code: null,
      );
      expect(sent.single.url.queryParameters, {
        'rooms': '!a:x',
        'activity': 'act',
      });
    },
  );
}
