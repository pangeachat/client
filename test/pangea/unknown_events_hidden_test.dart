import 'dart:io';

import 'package:flutter/services.dart';

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_storage/get_storage.dart';
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/utils/matrix_sdk_extensions/filtered_timeline_extension.dart';
import 'get_test_client.dart';

/// #9791 — the Chats settings page, with its switch to show events the app
/// cannot display, is gone. Such events are always hidden.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  const roomId = '!room:example.com';

  late Client client;

  setUpAll(() async {
    // The bot-notice checks inside the filter read GetStorage and dotenv.
    final tempDir = await Directory.systemTemp.createTemp('unknown_events');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (methodCall) async => tempDir.path,
        );
    await GetStorage.init('env_override');
    dotenv.testLoad(
      mergeWith: {
        'BOT_NAME': '@bot:example.com',
        'SYNAPSE_URL': 'https://example.com',
      },
    );
    SharedPreferences.setMockInitialValues({});
    await AppSettings.init(loadWebConfigFile: false);
  });

  setUp(() async {
    client = await getTestClient();
  });

  tearDown(() => client.dispose());

  Event event(String type, Map<String, dynamic> content) => Event(
    type: type,
    content: content,
    senderId: '@friend:example.com',
    eventId: '\$event',
    originServerTs: DateTime.now(),
    room: Room(id: roomId, client: client),
  );

  test('an event of a type the app cannot show stays hidden', () {
    expect(
      event('com.example.unknown', {'body': 'hola'}).isVisibleInGui,
      isFalse,
    );
  });

  test('a text message shows', () {
    expect(
      event(EventTypes.Message, {
        'msgtype': MessageTypes.Text,
        'body': 'hola',
      }).isVisibleInGui,
      isTrue,
    );
  });
}
