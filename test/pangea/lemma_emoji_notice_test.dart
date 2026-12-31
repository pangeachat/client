import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_storage/get_storage.dart';
import 'package:http/http.dart' show Response, runWithClient;
import 'package:http/testing.dart';
import 'package:matrix/matrix.dart' show Client;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/features/activity_sessions/activity_plan_model.dart';
import 'package:fluffychat/features/analytics/construct_identifier.dart';
import 'package:fluffychat/features/analytics/construct_type_enum.dart';
import 'package:fluffychat/features/instructions/instruction_settings.dart';
import 'package:fluffychat/features/instructions/instructions_enum.dart';
import 'package:fluffychat/features/languages/language_model.dart';
import 'package:fluffychat/features/overlay/overlay.dart';
import 'package:fluffychat/features/overlay/overlay_display_details.dart';
import 'package:fluffychat/features/user/user_controller.dart';
import 'package:fluffychat/features/user/user_model.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/lemmas/lemma_info_repo.dart';
import 'package:fluffychat/routes/chat/activity_sessions/activity_vocab_widget.dart';
import 'package:fluffychat/routes/chat/events/models/pangea_token_text_model.dart';
import 'package:fluffychat/routes/chat/events/phonetic_transcription/pt_v2_repo.dart';
import 'package:fluffychat/routes/chat/toolbar/word_card/emoji_hints.dart';
import 'package:fluffychat/routes/chat/toolbar/word_card/word_zoom_widget.dart';
import 'package:fluffychat/routes/settings/settings_learning/tool_settings_enum.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'contrast_ratio.dart';
import 'fake_pangea_controller.dart';
import 'get_test_client.dart';
import 'snackbar_finders.dart';
import 'word_card_test_matrix.dart';

