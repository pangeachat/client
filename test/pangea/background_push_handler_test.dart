import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';
import 'package:fluffychat/utils/background_push.dart';
import 'package:fluffychat/widgets/fluffy_chat_app.dart';
import 'get_test_client.dart';

/// #10175 — on iOS the Firebase plugin hands a push that arrives while the app
/// is in the background to the background handler in the app's main isolate,
/// where BackgroundPush is live. That is a delivery, not a tap: the handler
/// must not record the notice as opened or move the app. A tap arrives through
/// onMessageOpenedApp or getInitialMessage.
void main() {
  sqfliteFfiInit();
  TestWidgetsFlutterBinding.ensureInitialized();

  const roomId = '!botdm:fakeServer.notExisting';

  test(
    'a delivered push with a live instance is not handled as a tap',
    () async {
      final client = await getTestClient();
      await client.handleSync(
        SyncUpdate(
          nextBatch: 'room',
          rooms: RoomsUpdate(join: {roomId: JoinedRoomUpdate()}),
        ),
      );
      expect(client.getRoomById(roomId), isNotNull);

      // The main isolate's instance, as the app makes it at startup.
      BackgroundPush.clientOnly(client);
      FakeMatrixApi.calledEndpoints.clear();
      final locationBefore =
          FluffyChatApp.router.routeInformationProvider.value.uri;

      await firebaseMessagingBackgroundHandler(
        const RemoteMessage(
          data: {
            'room_id': roomId,
            'event_id': r'$notice',
            'content_check_in_type': 'continue_activity',
            'content_pangea.analytics.variant': 'continue_activity',
          },
        ),
      );
      // Anything the tap path started would run on the following turns.
      await Future<void>.delayed(const Duration(milliseconds: 100));

      expect(
        FakeMatrixApi.calledEndpoints.keys.where(
          (path) => path.contains(PangeaEventTypes.botNotificationOpened),
        ),
        isEmpty,
        reason: 'a delivery must not write the opened record',
      );
      expect(
        FluffyChatApp.router.routeInformationProvider.value.uri,
        locationBefore,
        reason: 'a delivery must not move the app',
      );
    },
  );
}
