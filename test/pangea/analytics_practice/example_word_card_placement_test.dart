import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_storage/get_storage.dart';
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fluffychat/config/app_config.dart';
import 'package:fluffychat/features/overlay/message_card_clearance.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/lemmas/lemma.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/analytics_practice_session_model.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/example_message_bubble.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/example_message_words.dart';
import 'package:fluffychat/routes/chat/events/models/pangea_token_model.dart';
import 'package:fluffychat/routes/chat/events/models/pangea_token_text_model.dart';
import 'package:fluffychat/routes/chat/toolbar/word_card/word_zoom_widget.dart';
import 'package:fluffychat/widgets/matrix.dart';
import '../get_test_client.dart';
import '../word_card_test_matrix.dart';

/// A word card opened from a practice example opens clear of the whole
/// example, as the chat toolbar's card opens clear of the selected message,
/// across screen sizes, positions, message lengths, device text sizes and
/// text directions. Where no side of the message has room for the card, it
/// keeps the tapped word clear and stays on screen.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  ExampleMessageInfo example(List<String> words) {
    final tokens = <PangeaToken>[];
    var offset = 0;
    for (final w in words) {
      tokens.add(
        PangeaToken(
          text: PangeaTokenText(content: w, offset: offset, length: w.length),
          lemma: Lemma(text: w, saveVocab: true, form: w),
          pos: 'NOUN',
          morph: const {},
        ),
      );
      offset += w.length + 1;
    }
    return ExampleMessageInfo(
      exampleMessage: [TextSpan(text: words.join(' '))],
      tokens: tokens,
      // The second word is the practised one, which opens no card.
      targetOffset: tokens[1].text.offset,
    );
  }

  const oneLine = ['hola', 'perro', 'gato'];
  final multiLine = [
    for (var i = 0; i < 6; i++) ...['perro$i', 'gato$i', 'come$i'],
  ];

  late Client client;
  late SharedPreferences store;

  setUpAll(() async {
    final tempDir = await Directory.systemTemp.createTemp('example_place');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (methodCall) async => tempDir.path,
        );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('flutter_tts'), (
          methodCall,
        ) async {
          return methodCall.method.startsWith('get') ? [] : 1;
        });
    await GetStorage.init('env_override');
    dotenv.testLoad(
      mergeWith: {'SYNAPSE_URL': 'https://fakeServer.notExisting'},
    );
    SharedPreferences.setMockInitialValues({});
    store = await SharedPreferences.getInstance();
  });

  setUp(() async {
    client = await getTestClient();
  });

  tearDown(() async {
    MatrixState.pAnyState.closeAllOverlays(force: true);
    await client.dispose();
  });

  const screens = {
    'narrow phone': Size(320, 568),
    'phone': Size(390, 844),
    'tablet': Size(820, 1180),
    'wide': Size(1440, 900),
    'short landscape': Size(844, 390),
  };
  const positions = {
    'top': Alignment.topCenter,
    'middle': Alignment.center,
    'bottom': Alignment.bottomCenter,
  };

  Future<void> open(
    WidgetTester tester, {
    required Size screen,
    required Alignment position,
    required ExampleMessageInfo info,
    required String tapped,
    double textScale = 1.0,
    TextDirection direction = TextDirection.ltr,
    EdgeInsets safeArea = EdgeInsets.zero,
  }) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = screen;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      WordCardTestMatrix(
        clients: [client],
        store: store,
        child: MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: TextScaler.linear(textScale),
              padding: safeArea,
            ),
            child: Directionality(textDirection: direction, child: child!),
          ),
          home: Scaffold(
            body: Padding(
              padding: const EdgeInsets.all(16),
              child: Align(
                alignment: position,
                child: ExampleMessageBubble(
                  source: null,
                  builder: (context, color) => ExampleMessageWords(
                    info: info,
                    langCode: 'es',
                    wordHelp: true,
                    style: TextStyle(color: color),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tapAt(
      tester.getCenter(find.text(tapped, findRichText: true).first),
    );
    await tester.pump();
    await tester.pump();
  }

  /// The tapped word's own rect, found inside the example's paragraph.
  Rect wordRect(WidgetTester tester, String word) => tester.getRect(
    find
        .descendant(
          of: find.byType(MessageCardClearance),
          matching: find.text(word, findRichText: true),
        )
        .first,
  );

  void expectClear(
    WidgetTester tester, {
    required Size screen,
    required String tapped,
    EdgeInsets safeArea = EdgeInsets.zero,
  }) {
    expect(find.byType(WordZoomWidget), findsOneWidget, reason: 'card open');
    // A card taller than the screen scrolls; what is drawn is its viewport.
    final scroller = find.ancestor(
      of: find.byType(WordZoomWidget),
      matching: find.byType(SingleChildScrollView),
    );
    final card = tester.getRect(
      scroller.evaluate().isEmpty ? find.byType(WordZoomWidget) : scroller,
    );
    final message = tester.getRect(find.byType(MessageCardClearance));
    final word = wordRect(tester, tapped);
    const gap = AppConfig.wordCardGap;
    const tolerance = 0.01;

    // On screen, inside the safe area.
    expect(card.top, greaterThanOrEqualTo(safeArea.top - tolerance));
    expect(
      card.bottom,
      lessThanOrEqualTo(screen.height - safeArea.bottom + tolerance),
    );

    final roomAbove = message.top - safeArea.top - gap;
    final roomBelow = screen.height - safeArea.bottom - message.bottom - gap;
    if (roomAbove >= card.height || roomBelow >= card.height) {
      // Clear of the whole message, the chat's gap from it.
      final above = card.bottom <= message.top;
      expect(
        above || card.top >= message.bottom,
        isTrue,
        reason: 'card $card covers message $message',
      );
      if (above) {
        expect(card.bottom, closeTo(message.top - gap, tolerance));
      } else {
        expect(card.top, closeTo(message.bottom + gap, tolerance));
        expect(roomAbove, lessThan(card.height), reason: 'above is preferred');
      }
    } else {
      // Too tall a message: the tapped word itself stays readable when there
      // is room for the card on either side of it.
      final fitsAboveWord = word.top - safeArea.top - gap >= card.height;
      final fitsBelowWord =
          screen.height - safeArea.bottom - word.bottom - gap >= card.height;
      if (fitsAboveWord || fitsBelowWord) {
        expect(
          card.bottom <= word.top || card.top >= word.bottom,
          isTrue,
          reason: 'card $card covers word $word',
        );
      }
    }

    // Centred on the word across, inside the screen when the screen is wider
    // than the card.
    if (screen.width >= card.width + 20) {
      expect(card.left, greaterThanOrEqualTo(10 - tolerance));
      expect(card.right, lessThanOrEqualTo(screen.width - 10 + tolerance));
      final centredLeft = word.center.dx - card.width / 2;
      if (centredLeft >= 10 && centredLeft + card.width <= screen.width - 10) {
        expect(card.center.dx, closeTo(word.center.dx, tolerance));
      }
    }
  }

  for (final screen in screens.entries) {
    for (final position in positions.entries) {
      for (final lines in [true, false]) {
        final words = lines ? multiLine : oneLine;
        final info = example(words);
        // A word on the last line, so on a long message it sits low in it.
        final tapped = words.last;
        final label =
            '${screen.key}, ${position.key}, '
            '${lines ? 'multi-line' : 'one line'}';

        testWidgets('$label: the card keeps the message clear', (tester) async {
          await open(
            tester,
            screen: screen.value,
            position: position.value,
            info: info,
            tapped: tapped,
          );
          expectClear(tester, screen: screen.value, tapped: tapped);
          await tester.pump(const Duration(seconds: 1));
        });

        testWidgets('$label, device text 200%: the card keeps it clear', (
          tester,
        ) async {
          await open(
            tester,
            screen: screen.value,
            position: position.value,
            info: info,
            tapped: tapped,
            textScale: 2.0,
          );
          expectClear(tester, screen: screen.value, tapped: tapped);
          await tester.pump(const Duration(seconds: 1));
        });

        testWidgets('$label, right to left: the card keeps it clear', (
          tester,
        ) async {
          await open(
            tester,
            screen: screen.value,
            position: position.value,
            info: info,
            tapped: tapped,
            direction: TextDirection.rtl,
          );
          expectClear(tester, screen: screen.value, tapped: tapped);
          await tester.pump(const Duration(seconds: 1));
        });
      }
    }
  }

  testWidgets('a word on the first line of a long message, near the top', (
    tester,
  ) async {
    const screen = Size(390, 844);
    final info = example(multiLine);
    await open(
      tester,
      screen: screen,
      position: Alignment.topCenter,
      info: info,
      tapped: multiLine.first,
    );
    expectClear(tester, screen: screen, tapped: multiLine.first);
    final card = tester.getRect(find.byType(WordZoomWidget));
    final message = tester.getRect(find.byType(MessageCardClearance));
    expect(card.top, closeTo(message.bottom + AppConfig.wordCardGap, 0.01));
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('a phone notch and home bar are not room for the card', (
    tester,
  ) async {
    const screen = Size(390, 844);
    const safeArea = EdgeInsets.only(top: 47, bottom: 34);
    // Just enough room above the message without the notch, not with it.
    final card = AppConfig.toolbarMaxHeight;
    await open(
      tester,
      screen: screen,
      position: Alignment(0, -1 + 2 * (card + 10) / (screen.height - 32)),
      info: example(oneLine),
      tapped: oneLine.last,
      safeArea: safeArea,
    );
    expectClear(
      tester,
      screen: screen,
      tapped: oneLine.last,
      safeArea: safeArea,
    );
    await tester.pump(const Duration(seconds: 1));
  });

  // A word under an app bar or inside a dialog sees a MediaQuery with the
  // safe area already taken out; the card's overlay still covers the notch.
  // The message sits where a card fits above it only if the notch is room.
  for (final host in ['app bar', 'dialog']) {
    testWidgets('$host: a phone notch is not room for the card', (
      tester,
    ) async {
      const screen = Size(390, 844);
      const safeArea = EdgeInsets.only(top: 47, bottom: 34);
      const messageTop = 280.0;
      final words = oneLine;
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = screen;
      addTearDown(tester.view.reset);

      // Places the example's top at [messageTop] on the screen.
      Widget placed(double hostTop) => Padding(
        padding: EdgeInsets.only(top: messageTop - hostTop),
        child: Align(
          alignment: Alignment.topCenter,
          child: MessageCardClearance(
            child: ExampleMessageWords(
              info: example(words),
              langCode: 'es',
              wordHelp: true,
            ),
          ),
        ),
      );

      await tester.pumpWidget(
        WordCardTestMatrix(
          clients: [client],
          store: store,
          child: MaterialApp(
            locale: const Locale('en'),
            localizationsDelegates: L10n.localizationsDelegates,
            supportedLocales: L10n.supportedLocales,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(padding: safeArea),
              child: child!,
            ),
            home: host == 'app bar'
                ? Scaffold(
                    appBar: AppBar(),
                    body: placed(safeArea.top + kToolbarHeight),
                  )
                : const Scaffold(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      if (host == 'dialog') {
        showDialog(
          context: tester.element(find.byType(Scaffold)),
          builder: (_) => Material(child: placed(safeArea.top)),
        );
      }
      await tester.pumpAndSettle();
      final message = tester.getRect(find.byType(MessageCardClearance));
      expect(message.top, closeTo(messageTop, 0.01));

      await tester.tapAt(
        tester.getCenter(find.text(words.last, findRichText: true).first),
      );
      await tester.pump();
      await tester.pump();

      final card = tester.getRect(find.byType(WordZoomWidget));
      expect(card.top, greaterThanOrEqualTo(safeArea.top));
      expect(
        card.top,
        closeTo(message.bottom + AppConfig.wordCardGap, 0.01),
        reason: 'no room above under the notch, so below',
      );
      await tester.pump(const Duration(seconds: 1));
    });
  }

  testWidgets('the card follows its word when the page scrolls', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);
    final controller = ScrollController();
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      WordCardTestMatrix(
        clients: [client],
        store: store,
        child: MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: Scaffold(
            body: ListView(
              controller: controller,
              children: [
                const SizedBox(height: 500),
                ExampleMessageBubble(
                  source: null,
                  builder: (context, color) => ExampleMessageWords(
                    info: example(oneLine),
                    langCode: 'es',
                    wordHelp: true,
                  ),
                ),
                const SizedBox(height: 1000),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tapAt(
      tester.getCenter(find.text(oneLine.last, findRichText: true).first),
    );
    await tester.pump();
    await tester.pump();

    final before = tester.getRect(find.byType(WordZoomWidget));
    controller.jumpTo(40);
    await tester.pump();
    final after = tester.getRect(find.byType(WordZoomWidget));
    expect(after.top, closeTo(before.top - 40, 0.01));
    final message = tester.getRect(find.byType(MessageCardClearance));
    expect(after.bottom, closeTo(message.top - AppConfig.wordCardGap, 0.01));
    await tester.pump(const Duration(seconds: 1));
  });
}
