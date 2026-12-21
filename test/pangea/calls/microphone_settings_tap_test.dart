import 'package:flutter/services.dart';

import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/routes/chat/calls/ios_call_screen.dart';
import 'package:fluffychat/utils/notification_background_handler.dart';
import 'package:fluffychat/utils/push_helper.dart';
import '../get_test_client.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Client client;
  final permissionCalls = <String>[];

  // permission_handler's status codes: 0 denied (on iOS, never asked yet),
  // 1 granted, 4 permanently denied.
  const neverAsked = 0;
  const granted = 1;
  const refused = 4;
  late int microphoneStatus;

  setUp(() async {
    client = await getTestClient();
    permissionCalls.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('flutter.baseflow.com/permissions/methods'),
          (call) async {
            permissionCalls.add(call.method);
            return switch (call.method) {
              'checkPermissionStatus' => microphoneStatus,
              'requestPermissions' => {
                for (final p in call.arguments as List) p: granted,
              },
              _ => true,
            };
          },
        );
  });

  tearDown(() => client.dispose());

  NotificationResponse tap(Map<String, String> additionalData) =>
      NotificationResponse(
        notificationResponseType: NotificationResponseType.selectedNotification,
        payload: FluffyChatPushPayload(
          client.clientName,
          null,
          r'$ring',
          additionalData: additionalData,
        ).toString(),
      );

  // The first call can come before anything else has used the microphone,
  // and a locked phone cannot ask: the notification asks once the app is open.
  test('tapping the microphone notification asks if iOS never has', () async {
    microphoneStatus = neverAsked;
    await notificationTap(
      tap({IosCallScreen.microphoneTap: 'true'}),
      client: client,
    );
    expect(permissionCalls, ['checkPermissionStatus', 'requestPermissions']);
  });

  // A notice left in Notification Center after the learner allowed the
  // microphone another way.
  test(
    'tapping the microphone notification once allowed opens the app',
    () async {
      microphoneStatus = granted;
      await notificationTap(
        tap({IosCallScreen.microphoneTap: 'true'}),
        client: client,
      );
      expect(permissionCalls, ['checkPermissionStatus']);
    },
  );

  // iOS does not let the app ask again once the microphone is off, so the
  // notification has to take the learner to the one place they can fix it.
  test(
    'tapping the microphone notification opens Settings after a no',
    () async {
      microphoneStatus = refused;
      await notificationTap(
        tap({IosCallScreen.microphoneTap: 'true'}),
        client: client,
      );
      expect(permissionCalls, ['checkPermissionStatus', 'openAppSettings']);
    },
  );
}
