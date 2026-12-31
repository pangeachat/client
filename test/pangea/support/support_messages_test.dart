import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_storage/get_storage.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:matrix/matrix.dart';
import 'package:sentry_flutter/sentry_flutter.dart' show SentryLevel;

import 'package:fluffychat/features/bot/bot_event_extension.dart';
import 'package:fluffychat/features/navigation/panel_token.dart';
import 'package:fluffychat/features/navigation/screen_names.dart';
import 'package:fluffychat/features/navigation/token_params/activity_token.dart';
import 'package:fluffychat/features/navigation/token_params/settings_token.dart';
import 'package:fluffychat/features/notifications/notification_tap_utils.dart';
import 'package:fluffychat/features/support/report/support_report_details.dart';
import 'package:fluffychat/features/support/support_client_extension.dart';
import 'package:fluffychat/features/support/support_event_extension.dart';
import 'package:fluffychat/features/support/support_event_keys.dart';
import 'package:fluffychat/features/support/support_message_not_sent_exception.dart';
import 'package:fluffychat/features/support/support_screen_title.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/l10n/l10n_en.dart';
import 'package:fluffychat/routes/chat/support_answer_button.dart';
import 'package:fluffychat/utils/localized_exception_extension.dart';
import '../get_test_client.dart';
import '../sentry_capture_harness.dart';

