import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' show ClientException;
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fluffychat/features/moderation/moderation_refusal.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/utils/async_state.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/routes/chat/audio_player.dart';
import 'package:fluffychat/routes/chat/events/event_wrappers/pangea_message_event.dart';
import 'package:fluffychat/routes/chat/send_file_failure.dart';
import 'package:fluffychat/routes/chat/toolbar/reading_assistance/select_mode_controller.dart';
import 'fake_matrix.dart';
import 'get_test_client.dart';
import 'sentry_capture_harness.dart';

/// A voice message that can't be sent says so (#9969), like a photo or file.
void main() {
  const fileName = 'recording-6175551234.wav';
  final sentry = SentryCaptureHarness();
  late L10n l10n;
  late Client client;

  setUpAll(() async {
    dotenv.testLoad(mergeWith: {'SYNAPSE_URL': 'fakeserver.notexisting'});
    l10n = await lookupL10n(const Locale('en'));
  });

  setUp(() async {
    client = await getTestClient();
    ErrorHandler.resetReportedOnceKeysForTest();
    await sentry.init();
    sentry.events.clear();
  });

  tearDown(() async {
    await sentry.close();
    await client.dispose();
  });

  /// Sends a voice message from a chat the learner has left by the time the
  /// send ends with [result], and checks whether that [isReported].
  Future<String?> send(
    WidgetTester tester,
    FutureOr<String?> Function() result, {
    required bool isReported,
  }) async {
    late BuildContext chatContext;
    Widget app(Widget body) => MaterialApp(
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      home: Scaffold(body: body),
    );
    await tester.pumpWidget(
      app(
        Builder(
          builder: (context) {
            chatContext = context;
            return const SizedBox();
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    final scaffoldMessenger = ScaffoldMessenger.of(chatContext);
    await tester.pumpWidget(app(const Text('another page')));

    String? eventId;
    Future<void> sendMessage() async {
      eventId = await _Room(client, result).sendVoiceMessage(
        MatrixAudioFile(bytes: Uint8List(1), name: fileName),
        scaffoldMessenger: scaffoldMessenger,
        extraContent: {},
      );
    }

    await tester.runAsync(
      () => isReported
          ? sentry.capture(sendMessage)
          : sentry.expectNoReport(sendMessage),
    );
    await tester.pump(const Duration(milliseconds: 300));
    return eventId;
  }

  testWidgets('a message the SDK gives up on shows an error', (tester) async {
    expect(await send(tester, () => null, isReported: true), isNull);

    expect(find.text(l10n.oopsSomethingWentWrong), findsOneWidget);
    expect(sentry.events, hasLength(1));
  });

  testWidgets('a moderation refusal gives its reason', (tester) async {
    await send(
      tester,
      () => throw MatrixException.fromJson({
        'errcode': 'M_FORBIDDEN',
        'error': 'The server sentence',
        ModerationRefusal.ruleField: ModerationRefusal.profanity,
      }),
      isReported: true,
    );

    expect(find.text(l10n.moderationRefusedProfanity), findsOneWidget);
    expect(sentry.events, hasLength(1));
  });

  testWidgets('a lost connection is reported without the file name', (
    tester,
  ) async {
    await send(
      tester,
      () => throw ClientException(
        'Failed to fetch',
        Uri.parse('/upload?filename=$fileName'),
      ),
      isReported: true,
    );

    expect(find.text(l10n.noConnectionToTheServer), findsOneWidget);
    expect(sentry.events, hasLength(1));
    expect('${sentry.events.single.toJson()}', isNot(contains(fileName)));
  });

  testWidgets('signing out during the upload reports nothing', (tester) async {
    await send(tester, () async {
      await client.logout();
      return null;
    }, isReported: false);

    expect(find.byType(SnackBar), findsNothing);
  });

  testWidgets('a message that is sent shows nothing', (tester) async {
    expect(await send(tester, () => r'$sent', isReported: false), r'$sent');

    expect(find.byType(SnackBar), findsNothing);
  });

  testWidgets('opening an unsent message does not play it', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final store = await SharedPreferences.getInstance();
    final unsent = _UnsentEvent(Room(id: '!1:example.com', client: client));
    await tester.pumpWidget(
      TestMatrix(
        clients: [client],
        store: store,
        child: MaterialApp(
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: Scaffold(
            body: AudioPlayerWidget(
              unsent,
              color: Colors.black,
              linkColor: Colors.black,
              fontSize: 12,
              eventId: unsent.eventId,
              roomId: unsent.room.id,
              senderId: unsent.senderId,
              autoplay: true,
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));

    expect(unsent.downloads, 0);

    // Lets the timers that closing the app's root widget starts run out.
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 1));
  });

  // A Slider's value indicator lives in an OverlayPortal that is always
  // shown, and the portal's semantics node is the size of the nearest Overlay.
  // In a chat that was the whole chat panel, and on web the node took every
  // mouse click there (#10411).
  testWidgets("the seek bar's overlay layer is no bigger than the seek bar", (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final unsent = _UnsentEvent(Room(id: '!1:example.com', client: client));
    await tester.pumpWidget(
      TestMatrix(
        clients: [client],
        store: await SharedPreferences.getInstance(),
        child: MaterialApp(
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: Scaffold(
            body: AudioPlayerWidget(
              unsent,
              color: Colors.black,
              linkColor: Colors.black,
              fontSize: 12,
              eventId: unsent.eventId,
              roomId: unsent.room.id,
              senderId: unsent.senderId,
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));

    final seekBar = find.byType(Slider);
    final overlayLayer = find.descendant(
      of: seekBar,
      matching: find.byWidgetPredicate(
        (widget) => '${widget.runtimeType}' == '_DeferredLayout',
      ),
    );
    expect(overlayLayer, findsOneWidget);
    expect(tester.getSize(overlayLayer), tester.getSize(seekBar));

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 1));
  });

  test('opening an unsent message does not transcribe it', () async {
    TranscriptionLoader.readerLanguages = () => ('en', 'es');
    addTearDown(TranscriptionLoader.resetReaderLanguages);
    final room = Room(id: '!1:example.com', client: client);
    final unsent = _UnsentEvent(room);
    final timeline = await room.getTimeline();
    addTearDown(timeline.cancelSubscriptions);
    final controller = SelectModeController(
      PangeaMessageEvent(event: unsent, timeline: timeline, ownMessage: true),
    );
    addTearDown(controller.dispose);

    await controller.fetchTranscription();

    expect(unsent.downloads, 0);
    expect(controller.transcriptionState.value, isA<AsyncIdle>());
  });
}

class _Room extends Room {
  _Room(Client client, this.result)
    : super(id: '!1234:fakeServer.notExisting', client: client);

  final FutureOr<String?> Function() result;

  @override
  Future<String?> sendFileEvent(
    MatrixFile file, {
    String? txid,
    Event? inReplyTo,
    String? editEventId,
    int? shrinkImageMaxDimension,
    MatrixImageFile? thumbnail,
    Map<String, dynamic>? extraContent,
    String? threadRootEventId,
    String? threadLastEventId,
    bool displayPendingEvent = true,
  }) async => result();
}

/// A voice message whose upload failed, so it has no recording on the server.
class _UnsentEvent extends Event {
  _UnsentEvent(Room room)
    : super(
        type: EventTypes.Message,
        eventId: 'txid',
        senderId: room.client.userID!,
        originServerTs: DateTime.now(),
        content: {'msgtype': MessageTypes.Audio, 'body': 'recording.wav'},
        status: EventStatus.error,
        room: room,
      );

  int downloads = 0;

  @override
  Future<MatrixFile> downloadAndDecryptAttachment({
    bool getThumbnail = false,
    Future<Uint8List> Function(Uri)? downloadCallback,
    bool fromLocalStoreOnly = false,
    void Function(int)? onDownloadProgress,
  }) async {
    downloads++;
    return MatrixFile(bytes: Uint8List(1), name: 'recording.wav');
  }
}
