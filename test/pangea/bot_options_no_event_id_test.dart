import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:matrix/matrix.dart';
import 'package:sentry_flutter/sentry_flutter.dart' show SentryLevel;

import 'package:fluffychat/features/bot/bot_options_model.dart';
import 'package:fluffychat/features/bot/bot_room_extension.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';
import 'get_test_client.dart';
import 'sentry_capture_harness.dart';

/// Answers the bot options state write with 200 and a body that has no
/// `event_id`; everything else goes to [FakeMatrixApi].
class _NoEventIdServer extends http.BaseClient {
  final http.Client _matrix = FakeMatrixApi();
  int stateWrites = 0;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    final path = Uri.decodeComponent(request.url.path);
    if (request.method == 'PUT' &&
        path.contains('/state/${PangeaEventTypes.botOptions}')) {
      stateWrites++;
      return Future.value(
        http.StreamedResponse(
          Stream.value(utf8.encode(jsonEncode({}))),
          200,
          headers: {'content-type': 'application/json'},
        ),
      );
    }
    return _matrix.send(request);
  }
}

/// CLIENT-F93: a homeserver answered the bot options write with 200 and no
/// `event_id`. The SDK's read of the id threw a TypeError, and setBotOptions
/// retried the accepted write three more times, reporting a bare TypeError on
/// each attempt.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late SentryCaptureHarness sentry;
  late Client client;
  late _NoEventIdServer server;

  setUp(() async {
    sentry = SentryCaptureHarness();
    await sentry.init();
    server = _NoEventIdServer();
    client = await getTestClient(name: 'no event id', httpClient: server);
  });

  tearDown(() async {
    await client.dispose();
    await sentry.close();
  });

  test('one report naming the write, and no retry', () async {
    final roomId = '!bot:fakeServer.notExisting';
    await client.handleSync(
      SyncUpdate(
        nextBatch: 'b1',
        rooms: RoomsUpdate(
          join: {
            roomId: JoinedRoomUpdate(
              state: [
                MatrixEvent(
                  type: EventTypes.RoomCreate,
                  content: {'room_version': '11'},
                  stateKey: '',
                  senderId: client.userID!,
                  eventId: '\$create',
                  originServerTs: DateTime.now(),
                ),
                MatrixEvent(
                  type: EventTypes.RoomMember,
                  content: {'membership': 'join'},
                  stateKey: client.userID!,
                  senderId: client.userID!,
                  eventId: '\$member',
                  originServerTs: DateTime.now(),
                ),
              ],
            ),
          },
        ),
      ),
    );
    final room = client.getRoomById(roomId)!;
    expect(room.canChangeStateEvent(PangeaEventTypes.botOptions), isTrue);

    late Future<void> write;
    final event = await sentry.capture(() {
      write = room.setBotOptions(BotOptionsModel(targetLanguage: 'es'));
    });
    await write.timeout(const Duration(seconds: 2));

    expect(server.stateWrites, 1);
    expect(event.throwable, isA<StateWriteWithoutEventIdException>());
    expect(
      event.throwable.toString(),
      'StateWriteWithoutEventIdException: 200 without event_id for '
      '${PangeaEventTypes.botOptions}',
    );
    expect(event.level, SentryLevel.error);
  });
}
