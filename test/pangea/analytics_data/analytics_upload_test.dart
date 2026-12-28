import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_storage/get_storage.dart';
import 'package:http/http.dart' as http;
import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/analytics/constructs_model.dart';
import 'package:fluffychat/features/analytics/listening_exposure_buffer.dart';
import 'package:fluffychat/features/analytics/packed_construct_event.dart';
import 'package:fluffychat/features/analytics_data/analytics_data_service.dart';
import 'package:fluffychat/features/analytics_data/analytics_update_service.dart';
import 'package:fluffychat/features/analytics_data/server_event_arrivals.dart';
import 'package:fluffychat/features/analytics_data/unfinished_upload.dart';
import 'package:fluffychat/features/connection_status/connection_status_controller.dart';
import 'package:fluffychat/features/dosage/dosage_audio_buffer.dart';
import 'package:fluffychat/features/dosage/dosage_audio_entry.dart';
import 'package:fluffychat/features/dosage/dosage_engagement_tracker.dart';
import 'package:fluffychat/features/languages/language_model.dart';
import 'package:fluffychat/features/user/user_controller.dart';
import 'package:fluffychat/pangea/common/controllers/pangea_controller.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/pangea/common/utils/suspension_gate.dart';
import 'package:fluffychat/pangea/extensions/pangea_room_extension.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';
import 'package:fluffychat/widgets/matrix.dart';
import '../get_test_client.dart';
import 'analytics_fixtures.dart';

const _analyticsRoomId = '!analytics:fakeServer.notExisting';
final _spanish = LanguageModel(langCode: testLang, displayName: 'Spanish');

/// A homeserver that answers analytics sends from a script and everything
/// else as [FakeMatrixApi] does. An accepted send's server copy is synced
/// back before the send returns, as can happen on a real server, unless
/// [syncCopies] is off.
class _ConstructSendServer extends http.BaseClient {
  _ConstructSendServer(this.accepts);

  /// Whether each construct send, in order, is accepted.
  final List<bool> accepts;
  final FakeMatrixApi _fallback = FakeMatrixApi();
  final List<List<dynamic>> sentUses = [];

  /// The room each construct send, in order, was sent to.
  final List<String> sentRoomIds = [];
  late Client client;
  bool syncCopies = true;

  /// When set, the next construct send waits for it before answering.
  Completer<void>? holdNextSend;

  /// When set, the next construct send is accepted but answered as refused, as
  /// a send whose response never arrived looks to the app.
  bool loseNextResponse = false;

  /// The accepted construct events, newest first, and the room of each.
  final List<({String roomId, Map<String, dynamic> event})> accepted = [];

  /// How many times the app read a room's events back.
  int reads = 0;

  /// One event per page, so that every read of more than one is paged.
  http.StreamedResponse _messages(http.BaseRequest request) {
    reads++;
    final segments = request.url.pathSegments;
    final roomId = segments[segments.indexOf('rooms') + 1];
    final events = accepted.where((e) => e.roomId == roomId).toList();
    final from = int.parse(request.url.queryParameters['from'] ?? '0');
    return _json(200, {
      'start': '$from',
      'chunk': [if (from < events.length) events[from].event],
      if (from + 1 < events.length) 'end': '${from + 1}',
    });
  }

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final isConstructSend =
        request.method == 'PUT' &&
        request.url.path.contains('/send/${PangeaEventTypes.construct}/');
    if (request.method == 'GET' && request.url.path.endsWith('/messages')) {
      return _messages(request);
    }
    if (!isConstructSend) return _fallback.send(request);

