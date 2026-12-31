import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_storage/get_storage.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:matrix/matrix.dart' hide Profile;

import 'package:fluffychat/features/analytics/construct_type_enum.dart';
import 'package:fluffychat/features/analytics/construct_use_model.dart';
import 'package:fluffychat/features/analytics/construct_use_type_enum.dart';
import 'package:fluffychat/features/analytics/constructs_model.dart';
import 'package:fluffychat/features/languages/language_model.dart';
import 'package:fluffychat/features/user/user_controller.dart';
import 'package:fluffychat/features/user/user_model.dart';
import 'package:fluffychat/pangea/common/controllers/pangea_controller.dart';
import 'package:fluffychat/pangea/common/models/llm_feedback_model.dart';
import 'package:fluffychat/pangea/common/network/pangea_http_exception.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/analytics_practice_data_service.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/analytics_practice_session_model.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/example_message_util.dart';
import 'package:fluffychat/routes/chat/events/constants/message_constants.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';
import 'package:fluffychat/routes/chat/events/event_wrappers/pangea_message_event.dart';
import 'package:fluffychat/routes/chat/events/models/language_detection_model.dart';
import 'package:fluffychat/routes/chat/events/models/pangea_token_model.dart';
import 'package:fluffychat/routes/chat/events/models/representation_content_model.dart';
import 'package:fluffychat/routes/chat/events/models/tokens_event_content_model.dart';
import 'package:fluffychat/routes/chat/events/repo/token_api_models.dart';
import 'package:fluffychat/routes/chat/events/repo/tokens_repo.dart';
import 'package:fluffychat/routes/chat/events/text_to_speech/text_to_speech_repo.dart';
import 'package:fluffychat/routes/chat/events/text_to_speech/text_to_speech_response_model.dart';
import 'package:fluffychat/routes/chat/events/translation/full_text_translation_repo.dart';
import 'package:fluffychat/routes/chat/events/translation/full_text_translation_response_model.dart';
import 'package:fluffychat/routes/chat/toolbar/practice_exercises/multiple_choice_practice_exercise_model.dart';
import 'package:fluffychat/routes/chat/toolbar/practice_exercises/practice_exercise_model.dart';
import 'package:fluffychat/widgets/matrix.dart';
import '../fake_pangea_controller.dart';
import '../get_test_client.dart';

/// Practice asks for the audio and translation of one message once per
/// exercise on it, at the same time and each through its own
/// [PangeaMessageEvent]. Each is saved to the room once.

/// The one room [FakeMatrixApi] accepts posts to.
const _roomId = '!1234:fakeServer.notExisting';
const _messageId = r'$message:fakeServer.notExisting';
const _editId = r'$edit:fakeServer.notExisting';
const _text = 'Hola a todos';

