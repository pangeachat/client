import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/activity_sessions/activity_session_preview_repo.dart';
import 'package:fluffychat/routes/chat/activity_sessions/activity_chat_controller.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'fake_activity_chat_pangea_controller.dart';
import 'get_test_client.dart';

/// Closing a previewed activity leaves it. Signing out closes it too, and a
/// signed-out account can't leave, which is not worth a report (#9972).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // FakeMatrixApi has no answer for leaving this room, so a leave fails.
  const roomId = '!preview:fakeServer.notExisting';

  late Client client;
  late List<String> errors;
  final debugPrintBefore = debugPrint;

  setUpAll(() async {
    dotenv.testLoad(fileInput: 'BOT_NAME=@bot:example.org');
    final tempDir = await Directory.systemTemp.createTemp('preview_leave');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (methodCall) async => tempDir.path,
        );
    MatrixState.pangeaController = ActivityChatTestPangeaController();
  });

  setUp(() async {
    client = await getTestClient();
    await ActivitySessionPreviewRepo.set(roomId);
    errors = [];
    debugPrint = (message, {wrapWidth}) {
      if (message?.startsWith('error message:') ?? false) errors.add(message!);
    };
  });

  tearDown(() async {
    debugPrint = debugPrintBefore;
    await client.dispose();
  });

  Future<void> closePreview({bool signOutFirst = false}) async {
    final controller = ActivityChatController(
      userID: client.userID!,
      room: Room(id: roomId, client: client, membership: Membership.join),
      inputFocus: FocusNode(),
    );
    if (signOutFirst) await client.logout();
    await controller.dispose();
  }

  test('after sign-out, nothing is reported and the next sign-in still has '
      'the preview to leave', () async {
    await closePreview(signOutFirst: true);

    expect(errors, isEmpty);
    expect(await ActivitySessionPreviewRepo.hasPreviewedRoom(roomId), isTrue);
  });

  test('a leave that fails while signed in is reported', () async {
    await closePreview();

    expect(errors, hasLength(1));
  });
}