    final segments = request.url.pathSegments;
    final roomId = segments[segments.indexOf('rooms') + 1];
    sentRoomIds.add(roomId);
    final content = jsonDecode((request as http.Request).body) as Map;
    sentUses.add(content['uses'] as List);
    final hold = holdNextSend;
    holdNextSend = null;
    if (hold != null) await hold.future;
    if (!accepts[sentUses.length - 1]) {
      return _json(400, {'errcode': 'M_UNKNOWN', 'error': 'refused'});
    }
    final eventId = '\$construct${sentUses.length}';
    accepted.insert(0, (
      roomId: roomId,
      event: {
        'type': PangeaEventTypes.construct,
        'content': content,
        'sender': testUserId,
        'event_id': eventId,
        'origin_server_ts': DateTime.now().millisecondsSinceEpoch,
      },
    ));
    if (loseNextResponse) {
      loseNextResponse = false;
      return _json(400, {'errcode': 'M_UNKNOWN', 'error': 'lost'});
    }
    if (syncCopies) syncServerCopy(eventId, roomId: roomId);
    return _json(200, {'event_id': eventId});
  }

  void syncServerCopy(String eventId, {String roomId = _analyticsRoomId}) =>
      client.onSync.add(
        SyncUpdate(
          nextBatch: 'next',
          rooms: RoomsUpdate(
            join: {
              roomId: JoinedRoomUpdate(
                timeline: TimelineUpdate(
                  events: [
                    MatrixEvent(
                      type: PangeaEventTypes.construct,
                      content: {},
                      senderId: testUserId,
                      eventId: eventId,
                      originServerTs: DateTime.now(),
                    ),
                  ],
                ),
              ),
            },
          ),
        ),
      );

  http.StreamedResponse _json(int status, Map<String, dynamic> body) =>
      http.StreamedResponse(
        Stream.value(utf8.encode(jsonEncode(body))),
        status,
        headers: {'content-type': 'application/json'},
      );
}

/// A local store holding [batches] for the L2 ([testLang]), whose analytics
/// room is [room], and [otherBatches] for other languages, of which only those
/// in [otherRooms] already have a room.
class _FakeDataService implements AnalyticsDataService {
  _FakeDataService(
    this.room,
    Map<String, List<OneConstructUse>> batches, {
    Map<String, Map<String, List<OneConstructUse>>> otherBatches = const {},
    this.otherRooms = const {},
  }) : batches = {
         testLang: Map.of(batches),
         for (final entry in otherBatches.entries)
           entry.key: Map.of(entry.value),
       };

  final Room room;
  final Map<String, Room> otherRooms;

  /// Pending batches by language, then by storage key.
  final Map<String, Map<String, List<OneConstructUse>>> batches;
  final List<String> clearedKeys = [];
  final Map<String, List<OneConstructUse>> trimmedBatches = {};

  /// The languages a room was created for.
  final List<String> createdRoomsFor = [];

  final Map<String, UnfinishedUpload> unfinishedUploads = {};

  @override
  Future<UnfinishedUpload?> getUnfinishedUpload(String language) async =>
      unfinishedUploads[language];

  @override
  Future<bool> hasUnfinishedUpload() async => unfinishedUploads.isNotEmpty;

  @override
  Future<void> saveUnfinishedUpload(
    String language,
    UnfinishedUpload upload,
  ) async => unfinishedUploads[language] = upload;

  /// What the next run of the app finds if this one closes now.
  _FakeDataService reopened() => _FakeDataService(
    room,
    batches[testLang]!,
    otherBatches: {...batches}..remove(testLang),
    otherRooms: otherRooms,
  )..unfinishedUploads.addAll(unfinishedUploads);

  /// When set, looking up the L2's room throws.
  bool l2RoomFails = false;

  /// When set, storing audio entries throws.
  bool audioStoreFails = false;

  /// When set, storing audio entries waits for it.
  Completer<void>? holdAudioStore;

  @override
  String? get accountUserId => testUserId;

  @override
  bool get isLogged => true;

  @override
  Room? getAnalyticsRoomLocal(LanguageModel lang) =>
      lang.langCodeShort == testLang ? room : otherRooms[lang.langCodeShort];

  @override
  Future<Room?> getAnalyticsRoom(LanguageModel lang) async {
    if (l2RoomFails && lang.langCodeShort == testLang) {
      throw Exception('room lookup failed');
    }
    final existing = getAnalyticsRoomLocal(lang);
    if (existing != null) return existing;
    createdRoomsFor.add(lang.langCodeShort);
    return null;
  }

