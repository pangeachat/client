import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:matrix/matrix.dart';

import 'package:fluffychat/pangea/common/constants/default_power_level.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/pangea/extensions/pangea_room_extension.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';
import 'get_test_client.dart';
import 'sentry_capture_harness.dart';

/// #10191: a Pangea event's content holds what the learner wrote or said (a
/// transcript, a translation). When the send fails, the report names the
/// event and the room, and replaces that text with its length.

const _roomId = '!refusing:fakeServer.notExisting';
const _secret = 'what I said about my weekend';

/// Refuses every event send with a 403, which the SDK does not retry;
/// everything else goes to the fake.
class _RefusingHomeserver extends http.BaseClient {
  final _fake = FakeMatrixApi();

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    if (request.method != 'PUT' || !request.url.path.contains('/send/')) {
      return _fake.send(request);
    }
    final body = jsonEncode({'errcode': 'M_FORBIDDEN', 'error': 'refused'});
    return Future.value(
      http.StreamedResponse(
        Stream.value(utf8.encode(body)),
        403,
        headers: {'content-type': 'application/json'},
        request: request,
      ),
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final harness = SentryCaptureHarness();
  late Client client;

  setUp(() async {
    await harness.init();
    client = await getTestClient(httpClient: _RefusingHomeserver());
  });

  tearDown(() async {
    ErrorHandler.resetReportedOnceKeysForTest();
    await client.dispose();
    await harness.close();
  });

  test('a failed send reports without the learner text', () async {
    final room = Room(id: _roomId, client: client);
    room.setState(
      Event(
        type: EventTypes.RoomPowerLevels,
        content: RoomDefaults.defaultPowerLevelsContent(),
        stateKey: '',
        senderId: client.userID!,
        eventId: r'$powerLevels',
        originServerTs: DateTime.now(),
        room: room,
      ),
    );
    client.rooms.add(room);

    final event = await harness.capture(
      () => room.sendPangeaEvent(
        content: {'translation': _secret, 'lang_code': 'en'},
        parentEventId: r'$parent:fakeServer.notExisting',
        type: PangeaEventTypes.sttTranslation,
      ),
    );

    final reported = jsonEncode(event.toJson());
    expect(reported, isNot(contains(_secret)));
    expect(reported, contains('<redacted, ${_secret.length} chars>'));
    expect(reported, contains('"lang_code":"en"'));
  });
}
