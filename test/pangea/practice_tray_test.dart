import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/languages/language_model.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/network/rate_limit_pause.dart';
import 'package:fluffychat/routes/chat/events/constants/message_constants.dart';
import 'package:fluffychat/routes/chat/events/event_wrappers/pangea_message_event.dart';
import 'package:fluffychat/routes/chat/events/models/language_detection_model.dart';
import 'package:fluffychat/routes/chat/events/models/pangea_token_model.dart';
import 'package:fluffychat/routes/chat/events/models/tokens_event_content_model.dart';
import 'package:fluffychat/routes/chat/toolbar/message_practice/message_practice_mode_enum.dart';
import 'package:fluffychat/routes/chat/toolbar/message_practice/practice_controller.dart';
import 'package:fluffychat/routes/chat/toolbar/message_practice/reading_assistance_input_bar.dart';
import 'package:fluffychat/routes/chat/toolbar/practice_exercises/practice_selection.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'fake_pangea_controller.dart';
import 'get_test_client.dart';

PangeaToken _token(String content, int offset) => PangeaToken.fromJson({
  'text': {'content': content, 'offset': offset, 'length': content.length},
  'lemma': {'text': content, 'save_vocab': true, 'form': content},
  'pos': 'NOUN',
  'morph': <String, dynamic>{},
});

/// The tray under a message being practised, on a message sent without its
/// word data. Such a message gets the data only once its toolbar opens, and
/// practice used to open before that with no exercises, looking finished.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Client client;
  late Timeline timeline;
  late PangeaMessageEvent message;
  late PracticeController practice;
  late int requests;

  setUpAll(() async {
    MatrixState.pangeaController = FakePangeaController(
      userL2: LanguageModel(langCode: 'es', displayName: 'Spanish'),
    );
    // Practice keeps what it picked in GetStorage, which asks for a folder.
    final tempDir = await Directory.systemTemp.createTemp('practice_tray');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (_) async => tempDir.path,
        );
  });

  setUp(() async {
    client = await getTestClient();
    final room = Room(id: '!practice:fakeServer.notExisting', client: client);
    timeline = await room.getTimeline();
    message = PangeaMessageEvent(
      event: Event(
        type: EventTypes.Message,
        eventId: r'$practice:fakeServer.notExisting',
        senderId: '@sender:fakeServer.notExisting',
        originServerTs: DateTime.now(),
        content: {'msgtype': MessageTypes.Text, 'body': 'Gato negro'},
        room: room,
      ),
      timeline: timeline,
      ownMessage: false,
    );
    requests = 0;
    practice = PracticeController(message, requestWordData: () => requests++);
  });

  tearDown(() async {
    practice.dispose();
    timeline.cancelSubscriptions();
    await client.dispose();
  });

  void addWordData() {
    message.event.content[MessageConstants.tokensSent] = PangeaMessageTokens(
      tokens: [_token('Gato', 0), _token('negro', 5)],
      detections: const [LanguageDetectionModel(langCode: 'es', confidence: 1)],
    ).toJson();
    message.updateLatestEdit();
  }

  Future<L10n> pumpTray(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: Scaffold(
          body: ReadingAssistanceInputBar(
            practice,
            maxWidth: 400,
            selectedToken: null,
            onClose: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return L10n.of(tester.element(find.byType(ReadingAssistanceInputBar)));
  }

  testWidgets('asks for a practice type before one is chosen', (tester) async {
    final l10n = await pumpTray(tester);

    expect(find.text(l10n.practiceChooseAType), findsOneWidget);
  });

  testWidgets('shows that a chosen type is loading until the word data is '
      'there', (tester) async {
    final l10n = await pumpTray(tester);

    practice.updateToolbarMode(MessagePracticeMode.wordMeaning);
    await tester.pump();

    expect(
      tester.getSemantics(find.bySemanticsLabel(l10n.loadingPleaseWait)),
      isSemantics(isLiveRegion: true),
    );
    expect(find.text(l10n.practiceChooseAType), findsNothing);
  });

  test('starts the chosen type on its first word once the word data is '
      'there', () async {
    practice.updateToolbarMode(MessagePracticeMode.wordMeaning);
    expect(practice.selectedSlotToken, isNull);

    addWordData();
    await practice.loadSelection();

    expect(practice.selectedSlotToken?.text.content, 'Gato');
    expect(practice.totalSteps, 2);
  });

  testWidgets('says the exercises could not be loaded when the word data '
      'never came', (tester) async {
    final l10n = await pumpTray(tester);
    practice.updateToolbarMode(MessagePracticeMode.wordMeaning);

    await practice.loadSelection();
    await tester.pump();

    expect(
      tester.getSemantics(find.text(l10n.errorFetchingExercise)),
      isSemantics(isLiveRegion: true),
    );
  });

  testWidgets('says to wait when the request for the word data was throttled', (
    tester,
  ) async {
    final l10n = await pumpTray(tester);
    practice.updateToolbarMode(MessagePracticeMode.wordMeaning);

    await practice.loadSelection(error: RateLimitedException());
    await tester.pump();

    expect(find.text(l10n.errorRateLimited), findsOneWidget);
  });

  test('has the toolbar ask again when a type is chosen after its request '
      'failed', () async {
    practice.updateToolbarMode(MessagePracticeMode.wordMeaning);
    expect(requests, 0, reason: 'the first request is still running');

    await practice.loadSelection();
    practice.updateToolbarMode(MessagePracticeMode.listening);

    expect(requests, 1);
    expect(practice.isSelectionLoading, isTrue);
  });

  testWidgets('says all done when no type has anything left', (tester) async {
    // A selection with nothing in any type: every type is finished, so there
    // is no practice to start.
    practice.practiceSelection = PracticeSelection({});
    final l10n = await pumpTray(tester);

    expect(find.text(l10n.allDone), findsOneWidget);
    expect(find.text(l10n.practiceChooseAType), findsNothing);
  });
}
