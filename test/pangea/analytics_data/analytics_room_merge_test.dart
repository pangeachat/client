import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/services.dart';

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_storage/get_storage.dart';
import 'package:http/http.dart' as http;
import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/analytics/client_analytics_extension.dart';
import 'package:fluffychat/features/analytics/constructs_model.dart';
import 'package:fluffychat/features/analytics_data/analytics_status_room_extension.dart';
import 'package:fluffychat/features/languages/language_model.dart';
import 'package:fluffychat/pangea/common/constants/model_keys.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_room_types.dart';
import '../get_test_client.dart';
import 'analytics_fixtures.dart';

const _keptRoomId = '!kept:fakeServer.notExisting';
const _duplicateRoomId = '!duplicate:fakeServer.notExisting';
final _spanish = LanguageModel(langCode: testLang, displayName: 'Spanish');

/// A homeserver holding a duplicate analytics room's construct events. It
/// records what is sent to the kept room and which rooms are marked merged,
/// and answers everything else as [FakeMatrixApi] does.
class _MergeServer extends http.BaseClient {
  _MergeServer(this.duplicateRoomEvents);

  /// Newest first, as the server returns them.
  final List<Map<String, dynamic>> duplicateRoomEvents;
  final FakeMatrixApi _fallback = FakeMatrixApi();

  /// The uses of every construct event sent to the kept room.
  final List<dynamic> sentUses = [];
  final List<String> roomsMarkedMerged = [];

  /// The history read, counted from 1, that the server refuses.
  int? refusedHistoryRead;
  int _historyReads = 0;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final path = request.url.path;
    if (request.method == 'GET' && path.endsWith('/messages')) {
      return _historyPage(request);
    }
    if (request.method != 'PUT') return _fallback.send(request);
    if (path.contains('/send/${PangeaEventTypes.construct}/')) {
      final content = jsonDecode((request as http.Request).body) as Map;
      sentUses.addAll(content['uses'] as List);
      return _json(200, {'event_id': '\$sent${sentUses.length}'});
    }
    if (path.contains('/state/${PangeaEventTypes.analyticsStatus}')) {
      final segments = request.url.pathSegments;
      roomsMarkedMerged.add(segments[segments.indexOf('rooms') + 1]);
      return _json(200, {'event_id': '\$status'});
    }
    return _fallback.send(request);
  }

  http.StreamedResponse _historyPage(http.BaseRequest request) {
    if (++_historyReads == refusedHistoryRead) {
      return _json(500, {'errcode': 'M_UNKNOWN', 'error': 'refused'});
    }
    final query = request.url.queryParameters;
    final events =
        request.url.path.contains(Uri.encodeComponent(_duplicateRoomId))
        ? duplicateRoomEvents
        : const <Map<String, dynamic>>[];
    final from = int.parse(query['from'] ?? '0');
    final end = min(from + int.parse(query['limit']!), events.length);
    return _json(200, {
      'start': '$from',
      'chunk': events.sublist(min(from, events.length), end),
      if (end < events.length) 'end': '$end',
    });
  }

  http.StreamedResponse _json(int status, Map<String, dynamic> body) =>
      http.StreamedResponse(
        Stream.value(utf8.encode(jsonEncode(body))),
        status,
        headers: {'content-type': 'application/json'},
      );
}

/// client#10367: the merge read a duplicate room through the same limit as a
/// new device, copied what it got and marked the room merged.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const eventCount = 1050;
  late _MergeServer server;
  late Client client;

  setUpAll(() async {
    final tempDir = await Directory.systemTemp.createTemp('analytics_merge');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (m) async => tempDir.path,
        );
    await GetStorage.init('env_override');
    dotenv.testLoad();
  });

  Room analyticsRoom(String id, {required DateTime createdAt}) {
    final room = Room(id: id, client: client, membership: Membership.join);
    room.setState(
      Event(
        type: EventTypes.RoomCreate,
        content: {
          'type': PangeaRoomTypes.analytics,
          ModelKey.langCode: testLang,
        },
        senderId: client.userID!,
        eventId: '\$create$id',
        originServerTs: createdAt,
        stateKey: '',
        room: room,
      ),
    );
    return room;
  }

  setUp(() async {
    server = _MergeServer([
      for (var i = eventCount - 1; i >= 0; i--)
        {
          'type': PangeaEventTypes.construct,
          'event_id': '\$duplicate$i',
          'sender': testUserId,
          'origin_server_ts': at(i).millisecondsSinceEpoch,
          'content': ConstructAnalyticsModel(
            uses: [use(lemma: 'palabra$i', ts: at(i))],
          ).toJson(),
        },
    ]);
    client = await getTestClient(httpClient: server);
    client.rooms
      ..add(analyticsRoom(_keptRoomId, createdAt: at(0)))
      ..add(analyticsRoom(_duplicateRoomId, createdAt: at(1)));
  });

  tearDown(() => client.dispose());

  test('a duplicate room with more than 1,000 events is copied in full '
      'before it is marked merged', () async {
    final kept = await client.combineAnalyticsRooms(_spanish);

    expect(kept?.id, _keptRoomId);
    expect(
      {for (final use in server.sentUses) (use as Map)['lemma']},
      {for (var i = 0; i < eventCount; i++) 'palabra$i'},
    );
    expect(server.roomsMarkedMerged, [_duplicateRoomId]);
  });

  test('a duplicate room that could not be read to its start is copied in '
      'no part and stays unmerged', () async {
    server.refusedHistoryRead = 3;

    await client.combineAnalyticsRooms(_spanish);

    expect(server.sentUses, isEmpty);
    expect(server.roomsMarkedMerged, isEmpty);
    expect(
      client.getRoomById(_duplicateRoomId)!.analyticsStatus.isCanonical,
      isTrue,
    );
  });
}