/// #9873 — the first emoji a learner chooses for a word brings up a one-time
/// notice that the emoji now represents the word. A word card opened from a
/// panel with no Navigator of its own, such as the activity start page over the
/// map, sits in the root overlay, above the workspace shell's messenger. Its own
/// context reached the app root's messenger, which has no Scaffold to present
/// in, so the notice never showed, and the one-time flag was spent anyway.
///
/// Every tree below mirrors the workspace: a [ScaffoldMessenger] of its own
/// owns the page's [Scaffold], so the [MaterialApp]'s messenger has none.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const choreoApi = 'https://api.test.pangea.chat';
  const emoji = '🎈';
  const otherEmoji = '🌍';
  const cardOverlayKey = 'emoji-notice-card';

  late Client client;
  late SharedPreferences store;
  late _Learner learner;
  Future<bool> Function()? emojiSaved;

  setUpAll(() async {
    final tempDir = await Directory.systemTemp.createTemp('lemma_emoji_notice');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (methodCall) async => tempDir.path,
        );
    // A vocab chip speaks its lemma on open; the engine is not under test.
    // The `get*` queries must answer with a list — the plugin's dynamic
    // returns are cast, and a cast failure lands in an error handler that
    // breaks into the debugger and hangs the run.
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('flutter_tts'), (
          methodCall,
        ) async {
          return methodCall.method.startsWith('get') ? [] : 1;
        });
    await GetStorage.init('env_override');
    dotenv.testLoad(
      mergeWith: {
        'SYNAPSE_URL': 'https://fakeServer.notExisting',
        'CHOREO_API': choreoApi,
      },
    );
    SharedPreferences.setMockInitialValues({});
    store = await SharedPreferences.getInstance();

    // Open both repos' disk caches here, on the real clock: an init future
    // created inside one case's FakeAsync would park every later case's read
    // on a queue nobody flushes (see word_card_single_error_test.dart).
    MatrixState.pangeaController = FakePangeaController();
    await LemmaInfoRepo.instance.clearCache();
    await PTV2Repo.instance.clearCache();
  });

  setUp(() async {
    client = await getTestClient();
    learner = _Learner();
    emojiSaved = null;
  });

  tearDown(() async {
    MatrixState.pAnyState.closeAllOverlays(force: true);
    await client.dispose();
  });

  Response json(int status, Map<String, dynamic> body) => Response(
    jsonEncode(body),
    status,
    headers: {'content-type': 'application/json'},
  );

  MockClient backend() => MockClient((request) async {
    final path = request.url.path;
    if (path.endsWith('/lemma_definition')) {
      return json(200, {
        'emoji': [emoji, otherEmoji],
        'meaning': 'balloon',
      });
    }
    if (path.endsWith('/phonetic_transcription_v2')) {
      return json(200, {
        'pronunciations': [
          {'transcription': 'glo-bo', 'tts_phoneme': 'ˈɡlobo'},
        ],
      });
    }
    // The audio a vocab chip plays when tapped.
    if (path.endsWith('/text_to_speech')) return Response('', 404);
    fail('unexpected request: $path');
  });

  /// English throughout — one locale per isolate, or a second set of
  /// delegates loads asynchronously and leaves the subtree empty.
  /// [brightness] puts the tree under the app's own theme for it.
  Widget app(Widget home, {Brightness? brightness}) => WordCardTestMatrix(
    clients: [client],
    store: store,
    accessToken: 'syt_test_token',
    userController: learner,
    emojiSaved: emojiSaved,
    child: MaterialApp(
      locale: const Locale('en'),
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      builder: brightness == null
          ? null
          : (context, child) => Theme(
              data: FluffyThemes.buildTheme(
                context,
                brightness,
                const Color(0xFF8560E0),
              ),
              child: child!,
            ),
      home: home,
    ),
  );

  Widget workspace(Widget page, {Brightness? brightness}) => app(
    ScaffoldMessenger(child: Scaffold(body: page)),
    brightness: brightness,
  );

  WordZoomWidget card(
    String word, {
    ScaffoldMessengerState? messenger,
    bool conceal = false,
    EmojiHints? hints,
  }) => WordZoomWidget(
    token: PangeaTokenText(offset: 0, content: word, length: word.length),
    construct: ConstructIdentifier(
      lemma: word,
      type: ConstructTypeEnum.vocab,
      category: 'NOUN',
    ),
    langCode: 'es',
    pos: 'NOUN',
    enableEmojiSelection: true,
    enableEmojiReactions: false,
    messenger: messenger,
    concealAnswer: conceal,
    emojiHints: hints,
  );

  /// Opens [child] in the root overlay, as a page with no Navigator of its own
  /// does.
  void openInRootOverlay(BuildContext context, Widget child) =>
      OverlayUtil.showOverlay(
        context: context,
        child: child,
        displayDetails: const CenteredOverlayDisplayDetails(
          overlayKey: cardOverlayKey,
          rootOverlay: true,
        ),
      );

  /// Waits out the card's reads. They open their disk cache first, which is
  /// real I/O the fake clock will not advance (hence `runAsync`), and the card
  /// shimmers until they land, so `pumpAndSettle` would time out.
  Future<void> waitForEmojiChoices(WidgetTester tester) async {
    for (var i = 0; i < 40 && find.text(emoji).evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(seconds: 1));
    }
    expect(find.text(emoji), findsOneWidget, reason: 'the choices loaded');
  }

  /// Chooses [emoji] and lets the selection's writes and the notice run.
  Future<void> chooseEmoji(WidgetTester tester) async {
    await tester.tap(find.text(emoji));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
  }

  bool noticeSpent() => InstructionsEnum.setLemmaEmoji.isToggledOff;

  testWidgets(
    'a suggested-vocab card in the root overlay shows the notice once',
    (tester) async {
      await runWithClient(() async {
        // The start page over the map: no Navigator between the chips and
        // the app's, so the card lands in the root overlay.
        await tester.pumpWidget(
          workspace(
            ActivityVocabWidget(
              vocab: [Vocab(lemma: 'globo', pos: 'NOUN')],
              langCode: 'es',
              targetId: 'activity-start-vocab',
              activityLangCode: 'es',
              usedVocab: null,
              roomId: null,
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.ancestor(
            of: find.text('globo', findRichText: true),
            matching: find.byType(InkWell),
          ),
        );
        await tester.pump();
        await tester.pump();
        await waitForEmojiChoices(tester);

        await chooseEmoji(tester);

        expect(
          find.text(
            'This emoji will now represent "globo" in practice exercises',
          ),
          findsOneWidget,
          reason: 'the notice shows in the page the chips sit in',
        );
        expect(
          inSnackBar(find.text(emoji)),
          findsOneWidget,
          reason: 'with the emoji it is about',
        );
        expect(noticeSpent(), isTrue, reason: 'and is not offered again');

        // Closing the card takes its notice with it, as in the chat.
        MatrixState.pAnyState.closeOverlay('activity-start-vocab-globo');
        await tester.pumpAndSettle();
        expect(find.byType(SnackBar), findsNothing);
      }, backend);
    },
  );

  testWidgets('with accessible navigation on, closing the card hides the '
      'notice too', (tester) async {
    // A screen reader, or web with the semantics tree on: the messenger then
    // hides a snackbar at once rather than animating it out, so a hide made
    // while the card is being unmounted rebuilds the messenger mid-frame.
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(accessibleNavigation: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await runWithClient(() async {
      await tester.pumpWidget(workspace(const SizedBox.expand()));
      await tester.pumpAndSettle();
      final page = tester.element(find.byType(SizedBox));
      openInRootOverlay(
        page,
        card('silla', messenger: ScaffoldMessenger.of(page)),
      );
      await tester.pump();
      await waitForEmojiChoices(tester);
      await chooseEmoji(tester);
      expect(find.byType(SnackBar), findsOneWidget);

      MatrixState.pAnyState.closeOverlay(cardOverlayKey);
      await tester.pumpAndSettle();

      expect(find.byType(SnackBar), findsNothing);
    }, backend);
  });

  group('a card that outlives the page that opened it', () {
    // The page, and the messenger it handed the card, can go away while the
    // card stays in the root overlay: signing out leaves the workspace.
    late ValueNotifier<bool> pageShown;

    setUp(() => pageShown = ValueNotifier(true));
    tearDown(() => pageShown.dispose());

    Future<void> openCardFromPage(WidgetTester tester, String word) async {
      await tester.pumpWidget(
        app(
          ValueListenableBuilder(
            valueListenable: pageShown,
            builder: (context, shown, _) => shown
                ? const ScaffoldMessenger(
                    child: Scaffold(body: SizedBox.expand()),
                  )
                : const SizedBox.shrink(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final page = tester.element(find.byType(SizedBox));
      openInRootOverlay(
        page,
        card(word, messenger: ScaffoldMessenger.of(page)),
      );
      await tester.pump();
      await waitForEmojiChoices(tester);
    }

    Future<void> leavePage(WidgetTester tester) async {
      pageShown.value = false;
      await tester.pump();
    }

    testWidgets('keeps a notice it could not show', (tester) async {
      await runWithClient(() async {
        await openCardFromPage(tester, 'casa');
        await leavePage(tester);

        await chooseEmoji(tester);

        expect(noticeSpent(), isFalse);
      }, backend);
    });

    testWidgets('closes after showing the notice', (tester) async {
      await runWithClient(() async {
        await openCardFromPage(tester, 'mesa');
        await chooseEmoji(tester);
        expect(find.byType(SnackBar), findsOneWidget);
        await leavePage(tester);

        // Closing hides the notice it showed, on a messenger that is gone.
        MatrixState.pAnyState.closeOverlay(cardOverlayKey);
        await tester.pump();
      }, backend);
    });
  });

  testWidgets('a card with nowhere to show the notice leaves it for later', (
    tester,
  ) async {
    await runWithClient(() async {
      await tester.pumpWidget(workspace(const SizedBox.expand()));
      await tester.pumpAndSettle();

      // A card no host handed a messenger to, in the root overlay — where the
      // tutorial's greeting and the analytics example toolbar open theirs.
      openInRootOverlay(tester.element(find.byType(SizedBox)), card('perro'));
      await tester.pump();
      await waitForEmojiChoices(tester);

      await chooseEmoji(tester);

      expect(find.byType(SnackBar), findsNothing);
      expect(
        noticeSpent(),
        isFalse,
        reason: 'the next card that can show the notice still does',
      );
    }, backend);
  });

  testWidgets('choosing again while the first emoji saves shows one notice, '
      'for the last', (tester) async {
    // One sync echo can finish both saves at once, before the notice's one-time
    // flag is set.
    final saved = Completer<bool>();
    emojiSaved = () => saved.future;
    await runWithClient(() async {
      await tester.pumpWidget(workspace(card('pluma')));
      await waitForEmojiChoices(tester);

      await tester.tap(find.text(emoji));
      await tester.tap(find.text(otherEmoji));
      saved.complete(true);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));

      expect(inSnackBar(find.text(otherEmoji)), findsOneWidget);

      // Closing it brings up no other one.
      await tester.tap(inSnackBar(find.byIcon(Icons.close)));
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
      expect(find.byType(SnackBar), findsNothing);
    }, backend);
  });

  testWidgets('a choice that was not saved does not bring up the notice', (
    tester,
  ) async {
    emojiSaved = () async => false;
    await runWithClient(() async {
      await tester.pumpWidget(workspace(card('lampara')));
      await waitForEmojiChoices(tester);

      await chooseEmoji(tester);

      expect(find.byType(SnackBar), findsNothing);
      expect(
        noticeSpent(),
        isFalse,
        reason: 'the next choice that is saved brings it up',
      );
    }, backend);
  });

  testWidgets('a card inside the page shows the notice', (tester) async {
    await runWithClient(() async {
      // The chat's toolbar and the vocab details page: the card's own context
      // reaches the page's messenger.
      await tester.pumpWidget(workspace(card('gato')));
      await waitForEmojiChoices(tester);

      await chooseEmoji(tester);

      expect(
        find.text('This emoji will now represent "gato" in practice exercises'),
        findsOneWidget,
      );
      expect(noticeSpent(), isTrue);
    }, backend);
  });

  // #10017: the notice used to colour its text with the surface colour, which
  // read only on Material's inverse fill. Under the app's snackbar theme it
  // must take colours that read on the fill the theme gives it.
  for (final brightness in Brightness.values) {
    testWidgets('the notice reads on its snackbar ($brightness)', (
      tester,
    ) async {
      await runWithClient(() async {
        await tester.pumpWidget(
          workspace(card('vela'), brightness: brightness),
        );
        await waitForEmojiChoices(tester);

        await chooseEmoji(tester);

        final fill = snackBarSurface(tester).color!;
        final body = inSnackBar(
          find.text(
            'This emoji will now represent "vela" in practice exercises',
          ),
        );
        expect(
          contrastRatio(drawnColor(tester, body), fill),
          greaterThanOrEqualTo(4.5),
          reason: 'the message',
        );
        expect(
          contrastRatio(
            drawnColor(tester, inSnackBar(find.text('vela'))),
            fill,
          ),
          greaterThanOrEqualTo(4.5),
          reason: 'the word under its emoji',
        );
        expect(
          contrastRatio(
            drawnColor(tester, inSnackBar(find.byIcon(Icons.close))),
            fill,
          ),
          greaterThanOrEqualTo(minGraphicRatio),
          reason: 'the close button',
        );
      }, backend);
    });
  }

  testWidgets('a concealed card deals its emojis face down and turns over '
      'only the one tapped', (tester) async {
    // A face-down tile holds its emoji unpainted, for its size.
    Finder shown(String e) =>
        find.byWidgetPredicate((w) => w is Text && w.data == e).hitTestable();

    await runWithClient(() async {
      await tester.pumpWidget(
        workspace(
          card(
            'perro',
            conceal: true,
            hints: EmojiHints(deal: EmojiDeal(seed: 1), onTurn: () {}),
          ),
        ),
      );
      for (
        var i = 0;
        i < 40 && find.byIcon(Icons.lightbulb_outline).evaluate().isEmpty;
        i++
      ) {
        await tester.runAsync(
          () => Future.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(seconds: 1));
      }

      expect(
        find.byIcon(Icons.lightbulb_outline),
        findsNWidgets(2),
        reason: 'one card per emoji',
      );
      expect(shown(emoji), findsNothing);
      expect(shown(otherEmoji), findsNothing);

      await tester.tap(find.byIcon(Icons.lightbulb_outline).first);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));

      final turned = shown(emoji).evaluate().isEmpty ? otherEmoji : emoji;
      final other = turned == emoji ? otherEmoji : emoji;
      expect(shown(turned), findsOneWidget, reason: 'the tapped card');
      expect(shown(other), findsNothing, reason: 'not its neighbour');
      expect(find.byIcon(Icons.lightbulb_outline), findsOneWidget);
      expect(noticeSpent(), isFalse, reason: 'a turn chooses nothing');

      // The other card turns over from the keyboard too: focus it, press
      // Enter.
      final inkWells = find.ancestor(
        of: find.byIcon(Icons.lightbulb_outline),
        matching: find.byType(InkWell),
      );
      Focus.of(
        tester.element(find.byIcon(Icons.lightbulb_outline)),
      ).requestFocus();
      final well = tester.widget<InkWell>(inkWells.first);
      expect(well.onTap, isNotNull, reason: 'a face-down card is focusable');
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(shown(other), findsOneWidget, reason: 'Enter turned it over');
    }, backend);
  });

  testWidgets('a concealed card with no hints leaves the emojis out', (
    tester,
  ) async {
    await runWithClient(() async {
      await tester.pumpWidget(workspace(card('perro', conceal: true)));
      for (var i = 0; i < 10; i++) {
        await tester.runAsync(
          () => Future.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(seconds: 1));
      }
      expect(find.byIcon(Icons.lightbulb_outline), findsNothing);
      expect(find.text(emoji), findsNothing);
    }, backend);
  });

  testWidgets('a practice item charges once per emoji, and keeps the ones '
      'turned over when its card is opened again', (tester) async {
    final bulbs = find.byIcon(Icons.lightbulb_outline);
    var hints = 0;
    final deal = EmojiHints(deal: EmojiDeal(seed: 1), onTurn: () => hints++);

    await runWithClient(() async {
      for (final faceDown in [2, 1]) {
        await tester.pumpWidget(
          workspace(card('perro', conceal: true, hints: deal)),
        );
        for (var i = 0; i < 40 && bulbs.evaluate().isEmpty; i++) {
          await tester.runAsync(
            () => Future.delayed(const Duration(milliseconds: 20)),
          );
          await tester.pump(const Duration(seconds: 1));
        }
        expect(bulbs, findsNWidgets(faceDown));
        await tester.tap(bulbs.first);
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        expect(hints, 3 - faceDown);
        // Closes the card.
        await tester.pumpWidget(workspace(const SizedBox.expand()));
        await tester.pump(const Duration(seconds: 1));
      }
    }, backend);
  });
}

/// A Spanish learner whose profile has loaded, holding it in memory so a case
/// can read back whether the notice was spent.
class _Learner implements UserController {
  @override
  final Completer<void> initCompleter = Completer<void>()..complete();

  @override
  Profile profile = Profile(
    userSettings: UserSettings(),
    instructionSettings: InstructionSettings(instructions: {}),
  );

  @override
  Future<void> updateProfile(
    Profile Function(Profile) update, {
    waitForDataInSync = false,
  }) async {
    // The real one waits first, so the change isn't readable at once.
    await Future<void>.value();
    profile = update(profile);
  }

  @override
  String? get userL1Code => 'en';

  @override
  LanguageModel? get userL2 =>
      LanguageModel(langCode: 'es', displayName: 'Spanish');

  @override
  String get accessToken => 'syt_test_token';

  @override
  bool isToolEnabled(ToolSetting setting) => false;

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}