  @override
  Future<Set<String>> getLocalUseLanguages() async =>
      batches.keys.where((language) => batches[language]!.isNotEmpty).toSet();

  @override
  Future<Map<String, List<OneConstructUse>>> getLocalUseBatches(
    String language,
  ) async => Map.of(batches[language] ?? {});

  @override
  Future<void> storeAudioEntries(
    List<OneConstructUse> entries,
    String language,
  ) async {
    await holdAudioStore?.future;
    if (audioStoreFails) throw Exception('store failed');
    batches[language]!['audio${batches[language]!.length}'] = entries;
  }

  @override
  Future<void> clearLocalAnalytics(
    String language,
    Iterable<String> batchKeys, {
    Map<String, List<OneConstructUse>> trimmedBatches = const {},
    UnfinishedUpload? unfinishedUpload,
  }) async {
    if (unfinishedUpload == null) {
      unfinishedUploads.remove(language);
    } else {
      unfinishedUploads[language] = unfinishedUpload;
    }
    clearedKeys.addAll(batchKeys);
    this.trimmedBatches.addAll(trimmedBatches);
    batches[language]?.removeWhere((key, _) => batchKeys.contains(key));
    batches[language]?.addAll(trimmedBatches);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _FakePangeaController implements PangeaController {
  @override
  final UserController userController = _FakeUserController();

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _FakeUserController implements UserController {
  @override
  LanguageModel? get userL2 => _spanish;

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();

  // start() opens the dosage coverage period, which reads env flags backed by
  // GetStorage.
  setUpAll(() async {
    final tempDir = await Directory.systemTemp.createTemp('analytics_upload');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (m) async => tempDir.path,
        );
    await GetStorage.init('env_override');
    dotenv.testLoad();
  });

  late _ConstructSendServer server;
  late Client client;
  late Room room;
  late ValueNotifier<ConnectionStatus> connection;

  Future<void> connect(List<bool> accepts) async {
    server = _ConstructSendServer(accepts);
    client = await getTestClient(httpClient: server);
    server.client = client;
    room = Room(id: _analyticsRoomId, client: client);
    client.rooms.add(room);
    connection = ValueNotifier(ConnectionStatus.connected);
  }

  tearDown(() => client.dispose());

  AnalyticsUpdateService updateService(_FakeDataService data) =>
      AnalyticsUpdateService(
        data,
        tracker: DosageEngagementTracker(),
        audioBuffer: DosageAudioBuffer(),
        connectionStatus: connection,
      );

  /// A use whose JSON is a little over a third of the event size cap, so a
  /// batch of two fills an event on its own.
  OneConstructUse thirdOfCapUse(int i) =>
      use(lemma: '$i${'x' * (PackedConstructEvent.maxBytes ~/ 6)}', ts: at(i));

  group('audio entries', () {
    OneConstructUse entry() => DosageAudioEntry.use(
      id: 'call:one',
      category: DosageAudioEntry.callCategory,
      durMs: 60000,
      ts: at(0),
    )!;

    setUp(ListeningExposureBuffer.debugResetAccounts);
    tearDown(ListeningExposureBuffer.debugResetAccounts);

    test(
      'reach the room on the same flush, with the duration on them',
      () async {
        await connect([true]);
        ListeningExposureBuffer.forAccount(
          testUserId,
        )!.recordAudioEntry(entry());

        await updateService(
          _FakeDataService(room, {}),
        ).sendLocalAnalyticsToAnalyticsRoom(l2Override: _spanish);

        final sent = server.sentUses.single.single as Map;
        expect(sent['useType'], 'aud');
        expect(sent['constructType'], 'g');
        expect(sent['id'], 'call:one');
        expect(sent['durMs'], 60000);
      },
    );

    test('stay held when the local store fails, for the next flush', () async {
      await connect([true]);
      final buffer = ListeningExposureBuffer.forAccount(testUserId)!;
      buffer.recordAudioEntry(entry());
      final data = _FakeDataService(room, {})..audioStoreFails = true;

      await updateService(
        data,
      ).sendLocalAnalyticsToAnalyticsRoom(l2Override: _spanish);

      expect(server.sentUses, isEmpty);
      expect(buffer.drainAudioEntries().map((row) => row.id), ['call:one']);
    });

    test(
      'recorded before the service started go to the store when it does',
      () async {
        await connect([true]);
        MatrixState.pangeaController = _FakePangeaController();
        ListeningExposureBuffer.forAccount(
          testUserId,
        )!.recordAudioEntry(entry());
        final data = _FakeDataService(room, {});

        final service = updateService(data)..start();
        addTearDown(service.dispose);
        await pumpEventQueue();

        expect(data.batches[testLang]!.values.single.single.id, 'call:one');
      },
    );

    test('a flush waits for a store already in progress', () async {
      await connect([true]);
      MatrixState.pangeaController = _FakePangeaController();
      final hold = Completer<void>();
      final data = _FakeDataService(room, {})..holdAudioStore = hold;
      final service = updateService(data)..start();
      addTearDown(service.dispose);
      ListeningExposureBuffer.forAccount(testUserId)!.recordAudioEntry(entry());
      await pumpEventQueue();

      var flushed = false;
      final flush = service
          .sendLocalAnalyticsToAnalyticsRoom(l2Override: _spanish)
          .whenComplete(() => flushed = true);
      await pumpEventQueue();
      expect(flushed, isFalse);

      hold.complete();
      await flush;
      expect(server.sentUses.single.single['id'], 'call:one');
    });

    test('go to the local store as soon as they are recorded', () async {
      await connect([true]);
      MatrixState.pangeaController = _FakePangeaController();
      final data = _FakeDataService(room, {});
      final service = updateService(data)..start();
      addTearDown(service.dispose);

      ListeningExposureBuffer.forAccount(testUserId)!.recordAudioEntry(entry());
      await pumpEventQueue();

      expect(data.batches[testLang]!.values.single.single.id, 'call:one');
    });
  });

  group('a flush clears only what the server accepted', () {
    test('every batch is cleared once the server accepts them', () async {
      await connect([true]);
      final data = _FakeDataService(room, {
        'a': [use(lemma: 'uno', ts: at(0))],
        'b': [use(lemma: 'dos', ts: at(1))],
      });

      await updateService(
        data,
      ).sendLocalAnalyticsToAnalyticsRoom(l2Override: _spanish);

      expect(data.clearedKeys, ['a', 'b']);
    });

    test('a refused upload keeps every batch and leaves no failed copy in the '
        'room', () async {
      await connect([false]);
      final data = _FakeDataService(room, {
        'a': [use(lemma: 'uno', ts: at(0))],
      });

      await updateService(
        data,
      ).sendLocalAnalyticsToAnalyticsRoom(l2Override: _spanish);

      expect(server.sentUses, hasLength(1));
      expect(data.clearedKeys, isEmpty);
      expect(await room.getRoomAnalyticsEvents(), isEmpty);
      expect(
        (await client.database.getEventList(
          room,
        )).where((e) => e.type == PangeaEventTypes.construct),
        isEmpty,
        reason: 'a failed send must not leave a copy that reads as sent',
      );
    });

    test('a partly refused upload clears only the accepted batches', () async {
      await connect([true, false]);
      final data = _FakeDataService(room, {
        'a': [thirdOfCapUse(0), thirdOfCapUse(1)],
        'b': [thirdOfCapUse(2), thirdOfCapUse(3)],
      });

      await updateService(
        data,
      ).sendLocalAnalyticsToAnalyticsRoom(l2Override: _spanish);

      expect(server.sentUses, hasLength(2));
      expect(data.clearedKeys, ['a']);
    });

    test('a batch split across events keeps only the uses the server did not '
        'accept', () async {
      await connect([true, false]);
      final oversized = List.generate(5, thirdOfCapUse);
      final data = _FakeDataService(room, {'a': oversized});

      await updateService(
        data,
      ).sendLocalAnalyticsToAnalyticsRoom(l2Override: _spanish);

      expect(server.sentUses.map((uses) => uses.length), [2, 2]);
      expect(data.clearedKeys, isEmpty);
      expect(data.trimmedBatches, {'a': oversized.sublist(2)});
    });

    test('batches are cleared only after the server copy arrives', () async {
      await connect([true]);
      server.syncCopies = false;
      final data = _FakeDataService(room, {
        'a': [use(lemma: 'uno', ts: at(0))],
      });

      final flush = updateService(
        data,
      ).sendLocalAnalyticsToAnalyticsRoom(l2Override: _spanish);
      await pumpEventQueue();
      expect(server.sentUses, hasLength(1));
      expect(data.clearedKeys, isEmpty);

      server.syncServerCopy('\$construct1');
      await flush;
      expect(data.clearedKeys, ['a']);
    });
  });

  group('an upload the server accepted but the app never finished', () {
    /// Sends [data]'s batches and closes the app before the server's copy
    /// arrives; returns what the next run finds.
    Future<_FakeDataService> closeDuringUpload(_FakeDataService data) async {
      server.syncCopies = false;
      final flush = updateService(
        data,
      ).sendLocalAnalyticsToAnalyticsRoom(l2Override: _spanish);
      await pumpEventQueue();
      expect(data.clearedKeys, isEmpty);
      final next = data.reopened();
      // Lets the closed run's flush end, so that no timer outlives the test.
      server.syncServerCopy('\$construct${server.sentUses.length}');
      await flush;
      server.syncCopies = true;
      return next;
    }

    test('is not sent again, and new uses are', () async {
      await connect([true, true]);
      final next = await closeDuringUpload(
        _FakeDataService(room, {
          'a': [use(lemma: 'uno', ts: at(0))],
          'b': [use(lemma: 'dos', ts: at(1))],
        }),
      );
      next.batches[testLang]!['c'] = [use(lemma: 'tres', ts: at(2))];

      await updateService(
        next,
      ).sendLocalAnalyticsToAnalyticsRoom(l2Override: _spanish);

      expect(server.sentUses.last.map((use) => use['lemma']), ['tres']);
      expect(next.batches[testLang], isEmpty);
      expect(next.unfinishedUploads, isEmpty);
    });

    test('is cleared as soon as the app starts again', () async {
      await connect([true]);
      MatrixState.pangeaController = _FakePangeaController();
      final next = await closeDuringUpload(
        _FakeDataService(room, {
          'a': [use(lemma: 'uno', ts: at(0))],
        }),
      );

      final service = updateService(next)..start();
      addTearDown(service.dispose);
      await pumpEventQueue();

      expect(server.sentUses, hasLength(1));
      expect(next.clearedKeys, ['a']);
    });

    test('keeps an audio entry from being sent again', () async {
      await connect([true]);
      final next = await closeDuringUpload(
        _FakeDataService(room, {
          'a': [
            DosageAudioEntry.use(
              id: 'call:one',
              category: DosageAudioEntry.callCategory,
              durMs: 60000,
              ts: at(0),
            )!,
          ],
        }),
      );

      await updateService(
        next,
      ).sendLocalAnalyticsToAnalyticsRoom(l2Override: _spanish);

      expect(server.sentUses, hasLength(1));
    });

    test('is not sent again when only its response was lost', () async {
      await connect([true]);
      server.loseNextResponse = true;
      final data = _FakeDataService(room, {
        'a': [use(lemma: 'uno', ts: at(0))],
      });
      final service = updateService(data);

      await service.sendLocalAnalyticsToAnalyticsRoom(l2Override: _spanish);
      expect(data.clearedKeys, isEmpty);
      await service.sendLocalAnalyticsToAnalyticsRoom(l2Override: _spanish);

      expect(server.sentUses, hasLength(1));
      expect(data.clearedKeys, ['a']);
    });

    test('sends only the rest of a batch split across events', () async {
      await connect([true, true, true, true]);
      final oversized = List.generate(5, thirdOfCapUse);
      final data = _FakeDataService(room, {'a': oversized});
      data.unfinishedUploads[testLang] = UnfinishedUpload(DateTime.now());
      // Two events of the batch arrived before the app closed.
      for (final part in [oversized.sublist(0, 2), oversized.sublist(2, 4)]) {
        await room.sendConstructsEvent([part]);
      }

      await updateService(
        data,
      ).sendLocalAnalyticsToAnalyticsRoom(l2Override: _spanish);

      expect(server.sentUses.map((uses) => uses.length), [2, 2, 1]);
      expect(server.sentUses.last.single['lemma'], oversized.last.lemma);
    });

    test('loses none of a split batch\'s identical uses, however many sends '
        'are refused', () async {
      await connect([true, false, false, true, true]);
      // The same word five times in one message.
      final identical = List.generate(5, (_) => thirdOfCapUse(0));
      final data = _FakeDataService(room, {'a': identical});
      final service = updateService(data);

      for (var i = 0; i < 3; i++) {
        await service.sendLocalAnalyticsToAnalyticsRoom(l2Override: _spanish);
      }

      final onServer = server.accepted
          .expand((e) => (e.event['content'] as Map)['uses'] as List)
          .length;
      expect(onServer, 5);
      expect(data.unfinishedUploads, isEmpty);
    });

    test('loses none of them when the app closed during the upload', () async {
      await connect([true, false, true, true]);
      final identical = List.generate(5, (_) => thirdOfCapUse(0));
      final data = _FakeDataService(room, {'a': identical});
      data.unfinishedUploads[testLang] = UnfinishedUpload(DateTime.now());
      await room.sendConstructsEvent([identical.sublist(0, 2)]);
      final service = updateService(data);

      // Drops the two that arrived, then is refused.
      await service.sendLocalAnalyticsToAnalyticsRoom(l2Override: _spanish);
      await service.sendLocalAnalyticsToAnalyticsRoom(l2Override: _spanish);

      final onServer = server.accepted
          .expand((e) => (e.event['content'] as Map)['uses'] as List)
          .length;
      expect(onServer, 5);
    });

    test('an upload the app finished is never read back', () async {
      await connect([true, true]);
      final data = _FakeDataService(room, {
        'a': [use(lemma: 'uno', ts: at(0))],
      });
      final service = updateService(data);

      await service.sendLocalAnalyticsToAnalyticsRoom(l2Override: _spanish);
      data.batches[testLang]!['b'] = [use(lemma: 'uno', ts: at(0))];
      await service.sendLocalAnalyticsToAnalyticsRoom(l2Override: _spanish);

      expect(server.sentUses, hasLength(2));
      expect(server.reads, 0);
    });
  });

  group('while the connection is lost', () {
    test('a flush sends nothing and keeps every batch', () async {
      await connect([true]);
      connection.value = ConnectionStatus.offline;
      final data = _FakeDataService(room, {
        'a': [use(lemma: 'uno', ts: at(0))],
      });

      await updateService(
        data,
      ).sendLocalAnalyticsToAnalyticsRoom(l2Override: _spanish);

      expect(server.sentUses, isEmpty);
      expect(data.clearedKeys, isEmpty);
    });

    test('what built up is sent once the connection returns', () async {
      await connect([true]);
      MatrixState.pangeaController = _FakePangeaController();
      connection.value = ConnectionStatus.offline;
      final data = _FakeDataService(room, {
        'a': [use(lemma: 'uno', ts: at(0))],
      });
      final service = updateService(data)..start();
      addTearDown(service.dispose);

      connection.value = ConnectionStatus.unreachable;
      await pumpEventQueue();
      expect(server.sentUses, isEmpty, reason: 'still lost');

      connection.value = ConnectionStatus.backOnline;
      await pumpEventQueue();
      expect(server.sentUses, hasLength(1));
      expect(data.clearedKeys, ['a']);
    });

    test('a return during an upload that then fails flushes again after '
        'it', () async {
      await connect([false, true]);
      MatrixState.pangeaController = _FakePangeaController();
      final data = _FakeDataService(room, {
        'a': [use(lemma: 'uno', ts: at(0))],
      });
      final service = updateService(data)..start();
      addTearDown(service.dispose);
      final hold = server.holdNextSend = Completer<void>();

      final inFlight = service.sendLocalAnalyticsToAnalyticsRoom(
        l2Override: _spanish,
      );
      await pumpEventQueue();
      expect(server.sentUses, hasLength(1));
      connection.value = ConnectionStatus.offline;
      connection.value = ConnectionStatus.backOnline;
      await pumpEventQueue();
      expect(server.sentUses, hasLength(1), reason: 'waits for the upload');

      hold.complete();
      await inFlight;
      await pumpEventQueue();
      expect(server.sentUses, hasLength(2));
      expect(data.clearedKeys, ['a']);
    });
  });

  group('languages other than the L2', () {
    const frenchRoomId = '!french:fakeServer.notExisting';

    test('a batch for another language goes to its own room and is '
        'cleared', () async {
      await connect([true, true]);
      MatrixState.pangeaController = _FakePangeaController();
      final french = Room(id: frenchRoomId, client: client);
      client.rooms.add(french);
      final data = _FakeDataService(
        room,
        {
          'es1': [use(lemma: 'uno', ts: at(0))],
        },
        otherBatches: {
          'fr': {
            'fr1': [use(lemma: 'deux', ts: at(1))],
          },
        },
        otherRooms: {'fr': french},
      );

      await updateService(data).sendLocalAnalyticsToAnalyticsRoom();

      expect(server.sentRoomIds, [_analyticsRoomId, frenchRoomId]);
      expect(data.clearedKeys, ['es1', 'fr1']);
      expect(data.batches['fr'], isEmpty);
    });

    test('a failure for the L2 does not hold back another language', () async {
      await connect([true]);
      MatrixState.pangeaController = _FakePangeaController();
      final french = Room(id: frenchRoomId, client: client);
      client.rooms.add(french);
      final data = _FakeDataService(
        room,
        {
          'es1': [use(lemma: 'uno', ts: at(0))],
        },
        otherBatches: {
          'fr': {
            'fr1': [use(lemma: 'deux', ts: at(1))],
          },
        },
        otherRooms: {'fr': french},
      )..l2RoomFails = true;

      await updateService(data).sendLocalAnalyticsToAnalyticsRoom();

      expect(server.sentRoomIds, [frenchRoomId]);
      expect(data.clearedKeys, ['fr1']);
      expect(data.batches[testLang]!.keys, ['es1']);
    });

    test('a language with no room keeps its batches, and no room is '
        'made for it', () async {
      await connect([]);
      MatrixState.pangeaController = _FakePangeaController();
      final data = _FakeDataService(
        room,
        {},
        otherBatches: {
          'fr': {
            'fr1': [use(lemma: 'deux', ts: at(1))],
          },
        },
      );

      await updateService(data).sendLocalAnalyticsToAnalyticsRoom();

      expect(server.sentUses, isEmpty);
      expect(data.createdRoomsFor, isEmpty);
      expect(data.batches['fr']!.keys, ['fr1']);
    });
  });

  test('a failed send is not read back as analytics', () async {
    await connect([false]);
    // The pending copy the SDK shows by default, which a failed send leaves
    // behind with an error status.
    await room.sendEvent({
      'uses': <dynamic>[],
    }, type: PangeaEventTypes.construct);
    await client.handleSync(
      SyncUpdate(
        nextBatch: 'next',
        rooms: RoomsUpdate(
          join: {
            _analyticsRoomId: JoinedRoomUpdate(
              timeline: TimelineUpdate(
                events: [
                  MatrixEvent(
                    type: PangeaEventTypes.construct,
                    content: {'uses': <dynamic>[]},
                    senderId: testUserId,
                    eventId: '\$fromServer',
                    originServerTs: DateTime.now(),
                  ),
                ],
              ),
            ),
          },
        ),
      ),
    );

    final events = await room.getRoomAnalyticsEvents();

    expect(events.map((e) => e.eventId), ['\$fromServer']);
  });

  test('a server copy that never arrives is reported as late', () async {
    await connect([]);
    final arrivals = ServerEventArrivals(room);
    addTearDown(arrivals.cancel);

    expect(
      await arrivals.waitFor('\$missing', const Duration(milliseconds: 10)),
      isFalse,
    );
  });

  // CLIENT-F2N, CLIENT-F4N: a phone app the OS may suspend cannot finish a
  // send or receive the sync that brings the server's copy. Neither failure
  // says anything about the server, so neither is reported.
  group('while the app may be suspended', () {
    final gate = SuspensionGate.instance;
    const refusedKey = 'analytics-upload-refused';
    const lateKey = 'analytics-upload-server-copy-late';
    final defaultCopyTimeout = AnalyticsUpdateService.serverCopyTimeout;

    setUp(() {
      ErrorHandler.resetReportedOnceKeysForTest();
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      gate.resetForTest();
      // iOS: the gate closes as soon as the app leaves the foreground.
      gate.opensIn = (state) =>
          SuspensionGate.isOpenIn(state, iOS: true, android: false);
    });

    tearDown(() {
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      gate.resetForTest();
      ErrorHandler.resetReportedOnceKeysForTest();
      AnalyticsUpdateService.serverCopyTimeout = defaultCopyTimeout;
    });

    void leave() =>
        binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    void comeBack() =>
        binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);

    _FakeDataService oneBatch() => _FakeDataService(room, {
      'a': [use(lemma: 'uno', ts: at(0))],
    });

    test('a refused upload in the foreground is reported', () async {
      await connect([false]);
      final data = oneBatch();

      await updateService(
        data,
      ).sendLocalAnalyticsToAnalyticsRoom(l2Override: _spanish);

      expect(ErrorHandler.reportedOnceKeysForTest, contains(refusedKey));
      expect(data.clearedKeys, isEmpty);
    });

    test('a refused upload is not reported while the app is away', () async {
      await connect([false]);
      final data = oneBatch();
      leave();
      expect(gate.open.value, isFalse);

      await updateService(
        data,
      ).sendLocalAnalyticsToAnalyticsRoom(l2Override: _spanish);

      expect(server.sentUses, hasLength(1));
      expect(ErrorHandler.reportedOnceKeysForTest, isNot(contains(refusedKey)));
      expect(data.clearedKeys, isEmpty, reason: 'the uses stay on the device');
    });

    test('an upload the app left during is not reported when it fails, even '
        'after the app is back', () async {
      await connect([false]);
      final data = oneBatch();
      final hold = server.holdNextSend = Completer<void>();

      final flush = updateService(
        data,
      ).sendLocalAnalyticsToAnalyticsRoom(l2Override: _spanish);
      await pumpEventQueue();
      expect(server.sentUses, hasLength(1));
      leave();
      comeBack();
      hold.complete();
      await flush;

      expect(ErrorHandler.reportedOnceKeysForTest, isNot(contains(refusedKey)));
      expect(data.clearedKeys, isEmpty);
    });

    test('a server copy late in the foreground is reported', () async {
      await connect([true]);
      server.syncCopies = false;
      AnalyticsUpdateService.serverCopyTimeout = const Duration(
        milliseconds: 10,
      );
      final data = oneBatch();

      await updateService(
        data,
      ).sendLocalAnalyticsToAnalyticsRoom(l2Override: _spanish);

      expect(ErrorHandler.reportedOnceKeysForTest, contains(lateKey));
      expect(data.clearedKeys, ['a'], reason: 'the server has the uses');
    });

    test('a server copy that did not come while the app was away is not '
        'reported', () async {
      await connect([true]);
      server.syncCopies = false;
      AnalyticsUpdateService.serverCopyTimeout = const Duration(
        milliseconds: 10,
      );
      final data = oneBatch();
      final hold = server.holdNextSend = Completer<void>();

      final flush = updateService(
        data,
      ).sendLocalAnalyticsToAnalyticsRoom(l2Override: _spanish);
      await pumpEventQueue();
      leave();
      hold.complete();
      await flush;

      expect(ErrorHandler.reportedOnceKeysForTest, isNot(contains(lateKey)));
      expect(data.clearedKeys, ['a'], reason: 'the server has the uses');
    });
  });
}
