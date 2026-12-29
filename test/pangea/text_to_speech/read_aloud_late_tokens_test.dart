import 'dart:io';

import 'package:flutter/services.dart';

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_storage/get_storage.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/analytics/listening_exposure_buffer.dart';
import 'package:fluffychat/features/dosage/dosage_audio_buffer.dart';
import 'package:fluffychat/features/languages/language_model.dart';
import 'package:fluffychat/routes/chat/events/constants/message_constants.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';
import 'package:fluffychat/routes/chat/events/event_wrappers/pangea_message_event.dart';
import 'package:fluffychat/routes/chat/events/text_to_speech/message_read_aloud_controller.dart';
import 'package:fluffychat/routes/chat/events/text_to_speech/tts_controller.dart';
import 'package:fluffychat/widgets/matrix.dart';
import '../get_test_client.dart';
import 'fake_tts_engine.dart';
import 'tts_test_harness.dart';

/// #10357: a bot reply is read aloud as soon as it arrives, and its tokens may
/// come a moment later (#10012). The read still records the words heard, once
/// per read.
///
/// Everything arrives through real syncs, so these also pin that a sync's
/// events are in the timeline by the time the controller looks for tokens.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final tempDir = Directory.systemTemp.createTempSync('read_aloud_late_tokens');
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        (methodCall) async => tempDir.path,
      );

  const roomId = '!chat:fakeServer.notExisting';
  const botId = '@bot:fakeServer.notExisting';
  const replyId = r'$reply:fakeServer.notExisting';
  const text = 'gato duerme';

  late FakeTtsEngine engine;
  late Client client;
  late Room room;
  late Timeline timeline;
  late MessageReadAloudController controller;
  var suppressed = false;
  var syncs = 0;

  Map<String, dynamic> token(String content, int offset) => {
    'text': {'content': content, 'offset': offset, 'length': content.length},
    'lemma': {'text': content, 'save_vocab': true, 'form': content},
    'morph': {'Pos': 'NOUN'},
  };

  Map<String, dynamic> wireTokens({required bool empty}) => {
    'tkns': empty ? [] : [token('gato', 0), token('duerme', 5)],
    'detections': [
      {'lang_code': 'es', 'confidence': '1.0000'},
    ],
  };

  MatrixEvent matrixEvent(
    String type,
    String eventId,
    Map<String, dynamic> content,
  ) => MatrixEvent(
    type: type,
    eventId: eventId,
    senderId: botId,
    originServerTs: DateTime.now().add(const Duration(seconds: 1)),
    content: content,
  );

  MatrixEvent reply({required bool withTokens}) =>
      matrixEvent(EventTypes.Message, replyId, {
        'msgtype': MessageTypes.Text,
        'body': text,
        MessageConstants.tokensSent: wireTokens(empty: !withTokens),
      });

  MatrixEvent lateTokens({String eventId = r'$late:fakeServer.notExisting'}) =>
      matrixEvent(PangeaEventTypes.representation, eventId, {
        'm.relates_to': {
          'rel_type': PangeaEventTypes.representation,
          'event_id': replyId,
        },
        PangeaEventTypes.representation: {
          'lang': 'es',
          'txt': text,
          'snt': true,
          'tkns': wireTokens(empty: false),
        },
      });

  Future<void> settle() =>
      Future<void>.delayed(const Duration(milliseconds: 150));

  Future<void> sync(List<MatrixEvent> events) async {
    await client.handleSync(
      SyncUpdate(
        nextBatch: 'late_tokens_${syncs++}',
        rooms: RoomsUpdate(
          join: {
            roomId: JoinedRoomUpdate(
              timeline: TimelineUpdate(events: events, limited: false),
            ),
          },
        ),
      ),
    );
    await settle();
  }

  /// Words recorded as heard: two for each read of the reply.
  int heard() =>
      ListeningExposureBuffer.forAccount(
        client.userID!,
      )?.pendingExposuresFor('es') ??
      0;

  Future<void> tapReply() async {
    await controller.readSelectedMessage(
      PangeaMessageEvent(
        event: timeline.events.firstWhere((e) => e.eventId == replyId),
        timeline: timeline,
        ownMessage: false,
      ),
      isTutorial: false,
      tokenSelected: false,
    );
    await settle();
  }

  setUpAll(() async {
    dotenv.testLoad(
      mergeWith: {
        'CHOREO_API': 'https://choreo.test',
        'ANALYTICS_DUAL_WRITE_ENABLED': 'true',
        'DOSAGE_SIGNALS_ENABLED': 'true',
        'TEACHER_BFF_API': 'https://bff.test.example',
      },
    );
    await GetStorage.init('env_override');
    await GetStorage.init('phonetic_transcription_v2');
  });

  setUp(() async {
    DosageAudioBuffer.debugResetAccounts();
    ListeningExposureBuffer.debugResetAccounts();
    engine = FakeTtsEngine()..install();
    TtsController.deviceStartTimeout = const Duration(milliseconds: 60);
    TtsController.stopSettleTimeout = const Duration(milliseconds: 60);

    client = await getTestClient();
    MatrixState.pangeaController = PlayablePangeaController(
      client: client,
      userL2: LanguageModel(langCode: 'es', displayName: 'Spanish'),
    );
    await sync([]);
    room = client.getRoomById(roomId)!;
    timeline = await room.getTimeline();
    suppressed = false;
    controller = MessageReadAloudController(
      room: room,
      currentTimeline: () => timeline,
      isSuppressed: () => suppressed,
    )..start();
  });

  tearDown(() async {
    controller.dispose();
    await TtsController.forceStop();
    engine.uninstall();
    timeline.cancelSubscriptions();
    await client.dispose();
    TtsController.deviceStartTimeout = const Duration(seconds: 3);
    TtsController.stopSettleTimeout = const Duration(milliseconds: 300);
  });

  test('a read that ended before the tokens arrived records its words '
      'when they do, once', () async {
    await sync([reply(withTokens: false)]);
    expect(engine.spoken, hasLength(1), reason: 'the reply was read aloud');
    expect(heard(), 0, reason: 'its words are not known yet');

    await sync([lateTokens()]);
    expect(heard(), 2);

    await sync([lateTokens(eventId: r'$again:fakeServer.notExisting')]);
    expect(heard(), 2, reason: 'one read counts once');
    expect(engine.spoken, hasLength(1));
  });

  test(
    'tokens that arrive during the read are recorded when it ends',
    () async {
      engine.onSpeak = FakeSpeakBehavior.startAndHang;
      await sync([reply(withTokens: false)]);
      await sync([lateTokens()]);
      expect(heard(), 0, reason: 'the read has not ended');

      await engine.emit('speak.onComplete');
      await settle();
      expect(heard(), 2);
    },
  );

  test('a read with its tokens already there records once', () async {
    await sync([reply(withTokens: true)]);
    expect(engine.spoken, hasLength(1));
    expect(heard(), 2);

    await sync([lateTokens()]);
    expect(heard(), 2);
  });

  test('a later tap records its own read and not the first again', () async {
    await sync([reply(withTokens: false)]);
    await sync([lateTokens()]);
    expect(heard(), 2);

    await tapReply();
    expect(engine.spoken, hasLength(2));
    expect(heard(), 4);
  });

  test('two reads before the tokens arrive each record once', () async {
    await sync([reply(withTokens: false)]);
    await tapReply();
    expect(engine.spoken, hasLength(2));

    await sync([lateTokens()]);
    expect(heard(), 4);
  });

  test('an interrupted read records nothing when the tokens arrive', () async {
    engine.onSpeak = FakeSpeakBehavior.startAndHang;
    await sync([reply(withTokens: false)]);
    expect(engine.spoken, hasLength(1));
    controller.stopAndClear();
    await settle();

    await sync([lateTokens()]);
    expect(heard(), 0);
  });

  test('a reply that was not read records nothing', () async {
    suppressed = true;
    await sync([reply(withTokens: false)]);
    await sync([lateTokens()]);
    expect(engine.spoken, isEmpty);
    expect(heard(), 0);
  });

  test('a reply edited after the read records none of its new words', () async {
    const editId = r'$edit:fakeServer.notExisting';
    await sync([reply(withTokens: false)]);
    await sync([
      matrixEvent(EventTypes.Message, editId, {
        'msgtype': MessageTypes.Text,
        'body': '* perro',
        'm.new_content': {
          'msgtype': MessageTypes.Text,
          'body': 'perro',
          MessageConstants.tokensSent: {
            'tkns': [token('perro', 0)],
            'detections': [
              {'lang_code': 'es', 'confidence': '1.0000'},
            ],
          },
        },
        'm.relates_to': {
          'rel_type': RelationshipTypes.edit,
          'event_id': replyId,
        },
      }),
    ]);
    expect(engine.spoken, hasLength(1), reason: 'the edit is not read');
    expect(heard(), 0);
  });
}
