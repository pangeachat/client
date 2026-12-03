import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_storage/get_storage.dart';
import 'package:http/http.dart' as http;
import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/analytics/construct_identifier.dart';
import 'package:fluffychat/features/analytics/construct_type_enum.dart';
import 'package:fluffychat/features/analytics_data/analytics_data_service.dart';
import 'package:fluffychat/features/analytics_data/analytics_database.dart';
import 'package:fluffychat/features/analytics_data/analytics_update_service.dart';
import 'package:fluffychat/features/connection_status/connection_status_controller.dart';
import 'package:fluffychat/features/dosage/dosage_audio_buffer.dart';
import 'package:fluffychat/features/dosage/dosage_engagement_tracker.dart';
import 'package:fluffychat/features/languages/language_model.dart';
import 'package:fluffychat/pangea/lemmas/user_lemma_info_extension.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';
import 'package:fluffychat/widgets/matrix.dart';
import '../fake_pangea_controller.dart';
import '../get_test_client.dart';
import 'analytics_fixtures.dart';

/// A new learner has no analytics room until something needs one, and two
/// things can need it at once, such as two emojis chosen in quick succession.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final es = LanguageModel(langCode: testLang, displayName: 'Spanish');

  setUpAll(() async {
    final tempDir = await Directory.systemTemp.createTemp('first_room');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (_) async => tempDir.path,
        );
    await GetStorage.init('env_override');
    dotenv.testLoad(mergeWith: {'BOT_NAME': 'pangeabot'});
  });

  test('two callers that find no room make one', () async {
    final server = _Server();
    final client = await getTestClient(httpClient: server);
    addTearDown(client.dispose);
    // The lookup waits for a first sync, whose fixture rooms are not wanted.
    if (client.prevBatch == null) {
      await client.oneShotSync();
      client.rooms.clear();
    }
    final service = AnalyticsDataService(
      client,
      databaseBuilder: (_) => Completer<AnalyticsDatabase>().future,
    );

    unawaited(service.getAnalyticsRoom(es));
    unawaited(service.getAnalyticsRoom(es));
    await pumpEventQueue();

    expect(server.roomsRequested, 1);
  });

  test('the last emoji chosen for a word is the one kept', () async {
    final server = _Server();
    final client = await getTestClient(httpClient: server);
    addTearDown(client.dispose);
    final room = ownAnalyticsRoom(client);
    client.rooms.add(room);
    server.room = room;
    MatrixState.pangeaController = FakePangeaController(
      userL2: es,
      client: client,
    );
    final service = AnalyticsUpdateService(
      _RoomDataService(room),
      tracker: DosageEngagementTracker(),
      audioBuffer: DosageAudioBuffer(),
      connectionStatus: ValueNotifier(ConnectionStatus.connected),
    );
    final word = ConstructIdentifier(
      lemma: 'biblioteca',
      type: ConstructTypeEnum.vocab,
      category: 'noun',
    );

    final choices = [
      service.setLemmaInfo(word, emoji: '🏫'),
      service.setLemmaInfo(word, emoji: '📚'),
    ];
    await pumpEventQueue();
    server.slowFirstWrite.complete();
    await Future.wait(choices);

    expect(room.getUserSetLemmaInfo(word).emojis, ['📚']);
  });
}

/// A homeserver that never finishes making a room, and is slower with the first
/// emoji it is sent than with the next.
class _Server extends http.BaseClient {
  final FakeMatrixApi _fallback = FakeMatrixApi();
  final Completer<void> slowFirstWrite = Completer<void>();
  int roomsRequested = 0;
  int _writes = 0;

  late Room room;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (request.url.path.endsWith('/createRoom')) {
      roomsRequested++;
      return Completer<http.StreamedResponse>().future;
    }
    if (!request.url.path.contains(PangeaEventTypes.userSetLemmaInfo)) {
      return _fallback.send(request);
    }

    _writes++;
    if (_writes == 1) await slowFirstWrite.future;
    _store(
      request.url.pathSegments.last,
      jsonDecode((request as http.Request).body) as Map<String, dynamic>,
    );
    return http.StreamedResponse(
      Stream.value(utf8.encode(jsonEncode({'event_id': '\$$_writes'}))),
      200,
      headers: {'content-type': 'application/json'},
    );
  }

  /// Stores the write and syncs it back.
  void _store(String stateKey, Map<String, dynamic> content) {
    final state = Event(
      type: PangeaEventTypes.userSetLemmaInfo,
      content: content,
      senderId: room.client.userID!,
      eventId: '\$lemma$_writes',
      originServerTs: t0,
      stateKey: stateKey,
      room: room,
    );
    room.setState(state);
    room.client.onRoomState.add((roomId: room.id, state: state));
  }
}

/// The account's analytics service, reduced to its room.
class _RoomDataService implements AnalyticsDataService {
  _RoomDataService(this._room);

  final Room _room;

  @override
  Future<Room?> getAnalyticsRoom(LanguageModel lang) async => _room;

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}