/// What the app sends to and follows from the support chat, by the names in
/// the shared contract (pangeachat/.github#1197).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const supportId = '@support:pangea.chat';
  const strangerId = '@stranger:pangea.chat';
  const supportChatId = '!support:fakeServer.notExisting';
  const otherChatId = '!other:fakeServer.notExisting';
  const settingsPath = '/?right=settings,settingspage:subscription';
  const details = SupportReportDetails(
    screen: 'settingspage:subscription',
    appVersion: '4.2.0',
    build: '77',
    platform: 'web',
    l1: 'en',
    l2: 'es',
  );
  final picture = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwAD'
    'hgGAWjR9awAAAABJRU5ErkJggg==',
  );

  late Client client;
  late SentryCaptureHarness sentry;
  late List<Map<String, Object?>> sent;
  late bool refuses;
  Object? refusal;
  late bool refusalIsThrown;

  setUpAll(() async {
    final tempDir = await Directory.systemTemp.createTemp('support_messages');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (_) async => tempDir.path,
        );
    await GetStorage.init('env_override');
    dotenv.testLoad(
      mergeWith: {
        'BOT_NAME': '@bot:pangea.chat',
        'SYNAPSE_URL': 'https://fakeServer.notExisting',
      },
    );
  });

  setUp(() async {
    sentry = SentryCaptureHarness();
    await sentry.init();
    client = await getTestClient(httpClient: _UploadServer());
    FakeMatrixApi.client = client;
    sent = [];
    refuses = false;
    refusalIsThrown = false;
    await client.handleSync(
      SyncUpdate(
        nextBatch: 'b1',
        accountData: [
          BasicEvent(
            type: 'm.direct',
            content: {
              supportId: [supportChatId],
            },
          ),
        ],
        rooms: RoomsUpdate(
          join: {
            supportChatId: JoinedRoomUpdate(),
            otherChatId: JoinedRoomUpdate(),
          },
        ),
      ),
    );
  });

  tearDown(() async {
    await sentry.close();
    await client.dispose();
  });

  Event answer({
    String roomId = supportChatId,
    String senderId = supportId,
    String path = settingsPath,
    String? screen = 'settingspage:subscription',
  }) => Event(
    type: EventTypes.Message,
    content: {
      'msgtype': MessageTypes.Text,
      'body': 'You can change your plan in Subscription.',
      BotEventExtension.noticeDestinationPathKey: path,
      SupportEventKeys.screen: ?screen,
    },
    senderId: senderId,
    eventId: '\$answer',
    originServerTs: DateTime.now(),
    room: client.getRoomById(roomId)!,
  );

  group('a support answer', () {
    test('offers its screen', () {
      expect(answer().supportDestinationPath, settingsPath);
    });

    test('is ignored from anyone else, and in any other chat', () {
      expect(answer(senderId: strangerId).supportDestinationPath, isNull);
      expect(answer(senderId: client.userID!).supportDestinationPath, isNull);
      expect(answer(roomId: otherChatId).supportDestinationPath, isNull);
    });

    test('is ignored when it leaves the app', () {
      for (final path in ['https://evil.example', '//evil.example', '']) {
        expect(answer(path: path).supportDestinationPath, isNull, reason: path);
      }
    });

    testWidgets('has a button with the title of the screen, which opens it', (
      tester,
    ) async {
      final router = GoRouter(
        routes: [
          GoRoute(
            path: '/',
            builder: (_, _) => Material(child: SupportAnswerButton(answer())),
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        MaterialApp.router(
          routerConfig: router,
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Subscription Management'));
      await tester.pumpAndSettle();
      expect(
        router.routeInformationProvider.value.uri.toString(),
        settingsPath,
      );
    });

    testWidgets('opens the chat, not the screen, from its push', (
      tester,
    ) async {
      final router = GoRouter(
        routes: [GoRoute(path: '/', builder: (_, _) => const SizedBox())],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(MaterialApp.router(routerConfig: router));
      await tester.runAsync(
        () => sentry.expectNoReport(
          () => NotificationTapUtil.handleNotificationTap(
            client: client,
            roomId: supportChatId,
            notification: NotificationTapUtil.notificationDataFor(answer()),
            router: router,
          ),
        ),
      );
      await tester.pumpAndSettle();
      final uri = router.routeInformationProvider.value.uri.toString();
      expect(uri, contains('room:'));
      expect(uri, isNot(contains('settingspage')));
    });
  });

  test('screens are titled as the app titles them', () {
    final l10n = L10nEn();
    expect(SupportScreenTitle.of('settings', l10n), 'Settings');
    expect(SupportScreenTitle.of('world', l10n), 'World');
    expect(SupportScreenTitle.of('chats', l10n), 'Chats');
    expect(
      SupportScreenTitle.of('settingspage:learning', l10n),
      'Learning settings',
    );
    expect(SupportScreenTitle.of('analytics:vocab', l10n), 'Vocab');
    expect(SupportScreenTitle.of('not-a-screen', l10n), 'Open');
    expect(SupportScreenTitle.of(null, l10n), 'Open');
  });

  group('the details', () {
    test('use the names of the contract and leave out what is unknown', () {
      expect(details.toJson(), {
        'screen': 'settingspage:subscription',
        'app_version': '4.2.0',
        'build': '77',
        'platform': 'web',
        'l1': 'en',
        'l2': 'es',
      });
    });

    test('never name the person on the block list page', () {
      const token = SettingsPagePanelToken(
        SettingsTokenParam(subpage: 'security/ignorelist/@ana:pangea.chat'),
      );
      expect(token.screenName, 'settingspage:security/ignorelist');
      expect(
        ScreenNames.forWorkspace(Uri.parse('/?right=${token.encode()}')),
        'settingspage:security/ignorelist',
      );
    });

    test('say which chat and activity were open', () {
      final open = SupportReportDetails.openIn(
        Uri.parse('/?left=chats,room:$otherChatId'),
        client,
      );
      expect(open.roomId, otherChatId);
      expect(open.activityId, isNull);

      const activityId = '0b7f5a1e-3c2d-4e5f-8a9b-1c2d3e4f5a6b';
      final activity = SupportReportDetails.openIn(
        Uri.parse('/?left=activity:$activityId'),
        client,
      );
      expect(activity.activityId, activityId);
      expect(activity.roomId, isNull);
      const bound = ActivityPanelToken(
        ActivityTokenParam(activityId: activityId, roomId: otherChatId),
      );
      final session = SupportReportDetails.openIn(
        Uri.parse('/?left=${bound.encode()}'),
        client,
      );
      expect(session.activityId, activityId);
      expect(session.roomId, otherChatId);
    });
  });

  group('sending', () {
    // Recorded in place of the server, by room and transaction.
    late Room room;
    setUp(
      () => room = _RecordingRoom(
        client,
        sent,
        () => refuses,
        () => refusal,
        () => refusalIsThrown,
      ),
    );

    test(
      'a report with a picture is one image, the words its caption',
      () async {
        await room.sendSupportReport(
          details: details,
          words: 'Stuck here',
          picture: picture,
        );
        expect(sent, hasLength(1));
        expect(sent.single['msgtype'], MessageTypes.Image);
        expect(sent.single['body'], 'Stuck here');
        expect(sent.single['filename'], 'screenshot.png');
        expect(sent.single['url'], 'mxc://pangea.chat/picture');
        expect(sent.single[SupportEventKeys.report], details.toJson());
      },
    );

    test('a report without one is one text', () async {
      await room.sendSupportReport(details: details, words: 'Stuck here');
      expect(sent.single, {
        'msgtype': MessageTypes.Text,
        'body': 'Stuck here',
        SupportEventKeys.report: details.toJson(),
      });
    });

    test('asking for a person is a text marked as such', () async {
      await room.askForSupportPerson('A person, please.');
      expect(sent.single, {
        'msgtype': MessageTypes.Text,
        'body': 'A person, please.',
        SupportEventKeys.requestPerson: true,
      });
    });

    group('a message that did not go', () {
      Future<Object> failWith(Object? cause, {bool thrown = false}) async {
        refuses = true;
        refusalIsThrown = thrown;
        refusal = cause;
        try {
          await room.sendSupportReport(details: details, words: 'Stuck here');
        } catch (e) {
          return e;
        }
        fail('The failed send looked like a success');
      }

      test('is reported with its cause, never the text of it', () async {
        final error = await failWith(
          MatrixException.fromJson({
            'errcode': 'M_LIMIT_EXCEEDED',
            'error': 'Stuck here',
          }),
        );
        expect((error as SupportMessageNotSentException).reportData, {
          'sendError': 'MatrixException',
          'errcode': 'M_LIMIT_EXCEEDED',
        });
        expect('$error', isNot(contains('Stuck here')));

        // As the SDK throws a forbidden send and a failed upload.
        final forbidden = await failWith(
          MatrixException.fromJson({
            'errcode': 'M_FORBIDDEN',
            'error': 'Stuck here',
          }),
          thrown: true,
        );
        expect((forbidden as SupportMessageNotSentException).reportData, {
          'sendError': 'MatrixException',
          'errcode': 'M_FORBIDDEN',
        });
        expect('$forbidden', isNot(contains('Stuck here')));

        final offline = await failWith(http.ClientException('No connection'));
        offline as SupportMessageNotSentException;
        expect(offline.reportData, {'sendError': 'ClientException'});
        expect(offline.reportLevel, SentryLevel.warning);

        final unknown = await failWith(null);
        unknown as SupportMessageNotSentException;
        expect(unknown.reportData, {'sendError': 'unrecorded'});
      });

      testWidgets('tells the user what stopped it', (tester) async {
        final l10n = L10nEn();
        late BuildContext context;
        await tester.pumpWidget(
          MaterialApp(
            localizationsDelegates: L10n.localizationsDelegates,
            supportedLocales: L10n.supportedLocales,
            home: Builder(
              builder: (c) {
                context = c;
                return const SizedBox();
              },
            ),
          ),
        );
        await tester.pumpAndSettle();
        String shown(Object? cause) =>
            SupportMessageNotSentException(cause).toLocalizedString(context);
        expect(
          shown(MatrixException.fromJson({'errcode': 'M_LIMIT_EXCEEDED'})),
          l10n.tooManyRequestsWarning,
        );
        expect(
          shown(http.ClientException('No connection')),
          l10n.noConnectionToTheServer,
        );
        expect(shown(null), l10n.oopsSomethingWentWrong);
      });
    });
  });
}

/// The support chat with its last step, the request to the server, recorded.
class _RecordingRoom extends Room {
  final List<Map<String, Object?>> sent;
  final bool Function() refuses;

  /// What the SDK keeps as the cause, if anything.
  final Object? Function() refusal;
  final bool Function() refusalIsThrown;

  _RecordingRoom(
    Client client,
    this.sent,
    this.refuses,
    this.refusal,
    this.refusalIsThrown,
  ) : super(id: '!support:fakeServer.notExisting', client: client);

  @override
  Future<String?> sendEvent(
    Map<String, dynamic> content, {
    String type = EventTypes.Message,
    String? txid,
    Event? inReplyTo,
    String? editEventId,
    String? threadRootEventId,
    String? threadLastEventId,
    bool displayPendingEvent = true,
  }) async {
    if (refuses()) {
      final error = refusal();
      if (error != null && refusalIsThrown()) throw error;
      if (error != null) lastSendEventFailure = (txid: txid!, error: error);
      return null;
    }
    sent.add(content);
    return '\$sent';
  }
}

/// The fake server, except that it takes uploads: the fake reads their bytes
/// as text, which a picture is not.
class _UploadServer extends http.BaseClient {
  final FakeMatrixApi _fake = FakeMatrixApi();

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async =>
      request.url.path.endsWith('/media/v3/upload')
      ? http.StreamedResponse(
          Stream.value(
            utf8.encode('{"content_uri": "mxc://pangea.chat/picture"}'),
          ),
          200,
        )
      : _fake.send(request);
}
