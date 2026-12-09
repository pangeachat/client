// ignore_for_file: depend_on_referenced_packages

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_storage/get_storage.dart';
import 'package:http/http.dart' as http;
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:fluffychat/features/analytics/client_analytics_extension.dart';
import 'package:fluffychat/features/languages/language_model.dart';
import 'package:fluffychat/features/languages/p_language_store.dart';
import 'package:fluffychat/features/user/analytics_profile_model.dart';
import 'package:fluffychat/features/user/public_profile_model.dart';
import 'package:fluffychat/pangea/common/constants/model_keys.dart';
import 'package:fluffychat/pangea/common/controllers/pangea_controller.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_room_types.dart';
import 'package:fluffychat/widgets/matrix.dart';

const _profileFieldRoute =
    '/client/unstable/uk.tcpip.msc4133/profile/'
    '%40test%3AfakeServer.notExisting/${PangeaEventTypes.profileAnalytics}';

/// Records every public-profile PUT and serves `createRoom` by putting a new
/// analytics room into the client's room list, as sync would.
class _Api extends FakeMatrixApi {
  final List<Map<String, dynamic>> puts = [];
  int roomsCreated = 0;
  late Client client;

  @override
  FutureOr<http.Response> mockIntercept(http.Request request) async {
    if (request.method == 'PUT' &&
        request.url.path.endsWith(_profileFieldRoute)) {
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      puts.add(body[PangeaEventTypes.profileAnalytics] as Map<String, dynamic>);
    }
    if (request.method == 'POST' &&
        request.url.path.endsWith('/client/v3/createRoom')) {
      final roomId = '!analytics${++roomsCreated}:fakeServer.notExisting';
      final room = Room(id: roomId, client: client);
      room.setState(
        Event(
          type: EventTypes.RoomCreate,
          content: {
            'creator': client.userID,
            'type': PangeaRoomTypes.analytics,
            ModelKey.langCode: 'es',
          },
          senderId: client.userID!,
          eventId: '\$create$roomsCreated',
          originServerTs: DateTime.now(),
          stateKey: '',
          room: room,
        ),
      );
      client.rooms.add(room);
      return http.Response(jsonEncode({'room_id': roomId}), 200);
    }
    return super.mockIntercept(request);
  }
}

class _FakeMatrixState extends MatrixState {
  _FakeMatrixState(this._client);

  final Client _client;

  @override
  Client get client => _client;
}

/// A language's analytics room is created lazily, by the first upload or
/// activity save, after its level has usually been published already. The
/// teacher dashboard finds the room only through the id in the public profile,
/// so the id has to be published when the room is created, not at the next
/// app start.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  late _Api api;
  late Client client;
  late PangeaController controller;
  final spanish = LanguageModel(langCode: 'es', displayName: 'Spanish');

  setUpAll(() async {
    final tempDir = await Directory.systemTemp.createTemp('analytics_room_id');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (methodCall) async => tempDir.path,
        );
    await GetStorage.init('env_override');
    dotenv.testLoad(mergeWith: {'BOT_NAME': 'pangeabot'});
    SharedPreferences.setMockInitialValues({
      PrefKey.lastFetched: DateTime.now().toIso8601String(),
      PrefKey.languagesKey: jsonEncode({
        PrefKey.languagesKey: [
          {
            'language_code': 'es',
            'language_name': 'Spanish',
            'l2_support': 'full',
          },
        ],
      }),
    });
    await PLanguageStore.initialize();
  });

  setUp(() async {
    api = _Api();
    api.api['GET']!['/.well-known/matrix/client'] = (_) => {};
    api.api['PUT']![_profileFieldRoute] = (_) => {};

    client = Client(
      'Analytics room id publish test',
      httpClient: api,
      database: await MatrixSdkDatabase.init(
        'test',
        database: await databaseFactoryFfi.openDatabase(
          ':memory:',
          options: OpenDatabaseOptions(singleInstance: false),
        ),
        sqfliteFactory: databaseFactoryFfi,
      ),
    );
    api.client = client;
    await client.checkHomeserver(Uri.parse('https://fakeserver.notexisting'));
    await client.login(
      LoginType.mLoginToken,
      identifier: AuthenticationUserIdentifier(user: 'test'),
      password: '1234',
    );

    controller = PangeaController(matrixState: _FakeMatrixState(client));
    MatrixState.pangeaController = controller;
    controller.userController.setPublicProfile(
      PublicProfileModel(analytics: AnalyticsProfileModel()),
      userId: client.userID,
    );
  });

  String? publishedRoomId() =>
      ((api.puts.lastOrNull?['analytics'] as Map?)?['es']
          as Map?)?['analytics_room_id'];

  test('creating the room publishes its id beside the level', () async {
    // The level goes out first, while the language has no room yet.
    await controller.userController.updateAnalyticsProfile(
      languageCode: 'es',
      level: 2,
    );
    expect(publishedRoomId(), isNull, reason: 'precondition: no room yet');

    final room = await client.getMyAnalyticsRoom(spanish);

    // The publish runs in the background of the creation.
    for (var i = 0; i < 20 && publishedRoomId() == null; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    expect(publishedRoomId(), room!.id);
    expect((api.puts.last['analytics'] as Map)['es']['level'], 2);
  });

  test('two callers that both find no room create only one', () async {
    final rooms = await Future.wait([
      client.getMyAnalyticsRoom(spanish),
      client.getMyAnalyticsRoom(spanish),
    ]);

    expect(api.roomsCreated, 1);
    expect(rooms[0]!.id, rooms[1]!.id);
  });
}