final _adios = PangeaToken.fromJson({
  'text': {'content': 'Adios', 'offset': 0, 'length': 5},
  'lemma': {'text': 'adios', 'save_vocab': true, 'form': 'Adios'},
  'pos': 'INTJ',
  'morph': <String, dynamic>{},
});

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _Homeserver homeserver;
  final learner = _Learner();
  late Client client;
  late Room room;
  late int choreoRequests;
  late int choreoStatus;
  void Function()? whenChoreoAnswers;

  setUpAll(() async {
    // `Environment.choreoApi` reads GetStorage, which asks for a folder.
    final tempDir = await Directory.systemTemp.createTemp('shared_requests');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (_) async => tempDir.path,
        );
    MatrixState.pangeaController = learner;
    dotenv.testLoad(mergeWith: {'CHOREO_API': 'https://choreo.test'});
    await GetStorage.init('env_override');
  });

  setUp(() async {
    (learner.userController as _LearnerSettings).userL2 =
        _LearnerSettings.plainSpanish;
    choreoRequests = 0;
    choreoStatus = 200;
    whenChoreoAnswers = null;
    homeserver = _Homeserver();
    client = await getTestClient(httpClient: homeserver);
    room = Room(id: _roomId, client: client);
    client.rooms.add(room);
    await TextToSpeechRepo.instance.clearCache();
    await FullTextTranslationRepo.instance.clearCache();
  });

  tearDown(() => client.dispose());

  Event textEvent(String id, Map<String, dynamic> content) => Event(
    type: EventTypes.Message,
    eventId: id,
    senderId: '@friend:fakeServer.notExisting',
    originServerTs: DateTime.now(),
    content: {'msgtype': MessageTypes.Text, 'body': _text, ...content},
    room: room,
  );

  Event edit(String text) => textEvent(_editId, {
    'm.new_content': {'msgtype': MessageTypes.Text, 'body': text},
    'm.relates_to': {
      'rel_type': RelationshipTypes.edit,
      'event_id': _messageId,
    },
  });

  /// One exercise's own wrapper of the message, on its own timeline.
  Future<PangeaMessageEvent> message({
    bool edited = false,
    Map<String, dynamic> content = const {},
  }) async {
    final timeline = await room.getTimeline();
    addTearDown(timeline.cancelSubscriptions);
    if (edited) {
      timeline.addAggregatedEvent(edit(_text));
    }
    return PangeaMessageEvent(
      event: textEvent(_messageId, content),
      timeline: timeline,
      ownMessage: false,
    );
  }

  Future<T> withChoreo<T>(Future<T> Function() work) => http.runWithClient(
    work,
    () => MockClient((request) async {
      choreoRequests++;
      whenChoreoAnswers?.call();
      if (choreoStatus != 200) {
        return http.Response('{"detail": "no"}', choreoStatus);
      }
      return http.Response(
        jsonEncode(
          request.url.path.endsWith('text_to_speech')
              ? {
                  'audio_content': base64Encode([1, 2, 3]),
                  'mime_type': 'audio/mpeg',
                  'duration_millis': 3000,
                  'wave_form': <int>[],
                  'file_extension': 'mp3',
                  'tts_tokens': <Map<String, dynamic>>[],
                }
              : {
                  'translation': 'Hello everyone',
                  'translations': ['Hello everyone'],
                  'src_lang': 'es',
                },
        ),
        200,
      );
    }),
  );

  /// Lets every unawaited post reach the room.
  Future<void> settle() =>
      Future<void>.delayed(const Duration(milliseconds: 300));

  test(
    'requests for one message at the same time post its audio once',
    () async {
      final messages = [await message(), await message(), await message()];

      final files = await withChoreo(
        () => Future.wait(messages.map((m) => m.requestTextToSpeech('es'))),
      );
      await settle();

      expect(files.map((f) => f.bytes), everyElement([1, 2, 3]));
      expect(homeserver.posts, [EventTypes.Message]);
    },
  );

  test('a request made while the audio is still being posted does not post it '
      'again, and the audio does not wait for the post', () async {
    homeserver.upload = Completer<void>();
    final first = await message();
    final second = await message();

    await withChoreo(() => first.requestTextToSpeech('es'));
    await withChoreo(() => second.requestTextToSpeech('es'));
    homeserver.upload!.complete();
    await settle();

    expect(homeserver.posts, [EventTypes.Message]);
  });

  test('once the audio is saved, a later request reads it', () async {
    await withChoreo(() async => (await message()).requestTextToSpeech('es'));
    await settle();
    await TextToSpeechRepo.instance.clearCache();

    final later = await message();
    final file = await withChoreo(() => later.requestTextToSpeech('es'));
    await settle();

    expect(file.bytes, [1, 2, 3]);
    expect(choreoRequests, 1);
    expect(homeserver.posts, [EventTypes.Message]);
  });

  test("an edited message's audio is found again", () async {
    final edited = await message(edited: true);
    await withChoreo(() => edited.requestTextToSpeech('es'));
    await settle();

    final later = await message(edited: true);
    await withChoreo(() => later.requestTextToSpeech('es'));
    await settle();

    expect(homeserver.posts, [EventTypes.Message]);
  });

  test('an edit that arrives while the audio is made does not get the old '
      "text's audio", () async {
    final edited = await message();
    whenChoreoAnswers = () {
      edited.timeline.addAggregatedEvent(edit('Adios'));
      whenChoreoAnswers = null;
    };

    await withChoreo(() => edited.requestTextToSpeech('es'));
    await settle();
    expect(edited.body, 'Adios');
    expect(edited.ttsEvents, isEmpty);

    await withChoreo(() => edited.requestTextToSpeech('es'));
    expect(choreoRequests, 2);
    await settle();
  });

  // #10025: choreo reads the message in the asking learner's accent, so audio
  // saved for one accent is not played to a learner with another.
  test('a learner with another accent gets audio of their own', () async {
    (learner.userController as _LearnerSettings).userL2 = LanguageModel(
      langCode: 'es-MX',
      displayName: 'Spanish',
    );
    await withChoreo(() async => (await message()).requestTextToSpeech('es'));
    await settle();

    (learner.userController as _LearnerSettings).userL2 =
        _LearnerSettings.plainSpanish;
    await TextToSpeechRepo.instance.clearCache();
    final later = await message();
    await withChoreo(() => later.requestTextToSpeech('es'));
    await settle();

    expect(choreoRequests, 2);
    expect(homeserver.posts, hasLength(2));
  });

  test('each language of a message gets its own audio', () async {
    final messages = [await message(), await message()];

    await withChoreo(
      () => Future.wait([
        messages[0].requestTextToSpeech('es'),
        messages[1].requestTextToSpeech('fr'),
      ]),
    );
    await settle();

    expect(homeserver.posts, hasLength(2));
  });

  test(
    'a failed audio request fails every caller and can be retried',
    () async {
      choreoStatus = 502;
      final messages = [await message(), await message()];

      Future<Object?> failure(PangeaMessageEvent m) async {
        try {
          await m.requestTextToSpeech('es');
          return null;
        } catch (e) {
          // Straight from the failure, before anything else runs.
          choreoStatus = 200;
          expect((await m.requestTextToSpeech('es')).bytes, [1, 2, 3]);
          return e;
        }
      }

      final failures = await withChoreo(
        () => Future.wait(messages.map(failure)),
      );
      await settle();

      expect(failures, everyElement(isA<PangeaHttpException>()));
      expect(homeserver.posts, [EventTypes.Message]);
    },
  );

  test('translations of one message at the same time post one '
      'representation', () async {
    final messages = [await message(), await message(), await message()];

    final translations = await withChoreo(
      () => Future.wait(messages.map((m) => m.requestTranslationByL1())),
    );
    await settle();

    expect(
      translations.map((t) => t.bestTranslation),
      everyElement('Hello everyone'),
    );
    expect(homeserver.posts, [PangeaEventTypes.representation]);
  });

  test('an exercise that looked at the message before its translation was '
      'saved finds it', () async {
    final first = await message();
    final second = await message();
    expect(second.representations, isEmpty);

    await withChoreo(first.requestTranslationByL1);
    await settle();
    await withChoreo(second.requestTranslationByL1);
    await settle();

    expect(homeserver.posts, [PangeaEventTypes.representation]);
  });

  test(
    'a translation keeps the words the toolbar got for the message',
    () async {
      final shown = await message(
        content: {
          MessageConstants.tokensSent: PangeaMessageTokens(
            tokens: const [],
            detections: const [
              LanguageDetectionModel(langCode: 'es', confidence: 1),
            ],
          ).toJson(),
        },
      );
      await TokensRepo.instance.setCached(
        TokensRequestModel(
          fullText: _text,
          langCode: 'es',
          senderL1: 'en',
          senderL2: 'es',
        ),
        TokensResponseModel(
          lang: 'es',
          detections: const [
            LanguageDetectionModel(langCode: 'es', confidence: 1),
          ],
          tokens: [
            PangeaToken.fromJson({
              'text': {'content': 'Hola', 'offset': 0, 'length': 4},
              'lemma': {'text': 'hola', 'save_vocab': true, 'form': 'Hola'},
              'pos': 'INTJ',
              'morph': <String, dynamic>{},
            }),
          ],
        ),
      );
      await withChoreo(shown.requestDisplayTokens);
      expect(shown.messageDisplayRepresentation?.tokens, hasLength(1));

      await withChoreo(shown.requestTranslationByL1);
      await settle();

      expect(shown.messageDisplayRepresentation?.tokens, hasLength(1));
    },
  );

  test('a translation asked for with feedback is its own request', () async {
    final messages = [await message(), await message()];
    final previous = FullTextTranslationResponseModel(
      translation: 'Hi',
      translations: const ['Hi'],
      source: 'es',
    );

    await withChoreo(
      () => Future.wait([
        messages[0].requestTranslationByL1(),
        messages[1].requestTranslationByL1(
          feedback: [
            LLMFeedbackModel(
              feedback: 'too short',
              content: previous,
              contentToJson: (c) => c.toJson(),
            ),
          ],
        ),
      ]),
    );
    await settle();

    expect(choreoRequests, 2);
  });

  /// The message, its saved audio and translation and (if [withEdit]) an
  /// edit, then [newer] messages, as a sync stores them on the device.
  Future<void> seed({
    required int newer,
    bool withEdit = false,
    bool savedOnEdit = false,
    int audioMillis = 3000,
    int tokenCount = 1,
  }) async {
    var at = DateTime.now().millisecondsSinceEpoch - 100000;
    MatrixEvent e(String id, String type, Map<String, dynamic> content) =>
        MatrixEvent(
          type: type,
          eventId: id,
          senderId: '@friend:fakeServer.notExisting',
          originServerTs: DateTime.fromMillisecondsSinceEpoch(at++),
          content: content,
        );
    final adiosTokens = PangeaMessageTokens(
      tokens: [for (var i = 0; i < tokenCount; i++) _adios],
      detections: const [LanguageDetectionModel(langCode: 'es', confidence: 1)],
    ).toJson();
    final attached = [
      e(_messageId, EventTypes.Message, {'msgtype': 'm.text', 'body': _text}),
      e(r'$audio', EventTypes.Message, {
        'msgtype': 'm.audio',
        'body': 'a.mp3',
        'url': 'mxc://fakeServer.notExisting/audio',
        'info': {'mimetype': 'audio/mpeg', 'duration': audioMillis},
        MessageConstants.transcription: PangeaAudioEventData(
          text: savedOnEdit ? 'Adios' : _text,
          langCode: 'es',
          tokens: const [],
        ).toJson(),
        'm.relates_to': {
          'rel_type': PangeaEventTypes.textToSpeech,
          'event_id': savedOnEdit ? _editId : _messageId,
        },
      }),
      e(r'$rep', PangeaEventTypes.representation, {
        PangeaEventTypes.representation: PangeaRepresentation(
          langCode: 'en',
          text: 'Hello everyone',
          originalSent: false,
          originalWritten: false,
        ).toJson(),
        'm.relates_to': {
          'rel_type': PangeaEventTypes.representation,
          'event_id': savedOnEdit ? _editId : _messageId,
        },
      }),
      if (withEdit)
        e(_editId, EventTypes.Message, {
          'msgtype': 'm.text',
          'body': '* Adios',
          // A sent edit carries its content twice, inside and out.
          MessageConstants.tokensSent: adiosTokens,
          'm.new_content': {
            'msgtype': 'm.text',
            'body': 'Adios',
            MessageConstants.tokensSent: adiosTokens,
          },
          'm.relates_to': {'rel_type': 'm.replace', 'event_id': _messageId},
        }),
    ];
    homeserver.related = attached.skip(1).toList();
    final events = [
      ...attached,
      for (var i = 0; i < newer; i++)
        e('\$n$i', EventTypes.Message, {'msgtype': 'm.text', 'body': '$i'}),
    ];
    await client.handleSync(
      SyncUpdate(
        nextBatch: 'b',
        rooms: RoomsUpdate(
          join: {
            _roomId: JoinedRoomUpdate(timeline: TimelineUpdate(events: events)),
          },
        ),
      ),
    );
  }

  /// The seeded message as one practice exercise loads it.
  Future<PangeaMessageEvent> practiceMessage() async {
    final stored = client.getRoomById(_roomId)!;
    final timeline = await stored.getTimeline();
    addTearDown(timeline.cancelSubscriptions);
    return PangeaMessageEvent(
      event: (await stored.getEventById(_messageId))!,
      timeline: timeline,
      ownMessage: false,
    );
  }

  for (final withEdit in [false, true]) {
    final name = withEdit ? 'an edited message' : 'a message';

    test('practice on $name older than the loaded events uses its saved '
        'audio and translation, for one request', () async {
      await seed(newer: 40, withEdit: withEdit);
      final exercises = [await practiceMessage(), await practiceMessage()];

      final results = await withChoreo(
        () => Future.wait(
          exercises.map((m) async {
            final audio = await m.requestTextToSpeech('es');
            return (audio, await m.requestTranslationByL1());
          }),
        ),
      );
      await settle();

      expect(results.map((r) => r.$1.bytes), everyElement([1, 2, 3]));
      expect(
        results.map((r) => r.$2.bestTranslation),
        everyElement('Hello everyone'),
      );
      // The version the exercises picked their words from.
      expect(exercises.map((m) => m.body), everyElement(_text));
      expect(choreoRequests, 0);
      expect(homeserver.posts, isEmpty);
      expect(homeserver.relationReads, hasLength(1));
      expect(homeserver.relationReads.single.queryParameters['limit'], '100');
    });
  }

  final listening = VocabAudioPracticeExerciseModel(
    tokens: [_adios],
    langCode: 'es',
    multipleChoiceContent: MultipleChoicePracticeExercise(
      choices: {'adios'},
      answers: {'adios'},
    ),
    roomId: _roomId,
    eventId: _editId,
    exampleMessage: const ExampleMessageInfo(exampleMessage: []),
  );

  for (final (millis, tokens, reason) in [
    (2000, 1, 'too_short'),
    (3000, 26, 'too_long'),
    (2001, 25, null),
  ]) {
    test('a message of $tokens tokens and $millis ms is '
        '${reason ?? 'usable'} for listening', () async {
      await seed(
        newer: 5,
        withEdit: true,
        savedOnEdit: true,
        audioMillis: millis,
        tokenCount: tokens,
      );
      learner.matrixState = FakePangeaController(client: client).matrixState;
      final load = withChoreo(
        () => AnalyticsPracticeDataService().prefetchExerciseInfo(listening),
      );

      reason == null
          ? await load
          : await expectLater(
              load,
              throwsA(
                isA<UnusableListeningMessageException>().having(
                  (e) => e.reason,
                  'reason',
                  reason,
                ),
              ),
            );
      await settle();
    });
  }

  test('a message found unusable is not picked as the example again', () async {
    await seed(newer: 5, withEdit: true);
    learner.matrixState = FakePangeaController(client: client).matrixState;
    final construct = ConstructUses(
      uses: [
        OneConstructUse(
          useType: ConstructUseTypeEnum.wa,
          constructType: ConstructTypeEnum.vocab,
          lemma: 'adios',
          form: 'Adios',
          category: 'INTJ',
          xp: 1,
          metadata: ConstructUseMetaData(
            roomId: _roomId,
            eventId: _editId,
            timeStamp: DateTime.now(),
          ),
        ),
      ],
      constructType: ConstructTypeEnum.vocab,
      lemma: 'adios',
      category: 'INTJ',
    );

    final example = await ExampleMessageUtil.getAudioExampleMessage(construct);
    expect(example, isNotNull);
    expect(
      await ExampleMessageUtil.getAudioExampleMessage(
        construct,
        exceptIds: {example!.eventId!},
      ),
      isNull,
    );
  });

  for (final newer in [5, 40]) {
    test('a listening exercise made from an edit finds what is saved on the '
        'edit, with $newer newer events', () async {
      await seed(newer: newer, withEdit: true, savedOnEdit: true);
      learner.matrixState = FakePangeaController(client: client).matrixState;
      final exercise = VocabAudioPracticeExerciseModel(
        tokens: [_adios],
        langCode: 'es',
        multipleChoiceContent: MultipleChoicePracticeExercise(
          choices: {'adios'},
          answers: {'adios'},
        ),
        roomId: _roomId,
        eventId: _editId,
        exampleMessage: const ExampleMessageInfo(exampleMessage: []),
      );
      final data = AnalyticsPracticeDataService();

      await withChoreo(() => data.prefetchExerciseInfo(exercise));
      await settle();

      expect(data.getAudioFile(exercise)?.bytes, [1, 2, 3]);
      expect(data.getAudioTranslation(exercise), 'Hello everyone');
      expect(choreoRequests, 0);
      expect(homeserver.posts, isEmpty);
    });
  }

  test('an older message with nothing saved is asked about once', () async {
    await seed(newer: 40);
    homeserver.related = [];
    final exercise = await practiceMessage();

    await withChoreo(() => exercise.requestTextToSpeech('es'));
    await withChoreo(exercise.requestTranslationByL1);
    await settle();

    expect(homeserver.relationReads, hasLength(1));
    expect(
      homeserver.posts,
      unorderedEquals([EventTypes.Message, PangeaEventTypes.representation]),
    );
  });

  test('a message among the loaded events needs no request', () async {
    await seed(newer: 5);
    final exercise = await practiceMessage();

    await withChoreo(() => exercise.requestTextToSpeech('es'));
    await withChoreo(() => exercise.requestTextToSpeech('fr'));
    await withChoreo(exercise.requestTranslationByL1);
    await settle();

    expect(homeserver.relationReads, isEmpty);
  });

  test('when the server cannot say what is saved, the audio is made', () async {
    await seed(newer: 40);
    homeserver.related = null;
    final exercise = await practiceMessage();

    final audio = await withChoreo(() => exercise.requestTextToSpeech('es'));
    await settle();

    expect(audio.bytes, [1, 2, 3]);
    expect(choreoRequests, 1);
    expect(homeserver.posts, [EventTypes.Message]);
  });

  test('where the learner may not post, an edit that arrives while the '
      "translation is made does not get the old text's translation", () async {
    room.setState(
      Event(
        type: EventTypes.RoomPowerLevels,
        content: {'events_default': 50},
        stateKey: '',
        senderId: '@friend:fakeServer.notExisting',
        eventId: r'$powerLevels',
        originServerTs: DateTime.now(),
        room: room,
      ),
    );
    final edited = await message();
    whenChoreoAnswers = () {
      edited.timeline.addAggregatedEvent(edit('Adios'));
      // What a rebuild reads once the edit is here.
      edited.updateLatestEdit();
      edited.representations;
      whenChoreoAnswers = null;
    };

    await withChoreo(edited.requestTranslationByL1);
    expect(edited.body, 'Adios');
    expect(edited.representations, isEmpty);
    edited.updateLatestEdit();
    expect(edited.representations, isEmpty);

    await withChoreo(edited.requestTranslationByL1);
    expect(choreoRequests, 2);
    expect(homeserver.posts, isEmpty);
  });

  test('an edit that arrives while the translation is made does not get the '
      "old text's translation", () async {
    final edited = await message();
    whenChoreoAnswers = () {
      edited.timeline.addAggregatedEvent(edit('Adios'));
      whenChoreoAnswers = null;
    };

    await withChoreo(edited.requestTranslationByL1);
    await settle();
    expect(edited.body, 'Adios');

    await withChoreo(edited.requestTranslationByL1);
    await settle();
    expect(choreoRequests, 2);
    expect(homeserver.postedOn, [_messageId, _editId]);
  });
}

