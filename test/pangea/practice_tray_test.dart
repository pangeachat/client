import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/config/app_config.dart';
import 'package:fluffychat/features/instructions/instructions_inline_tooltip.dart';
import 'package:fluffychat/features/languages/language_model.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/network/rate_limit_pause.dart';
import 'package:fluffychat/routes/chat/events/constants/message_constants.dart';
import 'package:fluffychat/routes/chat/events/event_wrappers/pangea_message_event.dart';
import 'package:fluffychat/routes/chat/events/models/language_detection_model.dart';
import 'package:fluffychat/routes/chat/events/models/pangea_token_model.dart';
import 'package:fluffychat/routes/chat/events/models/tokens_event_content_model.dart';
import 'package:fluffychat/routes/chat/toolbar/message_practice/message_practice_mode_enum.dart';
import 'package:fluffychat/routes/chat/toolbar/message_practice/practice_bar.dart';
import 'package:fluffychat/routes/chat/toolbar/message_practice/practice_controller.dart';
import 'package:fluffychat/routes/chat/toolbar/message_practice/practice_header.dart';
import 'package:fluffychat/routes/chat/toolbar/message_practice/practice_scroll_area.dart';
import 'package:fluffychat/routes/chat/toolbar/message_practice/reading_assistance_input_bar.dart';
import 'package:fluffychat/routes/chat/toolbar/message_practice/token_practice_button.dart';
import 'package:fluffychat/routes/chat/toolbar/message_practice/toolbar_button.dart';
import 'package:fluffychat/routes/chat/toolbar/practice_exercises/practice_selection.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'fake_pangea_controller.dart';
import 'get_test_client.dart';
import 'glow_ring.dart';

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

  void setWindow(WidgetTester tester, Size window) {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = window;
    addTearDown(tester.view.reset);
  }

  testWidgets('keeps the tray small on a short screen', (tester) async {
    setWindow(tester, const Size(1280, 500));
    await pumpTray(tester);
    final dumbbell = find.byIcon(Symbols.fitness_center);
    final tray = find
        .descendant(
          of: find.byType(ReadingAssistanceInputBar),
          matching: find.byType(Material),
        )
        .first;

    expect(tester.widget<Icon>(dumbbell).size, shortScreenPracticeIconSize);
    expect(tester.getSize(tray).height, shortScreenMinContentHeight);

    tester.view.physicalSize = const Size(1280, 900);
    await tester.pumpAndSettle();

    expect(tester.widget<Icon>(dumbbell).size, practiceIconSize);
    expect(
      tester.getSize(tray).height,
      AppConfig.readingAssistanceInputBarHeight,
    );
  });

  /// The close used to sit beside the types on the dark backdrop, where an
  /// instructor could not find it (#10024).
  group('the bar and the types above the message', () {
    Future<L10n> pumpChrome(
      WidgetTester tester, {
      Size window = const Size(1280, 900),
      VoidCallback? onClose,
    }) async {
      setWindow(tester, window);
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          // The app's bars are taller on a wide screen.
          theme: ThemeData(appBarTheme: const AppBarTheme(toolbarHeight: 72)),
          home: Scaffold(
            body: Column(
              children: [
                PracticeBar(practice, onClose: onClose ?? () {}),
                PracticeHeader(practice),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return L10n.of(tester.element(find.byType(PracticeBar)));
    }

    testWidgets('puts the way out at the start of the bar', (tester) async {
      var closed = 0;
      final l10n = await pumpChrome(tester, onClose: () => closed++);
      final close = find.byTooltip(l10n.closePractice);

      expect(
        find.descendant(of: find.byType(PracticeBar), matching: close),
        findsOneWidget,
      );
      expect(
        tester.getCenter(close).dx,
        lessThan(tester.getCenter(find.text(l10n.practice)).dx),
      );

      await tester.tap(close);
      expect(closed, 1);
    });

    testWidgets('shows in the bar how far the chosen type has got', (
      tester,
    ) async {
      final l10n = await pumpChrome(tester);
      practice.updateToolbarMode(MessagePracticeMode.wordMeaning);
      addWordData();
      // Picking the words reads and writes storage, which the test's fake
      // clock never runs.
      await tester.runAsync(practice.loadSelection);
      await tester.pump();

      expect(
        find.descendant(
          of: find.byType(PracticeBar),
          matching: find.text(l10n.practiceStepProgress(0, 2)),
        ),
        findsOneWidget,
      );
    });

    testWidgets('keeps the four types together, without the way out', (
      tester,
    ) async {
      final l10n = await pumpChrome(tester);
      final header = find.byType(PracticeHeader);

      expect(
        find.descendant(of: header, matching: find.byType(ToolbarButton)),
        findsNWidgets(4),
      );
      expect(
        find.descendant(
          of: header,
          matching: find.byTooltip(l10n.closePractice),
        ),
        findsNothing,
      );
    });

    testWidgets("puts the chosen type's tip under the types", (tester) async {
      await pumpChrome(tester);
      final tip = find.descendant(
        of: find.byType(PracticeHeader),
        matching: find.byType(InstructionsInlineTooltip),
      );

      expect(tip, findsNothing, reason: 'no type is chosen yet');

      practice.updateToolbarMode(MessagePracticeMode.wordMeaning);
      await tester.pump();

      expect(tip, findsOneWidget);
      expect(
        tester.getTopLeft(tip).dy,
        greaterThanOrEqualTo(
          tester.getBottomLeft(find.byType(ToolbarButton).first).dy,
        ),
      );
    });

    testWidgets('gives the bar the standard height on a short screen', (
      tester,
    ) async {
      await pumpChrome(tester, window: const Size(1280, 500));
      expect(tester.getSize(find.byType(AppBar)).height, kToolbarHeight);

      await pumpChrome(tester);
      expect(tester.getSize(find.byType(AppBar)).height, 72);
    });
  });

  group('the space under the practice bar', () {
    // The bar has to show on the dark backdrop, so it is the light fixed
    // colour, not the theme's grey.
    PaintPattern paintsScrollbar(WidgetTester tester) => paints
      ..rrect(
        color: Theme.of(
          tester.element(find.byType(PracticeScrollArea)),
        ).colorScheme.primaryFixedDim,
      );

    Future<void> pumpArea(WidgetTester tester, double exerciseHeight) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              height: 300,
              child: PracticeScrollArea(
                child: SizedBox(width: 200, height: exerciseHeight),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('shows its scrollbar when the exercise does not fit', (
      tester,
    ) async {
      await pumpArea(tester, 600);
      expect(find.byType(PracticeScrollArea), paintsScrollbar(tester));
    });

    testWidgets('shows no scrollbar when the exercise fits', (tester) async {
      await pumpArea(tester, 200);
      expect(find.byType(PracticeScrollArea), isNot(paints..rrect()));
    });
  });

  /// The learner's own bubble and an activity plan's are primary, where a
  /// primary glow did not show, so their blanks glow in the text colour
  /// (#10003).
  group('the glow around a blank', () {
    const textColor = Color(0xFFFFFFFF);

    /// The first blank of the message's meaning practice, with none chosen,
    /// a little way into its glow.
    Future<void> pumpGlowingBlank(
      WidgetTester tester, {
      bool ownMessage = false,
    }) async {
      addWordData();
      final controller = PracticeController(
        PangeaMessageEvent(
          event: message.event,
          timeline: timeline,
          ownMessage: ownMessage,
        ),
        requestWordData: () {},
      );
      addTearDown(controller.dispose);
      controller.updateToolbarMode(MessagePracticeMode.wordMeaning);
      await tester.runAsync(controller.loadSelection);
      final blank = controller.selectedSlotToken!;
      // A mode opens on its first blank. The blanks glow only while none is
      // chosen, so this clears it.
      controller.onSlotSelect(blank);

      await tester.pumpWidget(
        MaterialApp(
          home: Material(
            child: Center(
              child: TokenPracticeButton(
                controller: controller,
                token: blank,
                textStyle: const TextStyle(fontSize: 16),
                width: 60,
                textColor: textColor,
              ),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 300));
    }

    Color glowColor(WidgetTester tester) =>
        GlowRing.of(tester)!.color.withValues(alpha: 1.0);

    testWidgets("glows in primary on someone else's message", (tester) async {
      await pumpGlowingBlank(tester);
      final theme = Theme.of(tester.element(find.byType(TokenPracticeButton)));
      expect(glowColor(tester), isSameColorAs(theme.colorScheme.primary));
    });

    testWidgets("glows in the text colour on the learner's own message", (
      tester,
    ) async {
      await pumpGlowingBlank(tester, ownMessage: true);
      expect(glowColor(tester), isSameColorAs(textColor));
    });

    testWidgets('glows in the text colour on an activity plan', (tester) async {
      message.event.content[MessageConstants.messageTags] =
          MessageConstants.messageTagActivityPlan;
      await pumpGlowingBlank(tester);
      expect(glowColor(tester), isSameColorAs(textColor));
    });
  });

  group('the box above a word', () {
    // A laptop shows a 26 px emoji, taller than a short screen's 30 px blank.
    Future<double> emojiBoxHeight(
      WidgetTester tester, {
      required bool growsWithText,
    }) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Material(
            child: Center(
              child: PracticeButtonBox(
                height: shortScreenTokenButtonHeight,
                growsWithText: growsWithText,
                child: const Text('👕', style: TextStyle(fontSize: 26)),
              ),
            ),
          ),
        ),
      );
      return tester.getSize(find.byType(PracticeButtonBox)).height;
    }

    testWidgets('grows to fit a finished word\'s emoji', (tester) async {
      final height = await emojiBoxHeight(tester, growsWithText: true);
      expect(height, tester.getSize(find.text('👕')).height);
      expect(height, greaterThan(shortScreenTokenButtonHeight));
    });

    testWidgets('keeps a blank at the blanks\' height', (tester) async {
      final height = await emojiBoxHeight(tester, growsWithText: false);
      expect(height, shortScreenTokenButtonHeight);
    });
  });
}
