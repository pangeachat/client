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
import 'package:fluffychat/features/analytics_data/analytics_update_service.dart';
import 'package:fluffychat/features/connection_status/connection_status_controller.dart';
import 'package:fluffychat/features/dosage/dosage_audio_buffer.dart';
import 'package:fluffychat/features/dosage/dosage_engagement_tracker.dart';
import 'package:fluffychat/features/languages/language_model.dart';
import 'package:fluffychat/pangea/lemmas/user_lemma_info_extension.dart';
import 'package:fluffychat/pangea/lemmas/user_set_lemma_info.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';
import 'package:fluffychat/widgets/matrix.dart';
import '../fake_pangea_controller.dart';
import '../get_test_client.dart';
import 'analytics_fixtures.dart';

/// The emoji a learner chooses for a word is state in their analytics room.
/// Saves for a word run one after another, so that the last choice is kept.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final es = LanguageModel(langCode: testLang, displayName: 'Spanish');
  final word = _word('biblioteca');

  late _Server server;
  late Client client;
  late Room room;

  setUpAll(() async {
    final tempDir = await Directory.systemTemp.createTemp('lemma_info');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (_) async => tempDir.path,
        );
    await GetStorage.init('env_override');
    dotenv.testLoad(mergeWith: {'BOT_NAME': 'pangeabot'});
  });

  setUp(() async {
    server = _Server();
    client = await getTestClient(httpClient: server);
    addTearDown(client.dispose);
    room = ownAnalyticsRoom(client);
    client.rooms.add(room);
    server.room = room;
    MatrixState.pangeaController = FakePangeaController(
      userL2: es,
      client: client,
    );
  });

  AnalyticsUpdateService service(_RoomDataService data) =>
      AnalyticsUpdateService(
        data,
        tracker: DosageEngagementTracker(),
        audioBuffer: DosageAudioBuffer(),
        connectionStatus: ValueNotifier(ConnectionStatus.connected),
      );

  test('the last emoji chosen for a word is the one kept', () async {
    // The first choice reaches the server later than the second does.
    final slow = Completer<void>();
    server.slowWrites.add(slow);
    final saves = service(_RoomDataService((_) => room));

    final choices = [
      saves.setLemmaInfo(word, emoji: '🏫'),
      saves.setLemmaInfo(word, emoji: '📚'),
    ];
    await pumpEventQueue();
    slow.complete();
    await Future.wait(choices);

    expect(room.getUserSetLemmaInfo(word).emojis, ['📚']);
  });

  test('a save ends on its own word\'s event, not another word\'s', () async {
    server.echo = false;
    var saved = false;
    final save = room
        .setUserSetLemmaInfo(word, UserSetLemmaInfo(emojis: ['📚']))
        .then((_) => saved = true);
    await pumpEventQueue();

    server.sync(_word('escuela'), UserSetLemmaInfo(emojis: ['🏫']));
    await pumpEventQueue();
    expect(saved, isFalse);

    server.sync(word, UserSetLemmaInfo(emojis: ['📚']));
    await save;
    expect(saved, isTrue);
  });

  test('a new choice replaces one saved before June 2026', () async {
    // Those were saved under the word's plain key (#6962).
    server._store(word.string, UserSetLemmaInfo(emojis: ['🏫']).toJson());

    await room.setUserSetLemmaInfo(word, UserSetLemmaInfo(emojis: ['📚']));

    expect(room.getUserSetLemmaInfo(word).emojis, ['📚']);
  });

  test(
    'a refused save fails at once, so the next choice is not held up',
    () async {
      server.refuse = true;

      await expectLater(
        room
            .setUserSetLemmaInfo(word, UserSetLemmaInfo(emojis: ['📚']))
            .timeout(const Duration(seconds: 3)),
        throwsA(isA<MatrixException>()),
      );
    },
  );

  test('a failed save is reported when nobody waits for it, and does not stop '
      'the next one', () async {
    var lookups = 0;
    final saves = service(
      _RoomDataService((_) {
        if (++lookups == 1) throw StateError('no analytics room');
        return room;
      }),
    );
    final uncaught = <Object>[];

    await runZonedGuarded(() async {
      unawaited(saves.setLemmaInfo(word, emoji: '🏫'));
      await saves.setLemmaInfo(word, emoji: '📚');
      await pumpEventQueue();
    }, (e, _) => uncaught.add(e));

    expect(uncaught, [isA<StateError>()]);
    expect(room.getUserSetLemmaInfo(word).emojis, ['📚']);
  });

  test(
    'a queued save goes to the room of the language it was made in',
    () async {
      final slow = Completer<void>();
      server.slowWrites.add(slow);
      final languages = <String>[];
      final saves = service(
        _RoomDataService((lang) {
          languages.add(lang.langCodeShort);
          return room;
        }),
      );

      final choices = [
        saves.setLemmaInfo(word, emoji: '🏫'),
        saves.setLemmaInfo(word, emoji: '📚'),
      ];
      await pumpEventQueue();
      MatrixState.pangeaController = FakePangeaController(
        userL2: LanguageModel(langCode: 'fr', displayName: 'French'),
        client: client,
      );
      slow.complete();
      await Future.wait(choices);

      expect(languages, [testLang, testLang]);
    },
  );
}

ConstructIdentifier _word(String lemma) => ConstructIdentifier(
  lemma: lemma,
  type: ConstructTypeEnum.vocab,
  category: 'noun',
);

/// A homeserver that stores the emojis it is sent and syncs them back.
class _Server extends http.BaseClient {
  final FakeMatrixApi _fallback = FakeMatrixApi();

  /// Holds back the writes in the order they are sent, one completer each.
  final List<Completer<void>> slowWrites = [];
  bool refuse = false;

  /// Whether a stored write syncs back by itself.
  bool echo = true;

  late Room room;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (!request.url.path.contains(PangeaEventTypes.userSetLemmaInfo)) {
      return _fallback.send(request);
    }
    final slow = slowWrites.isEmpty ? null : slowWrites.removeAt(0);
    await slow?.future;
    if (refuse) {
      return _json(403, {'errcode': 'M_FORBIDDEN', 'error': 'refused'});
    }
    if (echo) {
      _store(
        request.url.pathSegments.last,
        jsonDecode((request as http.Request).body) as Map<String, dynamic>,
      );
    }
    return _json(200, {'event_id': '\$lemma'});
  }

  void sync(ConstructIdentifier word, UserSetLemmaInfo info) =>
      _store(word.escapedString, info.toJson());

  void _store(String stateKey, Map<String, dynamic> content) {
    final state = Event(
      type: PangeaEventTypes.userSetLemmaInfo,
      content: content,
      senderId: room.client.userID!,
      eventId: '\$lemma-$stateKey-${content['emojis']}',
      originServerTs: t0,
      stateKey: stateKey,
      room: room,
    );
    room.setState(state);
    room.client.onRoomState.add((roomId: room.id, state: state));
  }

  http.StreamedResponse _json(int status, Map<String, dynamic> body) =>
      http.StreamedResponse(
        Stream.value(utf8.encode(jsonEncode(body))),
        status,
        headers: {'content-type': 'application/json'},
      );
}

/// The account's analytics service, reduced to finding its room.
class _RoomDataService implements AnalyticsDataService {
  _RoomDataService(this._roomFor);

  final Room Function(LanguageModel lang) _roomFor;

  @override
  Future<Room?> getAnalyticsRoom(LanguageModel lang) async => _roomFor(lang);

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}
