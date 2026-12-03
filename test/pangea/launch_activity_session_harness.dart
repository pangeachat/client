import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_storage/get_storage.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';
import 'activity_session_launch_wait_test.dart' show seedActivityPlanState;
import 'get_test_client.dart';

/// Runs `launchActivitySession` against FakeMatrixApi and reads back what it
/// sent, for the suites that assert over the createRoom request.
class LaunchActivitySessionHarness {
  /// The room id FakeMatrixApi's createRoom always answers.
  static const roomId = '!1234:fakeServer.notExisting';

  /// A client the launch runs against, its new room's activity reference
  /// already synced so the launch's wait returns at once.
  ///
  /// Call it in `setUp`: the bot invite after createRoom reaches
  /// Environment.botName → dotenv + GetStorage, and flutter_test clears mock
  /// method-call handlers between tests, so a `setUpAll` stub would be gone by
  /// the time the first test runs and the call would throw before any
  /// assertion.
  static Future<Client> readyClient() async {
    final tempDir = await Directory.systemTemp.createTemp('launch_session');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (methodCall) async => tempDir.path,
        );
    await GetStorage.init('env_override');
    dotenv.testLoad(mergeWith: {'BOT_NAME': 'pangeabot'});
    final client = await getTestClient(
      importantStateEvents: {PangeaEventTypes.activityPlan},
    );
    await seedActivityPlanState(client, roomId);
    FakeMatrixApi.calledEndpoints.clear();
    return client;
  }

  /// The decoded body of the most recent createRoom request.
  ///
  /// FakeMatrixApi records the request body as the raw JSON string it
  /// received, so this asserts against the bytes that would actually go to the
  /// homeserver rather than against an in-memory object the SDK might reshape
  /// later.
  static Map<String, dynamic> createRoomBody() {
    final calls = FakeMatrixApi.calledEndpoints['/client/v3/createRoom'];
    expect(calls, isNotNull, reason: 'createRoom was never called');
    expect(calls, isNotEmpty, reason: 'createRoom was never called');
    final recorded = calls!.last;
    return Map<String, dynamic>.from(
      recorded is String ? jsonDecode(recorded) as Map : recorded as Map,
    );
  }

  /// The `initial_state` array of the most recent createRoom request.
  static List<Map<String, dynamic>> initialState() =>
      List<Map<String, dynamic>>.from(
        (createRoomBody()['initial_state'] as List).map(
          (e) => Map<String, dynamic>.from(e as Map),
        ),
      );
}
