import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/features/notifications/app_in_front_rule.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';
import 'package:fluffychat/utils/push_helper.dart';
import '../../pangea/get_test_client.dart';

/// Counts what the push helper asks the phone to show and to remove.
class _CountingPlugin implements FlutterLocalNotificationsPlugin {
  int showCalls = 0;
  int cancelAllCalls = 0;

  @override
  Future<void> show(
    int id,
    String? title,
    String? body,
    NotificationDetails? notificationDetails, {
    String? payload,
  }) async {
    showCalls++;
  }

  @override
  Future<void> cancelAll() async {
    cancelAllCalls++;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

/// #10327: a device whose app the learner is looking at shows no
/// notification; the badges inside the app tell them. A call still rings.
void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();

  const openRoomId = '!open:example.com';
  const secondOpenRoomId = '!second:example.com';
  const otherRoomId = '!other:example.com';

  late Client client;

  setUpAll(() async {
    final tempDir = await Directory.systemTemp.createTemp('app_in_front');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (_) async => tempDir.path,
        );
    client = await getTestClient();
  });

  tearDownAll(() => client.dispose());

  Event eventIn(String roomId, {String type = EventTypes.Message}) => Event(
    content: const {'msgtype': 'm.text', 'body': 'hello'},
    type: type,
    eventId: '\$event',
    senderId: '@friend:example.com',
    originServerTs: DateTime(2026),
    room: Room(id: roomId, client: client),
  );

  bool quiet(Event event, {bool appInFront = true}) =>
      staysQuietWhileAppInFront(
        event: event,
        appInFront: appInFront,
        activeRoomId: openRoomId,
      );

  group('with the app in front', () {
    test('a message in the open chat is quiet', () {
      expect(quiet(eventIn(openRoomId)), isTrue);
    });

    test('a message in another chat is quiet', () {
      expect(quiet(eventIn(otherRoomId)), isTrue);
    });

    test('a message in an open panel that is not the active chat is quiet', () {
      // Only the first room panel is the active chat; a room in any other
      // panel used to notify.
      expect(quiet(eventIn(secondOpenRoomId)), isTrue);
    });

    test('a call in another chat still rings', () {
      expect(
        quiet(eventIn(otherRoomId, type: PangeaEventTypes.callNotification)),
        isFalse,
      );
    });

    test('a call in the open chat is quiet, as before', () {
      expect(
        quiet(eventIn(openRoomId, type: PangeaEventTypes.callNotification)),
        isTrue,
      );
    });
  });

  group('with the app not in front', () {
    test('a message notifies, the open chat included', () {
      expect(quiet(eventIn(otherRoomId), appInFront: false), isFalse);
      expect(quiet(eventIn(openRoomId), appInFront: false), isFalse);
    });

    // On a phone, "in front" is the resumed lifecycle and nothing else.
    for (final lifecycle in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
      AppLifecycleState.detached,
    ]) {
      test('$lifecycle is not in front', () {
        addTearDown(
          () =>
              binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed),
        );
        binding.handleAppLifecycleStateChanged(lifecycle);
        expect(appIsInFront(), isFalse);
      });
    }

    test('resumed is in front', () {
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      expect(appIsInFront(), isTrue);
    });
  });

  group('the fallback for a push whose event cannot be read', () {
    bool quietFallback(String? type, {bool appInFront = true}) =>
        fallbackStaysQuietWhileAppInFront(
          pushedEventType: type,
          appInFront: appInFront,
        );

    test('is quiet in front for a push that names a message', () {
      expect(quietFallback(EventTypes.Message), isTrue);
    });

    test('still shows in front for a ring', () {
      expect(quietFallback(PangeaEventTypes.callNotification), isFalse);
    });

    test('still shows in front for a push that names no type', () {
      expect(quietFallback(null), isFalse);
    });

    test('still shows when the app is not in front', () {
      expect(quietFallback(EventTypes.Message, appInFront: false), isFalse);
    });
  });

  group('pushHelper', () {
    late L10n l10n;

    setUpAll(() async {
      // Showing a notification reads the bot's name and the app's settings.
      dotenv.testLoad(mergeWith: {'BOT_NAME': 'pangeabot'});
      SharedPreferences.setMockInitialValues({});
      await AppSettings.init(loadWebConfigFile: false);
      l10n = await L10n.delegate.load(const Locale('en'));
    });

    // An event the fake homeserver answers for.
    PushNotification messagePush() => PushNotification(
      counts: PushNotificationCounts(unread: 1),
      devices: const [],
      roomId: '!1234:example.com',
      eventId: 'unencrypted_event',
    );

    tearDown(() {
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    });

    test('shows nothing for a message while the app is in front', () async {
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final plugin = _CountingPlugin();

      await pushHelper(
        messagePush(),
        client: client,
        l10n: l10n,
        flutterLocalNotificationsPlugin: plugin,
      );

      expect(plugin.showCalls, 0);
    });

    test('shows the same message once the app is not in front', () async {
      binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      final plugin = _CountingPlugin();

      await pushHelper(
        messagePush(),
        client: client,
        l10n: l10n,
        flutterLocalNotificationsPlugin: plugin,
      );

      expect(plugin.showCalls, 1);
    });

    // No such event on the fake homeserver, so the lookup throws and
    // pushHelper reaches its fallback notification.
    PushNotification unreadablePush({String? type}) => PushNotification(
      counts: PushNotificationCounts(unread: 1),
      devices: const [],
      roomId: '!nope:fakeServer.notExisting',
      eventId: '\$nope',
      type: type,
    );

    test('shows no fallback in front for an unreadable message', () async {
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final plugin = _CountingPlugin();

      await expectLater(
        pushHelper(
          unreadablePush(type: EventTypes.Message),
          client: client,
          l10n: l10n,
          flutterLocalNotificationsPlugin: plugin,
        ),
        throwsA(isA<MatrixException>()),
        reason: 'the lookup failure still reaches the caller to be reported',
      );

      expect(plugin.showCalls, 0);
    });

    test('shows the fallback in front for an unreadable ring', () async {
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final plugin = _CountingPlugin();

      await expectLater(
        pushHelper(
          unreadablePush(type: PangeaEventTypes.callNotification),
          client: client,
          l10n: l10n,
          flutterLocalNotificationsPlugin: plugin,
        ),
        throwsA(isA<MatrixException>()),
      );

      expect(plugin.showCalls, 1);
    });

    test('a clearing push still removes notifications while the app is in '
        'front', () async {
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final plugin = _CountingPlugin();

      await pushHelper(
        PushNotification(
          counts: PushNotificationCounts(unread: 0),
          devices: const [],
        ),
        client: client,
        l10n: l10n,
        flutterLocalNotificationsPlugin: plugin,
      );

      expect(plugin.cancelAllCalls, 1);
      expect(plugin.showCalls, 0);
    });
  });
}
