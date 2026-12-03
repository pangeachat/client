import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_storage/get_storage.dart';
import 'package:http/http.dart' as http;
import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/analytics_data/analytics_data_service.dart';
import 'package:fluffychat/features/analytics_data/analytics_database.dart';
import 'package:fluffychat/features/languages/language_model.dart';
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
}

/// A homeserver that never finishes making a room.
class _Server extends http.BaseClient {
  final FakeMatrixApi _fallback = FakeMatrixApi();
  int roomsRequested = 0;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (!request.url.path.endsWith('/createRoom')) {
      return _fallback.send(request);
    }
    roomsRequested++;
    return Completer<http.StreamedResponse>().future;
  }
}