/// Serves every request with [FakeMatrixApi], plus the media it has no answer
/// for. Records the event type of every post.
class _Homeserver extends http.BaseClient {
  final _fake = FakeMatrixApi();
  final posts = <String>[];

  /// The message each post is attached to.
  final postedOn = <String?>[];

  /// What the server has attached to the message, or null when it cannot say.
  List<MatrixEvent>? related = [];
  final relationReads = <Uri>[];

  /// When set, an upload waits for it.
  Completer<void>? upload;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final path = request.url.pathSegments;
    if (path.contains('upload')) {
      await upload?.future;
      return _answer(
        request,
        utf8.encode('{"content_uri": "mxc://fakeServer.notExisting/audio"}'),
      );
    }
    if (path.contains('download')) return _answer(request, [1, 2, 3]);

    if (path.contains('relations')) {
      relationReads.add(request.url);
      final events = related;
      if (events == null) {
        return _answer(
          request,
          utf8.encode('{"errcode": "M_UNKNOWN", "error": "no"}'),
          status: 500,
        );
      }
      return _answer(
        request,
        utf8.encode(
          jsonEncode({
            'chunk': [
              for (final e in events.reversed)
                {...e.toJson(), 'room_id': _roomId},
            ],
          }),
        ),
      );
    }

    final send = path.indexOf('send');
    if (request.method == 'PUT' && send > 0) {
      posts.add(path[send + 1]);
      final content = jsonDecode((request as http.Request).body) as Map;
      postedOn.add((content['m.relates_to'] as Map?)?['event_id'] as String?);
    }
    return _fake.send(request);
  }

  http.StreamedResponse _answer(
    http.BaseRequest request,
    List<int> body, {
    int status = 200,
  }) => http.StreamedResponse(Stream.value(body), status, request: request);
}

/// A learner of Spanish whose base language is English.
class _Learner implements PangeaController {
  @override
  final UserController userController = _LearnerSettings();

  @override
  MatrixState matrixState = FakePangeaController().matrixState;

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _LearnerSettings implements UserController {
  @override
  final LanguageModel userL1 = LanguageModel(
    langCode: 'en',
    displayName: 'English',
  );

  /// Plain Spanish unless a test gives the learner an accent.
  @override
  LanguageModel userL2 = plainSpanish;

  static final plainSpanish = LanguageModel(
    langCode: 'es',
    displayName: 'Spanish',
  );

  @override
  String get userL1Code => userL1.langCode;

  @override
  String get userL2Code => userL2.langCode;

  @override
  String get accessToken => 'test-token';

  /// No voice picked (#10025).
  @override
  Profile get profile => Profile(userSettings: UserSettings());

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}
