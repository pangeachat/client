import 'dart:io';

import 'package:flutter/services.dart';

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:matrix/matrix.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:fluffychat/features/bot/utils/bot_name.dart';
import 'package:fluffychat/features/notifications/nse_session.dart';

/// The iOS notification extension can't download the bot's avatar once the
/// access token has expired, so the app hands it a copy (pangeachat/sygnal#42).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  dotenv.testLoad(fileInput: 'BOT_NAME=@bot:example.org');

  const channel = MethodChannel('chat.pangea/nse_session');
  const mxc = 'mxc://example.org/botPicture';
  final bytes = Uint8List.fromList([0x89, 0x50, 0x4E, 0x47]);

  late List<MethodCall> calls;
  late List<Uri> requests;

  setUpAll(() {
    // [BotName] reads the stored environment override, which needs a folder.
    final dir = Directory.systemTemp.createTempSync('nse_bot_picture');
    addTearDown(() => dir.deleteSync(recursive: true));
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (_) async => dir.path,
        );
  });

  setUp(() {
    calls = [];
    requests = [];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          return true;
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  Future<Client> client({
    String? avatar = mxc,
    int pictureStatus = 200,
    bool signedIn = true,
  }) async {
    final client = Client(
      'nse bot picture test',
      httpClient: MockClient((request) async {
        requests.add(request.url);
        if (request.url.path.contains('/profile/')) {
          return http.Response(
            avatar == null ? '{}' : '{"avatar_url":"$avatar"}',
            200,
          );
        }
        if (request.url.path.contains('/media/')) {
          return http.Response.bytes(bytes, pictureStatus);
        }
        if (request.url.path.endsWith('/versions')) {
          return http.Response('{"versions":["v1.11"]}', 200);
        }
        return http.Response('{}', 404);
      }),
      database: await MatrixSdkDatabase.init(
        'nse bot picture test',
        database: await databaseFactoryFfi.openDatabase(
          inMemoryDatabasePath,
          options: OpenDatabaseOptions(singleInstance: false),
        ),
        sqfliteFactory: databaseFactoryFfi,
      ),
    )..homeserver = Uri.parse('https://example.org');
    if (signedIn) client.accessToken = 'token';
    addTearDown(client.dispose);
    return client;
  }

  test('hands over the picture under the address its profile names', () async {
    await NseSession.saveBotPicture(await client());

    expect(calls.single.method, 'savePicture');
    expect(calls.single.arguments, {'mxc': mxc, 'bytes': bytes});
    expect(
      requests.first.path,
      contains(Uri.encodeComponent(BotName.byEnvironment)),
    );
  });

  test('asks for the size the extension shows', () async {
    await NseSession.saveBotPicture(await client());

    final picture = requests.singleWhere((u) => u.path.contains('/media/'));
    expect(picture.path, contains('thumbnail'));
    expect(picture.queryParameters, containsPair('width', '200'));
    expect(picture.queryParameters, containsPair('height', '200'));
    expect(picture.queryParameters, containsPair('method', 'crop'));
  });

  test('saves nothing when the bot has no avatar', () async {
    await NseSession.saveBotPicture(await client(avatar: null));
    expect(requests.single.path, contains('/profile/'));
    expect(calls, isEmpty);
  });

  test('a refused download saves nothing and does not throw', () async {
    await NseSession.saveBotPicture(await client(pictureStatus: 401));
    expect(requests.last.path, contains('/media/'));
    expect(calls, isEmpty);
  });

  test('saves nothing once the learner has signed out', () async {
    await NseSession.saveBotPicture(await client(signedIn: false));
    expect(requests.last.path, contains('/media/'));
    expect(calls, isEmpty);
  });

  // Two targets that share no code, so nothing else notices them drift apart.
  test('the app and the extension name the same picture folder', () {
    String folder(String path) => RegExp(
      'pictureFolder = "([^"]+)"',
    ).firstMatch(File(path).readAsStringSync())!.group(1)!;

    expect(
      folder('ios/Runner/AppDelegate.swift'),
      folder('ios/Notification Service Extension/NotificationService.swift'),
    );
  });
}
