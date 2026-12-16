import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_storage/get_storage.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/activity_sessions/activity_call_copy.dart';
import 'package:fluffychat/features/languages/language_model.dart';
import 'package:fluffychat/features/subscription/controllers/subscription_controller.dart';
import 'package:fluffychat/features/user/user_controller.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/controllers/pangea_controller.dart';
import 'package:fluffychat/pangea/common/utils/async_state.dart';
import 'package:fluffychat/pangea/common/widgets/error_indicator.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';
import 'package:fluffychat/routes/chat/events/event_wrappers/pangea_message_event.dart';
import 'package:fluffychat/routes/chat/events/speech_to_text/speech_to_text_repo.dart';
import 'package:fluffychat/routes/chat/events/translation/full_text_translation_repo.dart';
import 'package:fluffychat/routes/chat/toolbar/layout/overlay_message.dart';
import 'package:fluffychat/routes/chat/toolbar/reading_assistance/select_mode_buttons.dart';
import 'package:fluffychat/routes/chat/toolbar/reading_assistance/select_mode_controller.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'get_test_client.dart';
import 'sentry_capture_harness.dart';

/// Translate on a voice message with no words: nothing is requested, saved,
/// reported or drawn. The choreographer answers such a recording with an empty
/// text, or with no results, and a translation of an empty text with a 500.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    final tempDir = await Directory.systemTemp.createTemp('stt_no_words');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (_) async => tempDir.path,
        );
    await GetStorage.init('env_override');
    dotenv.testLoad(mergeWith: {'CHOREO_API': 'https://api.test.pangea.chat'});
    MatrixState.pangeaController = _Reader();
  });

  group('requesting the translation', () {
    late Client client;
    late _SentEvents room;
    late Timeline timeline;
    late List<String> requests;
    final reports = SentryEventCounter();
    const translationPath = '/choreo/translation/direct';

    setUp(() async {
      client = await getTestClient();
      room = _SentEvents(id: '!voice:fakeServer.notExisting', client: client);
      timeline = await room.getTimeline();
      requests = [];
      await reports.init();
      await FullTextTranslationRepo.instance.clearCache();
      await SpeechToTextRepo.instance.clearCache();
    });

    tearDown(() async {
      timeline.cancelSubscriptions();
      await client.dispose();
      await reports.close();
    });

    /// Taps Translate on a recording the choreographer transcribes as
    /// [transcription], with its translation answered by [translationStatus].
    Future<AsyncState<String>> translate({
      Map<String, dynamic> content = const {},
      Map<String, dynamic> transcription = const {'results': []},
      int transcriptionStatus = 200,
      int translationStatus = 200,
    }) async {
      final controller = SelectModeController(
        PangeaMessageEvent(
          event: _Recording(content: content, room: room),
          timeline: timeline,
          ownMessage: false,
        ),
      );
      addTearDown(controller.dispose);
      await http.runWithClient(
        controller.fetchSpeechTranslation,
        () => MockClient((request) async {
          requests.add(request.url.path);
          final isTranslation = request.url.path == translationPath;
          return http.Response(
            jsonEncode(
              isTranslation
                  ? {
                      'translation': 'hello',
                      'translations': ['hello'],
                      'src_lang': 'es',
                    }
                  : transcription,
            ),
            isTranslation ? translationStatus : transcriptionStatus,
            request: request,
          );
        }),
      );
      // The save and the report are not awaited by the translation.
      await pumpEventQueue();
      return controller.speechTranslationState.value;
    }

    void expectNothingToTranslate(AsyncState<String> state) {
      expect(
        state,
        isA<AsyncLoaded<String>>().having((s) => s.value, 'value', isEmpty),
      );
      expect(requests, isNot(contains(translationPath)));
      expect(room.sent, isNot(contains(PangeaEventTypes.sttTranslation)));
      expect(reports.events, 0);
    }

    test('an empty transcript has nothing to translate', () async {
      final state = await translate(
        transcription: _transcript(''),
        translationStatus: 500,
      );
      expect(requests, hasLength(1), reason: 'it was transcribed');
      expectNothingToTranslate(state);
    });

    test('a transcription with no results has nothing to translate', () async {
      final state = await translate(translationStatus: 500);
      expect(requests, hasLength(1), reason: 'it was transcribed');
      expectNothingToTranslate(state);
    });

    test("a call's merged recording has nothing to translate", () async {
      final state = await translate(
        content: {
          ActivityCallCopy.marker: {'kind': ActivityCallCopy.mergedKind},
        },
      );
      expect(requests, isEmpty, reason: 'it is never transcribed');
      expectNothingToTranslate(state);
    });

    test('a recording with words is translated and saved', () async {
      final state = await translate(transcription: _transcript('hola'));

      expect(
        state,
        isA<AsyncLoaded<String>>().having((s) => s.value, 'value', 'hello'),
      );
      expect(requests, contains(translationPath));
      expect(room.sent, contains(PangeaEventTypes.sttTranslation));
    });

    test('a failed translation of real words is still an error', () async {
      final state = await translate(
        transcription: _transcript('hola'),
        translationStatus: 500,
      );

      expect(state, isA<AsyncError<String>>());
      expect(room.sent, isNot(contains(PangeaEventTypes.sttTranslation)));
      expect(reports.events, greaterThan(0));
    });

    test('a failed transcription is still an error', () async {
      final state = await translate(transcriptionStatus: 500);

      expect(state, isA<AsyncError<String>>());
      expect(reports.events, greaterThan(0));
    });
  });

  group('drawing the translation', () {
    const errorIconColor = Color(0xFF123456);

    Future<void> pump(WidgetTester tester, AsyncState<String> state) async {
      final controller = SelectModeController(_AnyMessage());
      addTearDown(controller.dispose);
      controller.selectedMode.value = SelectMode.speechTranslation;
      controller.speechTranslationState.value = state;
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: Center(
            child: MessageSelectModeContent(
              controller: controller,
              style: const TextStyle(),
              errorIconColor: errorIconColor,
              maxWidth: 300,
              minWidth: 100,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('an empty translation takes no space', (tester) async {
      await pump(tester, const AsyncLoaded(''));
      expect(tester.getSize(find.byType(MessageSelectModeContent)), Size.zero);
    });

    testWidgets('a translation is shown', (tester) async {
      await pump(tester, const AsyncLoaded('hello'));
      expect(find.text('hello'), findsOneWidget);
    });

    testWidgets('a failure says so', (tester) async {
      await pump(tester, AsyncError(Exception('500')));
      final l10n = L10n.of(tester.element(find.byType(ErrorIndicator)));
      expect(
        find.textContaining(l10n.translationError, findRichText: true),
        findsOneWidget,
      );
      expect(
        tester.widget<Icon>(find.byIcon(Icons.error)).color,
        errorIconColor,
      );
    });
  });
}

Map<String, dynamic> _transcript(String text) => {
  'results': [
    {
      'transcripts': [
        {
          'confidence': 90,
          'lang_code': 'es',
          'transcript': text,
          'words_per_hr': 100,
          'stt_tokens': <Map<String, dynamic>>[],
        },
      ],
    },
  ],
};

/// Another user's voice message that carries no transcript.
class _Recording extends Event {
  _Recording({required Map<String, dynamic> content, required super.room})
    : super(
        type: EventTypes.Message,
        eventId: r'$audio:fakeServer.notExisting',
        senderId: '@sender:fakeServer.notExisting',
        originServerTs: DateTime.now(),
        content: {'msgtype': 'm.audio', 'body': 'recording.wav', ...content},
      );

  @override
  Future<MatrixFile> downloadAndDecryptAttachment({
    bool getThumbnail = false,
    Future<Uint8List> Function(Uri)? downloadCallback,
    bool fromLocalStoreOnly = false,
    void Function(int)? onDownloadProgress,
  }) async => MatrixFile(
    bytes: Uint8List(1),
    name: 'recording.wav',
    mimeType: 'audio/wav',
  );
}

/// A room that keeps the type of each event sent to it.
class _SentEvents extends Room {
  _SentEvents({required super.id, required super.client});

  final List<String> sent = [];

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
    sent.add(type);
    return r'$sent:fakeServer.notExisting';
  }

  @override
  Future<Event?> getEventById(String eventID) async => Event(
    type: sent.last,
    eventId: eventID,
    senderId: client.userID!,
    originServerTs: DateTime.now(),
    content: const {},
    room: this,
  );
}

class _AnyMessage implements PangeaMessageEvent {
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

/// A subscribed, signed-in English speaker learning Spanish.
class _Reader implements PangeaController {
  @override
  final UserController userController = _ReaderSettings();

  @override
  final SubscriptionController subscriptionController = _Subscribed();

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _ReaderSettings implements UserController {
  @override
  LanguageModel get userL1 =>
      LanguageModel(langCode: 'en', displayName: 'English');

  @override
  LanguageModel get userL2 =>
      LanguageModel(langCode: 'es', displayName: 'Spanish');

  @override
  String get accessToken => 'syt_test_token';

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _Subscribed implements SubscriptionController {
  @override
  bool get showSubscriptionGatedContent => true;

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}
