import 'dart:convert';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:matrix/matrix.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/chat/calls/active_call.dart';
import 'package:fluffychat/routes/chat/calls/call_panel.dart';
import 'package:fluffychat/routes/chat/calls/call_service.dart';
import 'package:fluffychat/routes/chat/calls/call_token_repo.dart';

import '../../pangea/calls/active_call_fixture.dart'
    show FakeCapture, FakeMedia, FakeRoster, Trace;

const _refusal = {
  'errcode': 'M_FORBIDDEN',
  'error': 'Forbidden',
  'org.pangea.control': 'outside.calls',
  'org.pangea.control_by': 'them',
};

class _RefusesMembership extends http.BaseClient {
  final _inner = FakeMatrixApi();
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    if (request.method == 'PUT' &&
        request.url.path.contains('/state/${EventTypes.GroupCallMember}')) {
      return Future.value(
        http.StreamedResponse(
          Stream.value(utf8.encode(jsonEncode(_refusal))),
          403,
          headers: {'content-type': 'application/json'},
        ),
      );
    }
    return _inner.send(request);
  }
}

class _RealAnnounce extends CallService {
  _RealAnnounce(super.client);
  @override
  Future<CallToken> join(Room room) async {
    adoptSessionForTest(
      GroupCallSession(
        client: client,
        room: room,
        voip: voip,
        backend: LiveKitBackend(
          livekitServiceUrl: 'http://sfu:7980',
          livekitAlias: 'alias',
          e2eeEnabled: false,
        ),
        groupCallId: room.id,
        application: 'm.call',
        scope: 'm.room',
      ),
    );
    return const CallToken(jwt: 'jwt', url: 'ws://sfu');
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(sqfliteFfiInit);

  // The refusal travels through the SDK's real membership write
  // (GroupCallSession.enter -> setFamedlyCallMemberEvent), CallService's real
  // announce and ActiveCall's real failure path; only the network and the
  // media are stand-ins. Whatever wraps the error on the way must leave the
  // screen able to say why the call was refused.
  test('a call whose membership Synapse refuses shows the refusal', () async {
    final client = Client(
      'call-refusal-path',
      httpClient: _RefusesMembership(),
      database: await MatrixSdkDatabase.init(
        'call-refusal-path',
        database: await databaseFactoryFfi.openDatabase(':memory:'),
        sqfliteFactory: databaseFactoryFfi,
      ),
    );
    await client.login(
      LoginType.mLoginPassword,
      token: 'abcd',
      identifier: AuthenticationUserIdentifier(
        user: '@test:fakeServer.notExisting',
      ),
      deviceId: 'GHTYAJCE',
    );
    final trace = Trace();
    final calls = _RealAnnounce(client);
    final media = FakeMedia(trace);
    media.fakeRoster = FakeRoster(
      room: media.room,
      myUserId: client.userID!,
      trace: trace,
    );
    final call = ActiveCall(
      calls: calls,
      media: media,
      capture: FakeCapture(trace),
    );
    await call.start(
      Room(id: '!dm:fakeServer.notExisting', client: client),
      video: false,
    );
    expect(call.outcome, CallOutcome.failed);
    final l10n = await lookupL10n(const Locale('en'));
    expect(
      callFailureLine(l10n, call.error, viewer: client.userID),
      l10n.protectedRefusedTheirCalls,
      reason: 'not the generic "Could not connect the call"',
    );
  });
}
