import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart' show Client;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fluffychat/features/instructions/instructions_enum.dart';
import 'package:fluffychat/features/instructions/instructions_inline_tooltip.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/lemmas/lemma.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/analytics_practice_session_model.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/example_message_bubble.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/practice_exercise_focus.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/read_aloud_exercise_widget.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/read_aloud_recorder.dart';
import 'package:fluffychat/routes/chat/audio_player.dart';
import 'package:fluffychat/routes/chat/events/audio_playback_speed_controller.dart';
import 'package:fluffychat/routes/chat/events/models/pangea_token_model.dart';
import 'package:fluffychat/routes/chat/events/models/pangea_token_text_model.dart';
import 'package:fluffychat/routes/chat/events/streaming_stt/stt_audio_capture.dart';
import 'package:fluffychat/routes/chat/live_amplitude_bars.dart';
import 'package:fluffychat/routes/chat/toolbar/message_practice/message_audio_card.dart';
import 'package:fluffychat/routes/chat/toolbar/practice_exercises/practice_exercise_model.dart';
import '../get_test_client.dart';
import 'listening_exercise_test.dart';
import 'reading_order.dart';

class _FakeCapture implements SttAudioCaptureApi {
  bool started = false;

  @override
  Future<bool> hasPermission() async => true;

  @override
  Future<bool> start(
    void Function(Uint8List frame) onFrame, {
    void Function(Object error)? onError,
  }) async {
    started = true;
    return true;
  }

  @override
  Future<void> stop() async {}

  @override
  Future<void> dispose() async {}
}

PangeaToken _token(String text, int offset) => PangeaToken(
  text: PangeaTokenText(content: text, offset: offset, length: text.length),
  lemma: Lemma(text: text.toLowerCase(), saveVocab: true, form: text),
  pos: 'NOUN',
  morph: const {},
);

/// "El gato come." with "gato" as the target.
ReadAloudPracticeExerciseModel _exercise() => ReadAloudPracticeExerciseModel(
  targetLemma: 'gato',
  exampleTokens: [
    _token('El', 0),
    _token('gato', 3),
    _token('come', 8),
    _token('.', 12),
  ],
  langCode: 'es',
  roomId: '!room',
  eventId: r'$evt',
  exampleMessage: const ExampleMessageInfo(
    exampleMessage: [TextSpan(text: 'El gato come.')],
  ),
);

/// A sentence of two lines on a phone, as eight ordinary words are, from a
/// named sender. The test font is about twice as wide as the app's.
ReadAloudPracticeExerciseModel _longExercise() {
  const words = ['El', 'gato', 'come', 'pan', 'y', 'pez'];
  var offset = 0;
  return ReadAloudPracticeExerciseModel(
    targetLemma: 'pez',
    exampleTokens: [
      for (final word in words)
        _token(word, (offset += word.length + 1) - word.length - 1),
    ],
    langCode: 'es',
    roomId: '!room',
    eventId: r'$evt',
    exampleMessage: ExampleMessageInfo(
      exampleMessage: [TextSpan(text: words.join(' '))],
      source: ExampleMessageSource(
        roomId: '!room',
        eventId: r'$evt',
        senderId: '@mei:fakeServer.notExisting',
        timestamp: DateTime(2026, 12, 7),
      ),
    ),
  );
}

/// The read-aloud item before any take: the sentence and the mic; and the
/// foot row that holds Skip always and Continue once answered. See
/// speaking-practice.instructions.md.
void main() {
  // The mic tap stops any word still speaking first; the engine is not under
  // test here.
  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('flutter_tts'),
          (call) async => call.method.startsWith('get') ? [] : 1,
        );
  });

  testWidgets('renders the sentence and records on the mic tap', (
    tester,
  ) async {
    final capture = _FakeCapture();
    List<String>? referenceGiven;
    final speed = AudioPlaybackSpeedController();
    addTearDown(speed.dispose);

    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: Scaffold(
          body: ReadAloudExerciseWidget(
            exercise: _exercise(),
            referenceAudio: null,
            hearItFirst: true,
            playbackSpeedController: speed,
            recorderFactory: (reference) {
              referenceGiven = reference;
              return ReadAloudRecorder(
                reference: reference,
                hasMicPermission: () async => true,
                streamingSessionFactory: null,
                captureFactory: () => capture,
                transcribe: (_) async => const [],
              );
            },
            onRecorded: (_, _) {},
            onMicUnavailable: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // The words to read are the sentence without its punctuation.
    expect(referenceGiven, ['El', 'gato', 'come']);
    // The instruction is a tip the session page shows under the mic, not
    // part of the item.
    expect(find.text('Tap the mic and read the sentence aloud'), findsNothing);
    expect(find.byIcon(Icons.mic), findsOneWidget);
    expect(find.byTooltip('Record'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.mic));
    await tester.pumpAndSettle();

    expect(capture.started, isTrue);
    expect(find.byIcon(Icons.stop), findsOneWidget);
    expect(find.byTooltip('Stop recording'), findsOneWidget);
    expect(find.byType(LiveAmplitudeBars), findsOneWidget);
  });

  testWidgets('focus goes from the last exercise to the mic', (tester) async {
    final speed = AudioPlaybackSpeedController();
    addTearDown(speed.dispose);
    Future<void> pumpItem(Object? exercise, Widget child) => tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: Scaffold(
          body: PracticeExerciseFocus(
            exercise: exercise,
            isComplete: false,
            child: child,
          ),
        ),
      ),
    );
    await pumpItem(
      '1',
      TextButton(onPressed: () {}, child: const Text('Skip')),
    );
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await pumpItem(null, const SizedBox());
    await tester.pump();

    final exercise = _exercise();
    await pumpItem(
      exercise,
      ReadAloudExerciseWidget(
        exercise: exercise,
        referenceAudio: null,
        hearItFirst: true,
        playbackSpeedController: speed,
        recorderFactory: (reference) => ReadAloudRecorder(
          reference: reference,
          hasMicPermission: () async => true,
          streamingSessionFactory: null,
          captureFactory: _FakeCapture.new,
          transcribe: (_) async => const [],
        ),
        onRecorded: (_, _) {},
        onMicUnavailable: () {},
      ),
    );
    await tester.pump();
    expect(
      Focus.of(tester.element(find.byIcon(Icons.mic))).hasPrimaryFocus,
      isTrue,
    );
    // Ringed, so the learner sees where the focus went.
    await tester.pumpAndSettle();
    final button = tester.widget<Material>(
      find
          .ancestor(of: find.byIcon(Icons.mic), matching: find.byType(Material))
          .first,
    );
    expect((button.shape! as OutlinedBorder).side.width, 2.0);

    // Not once the learner turns to touch, though the mic keeps its focus.
    await tester.tapAt(const Offset(1.0, 1.0));
    await tester.pumpAndSettle();
    final touched = tester.widget<Material>(
      find
          .ancestor(of: find.byIcon(Icons.mic), matching: find.byType(Material))
          .first,
    );
    expect(
      Focus.of(tester.element(find.byIcon(Icons.mic))).hasPrimaryFocus,
      isTrue,
    );
    expect((touched.shape! as OutlinedBorder).side, BorderSide.none);
  });

  testWidgets('says the mic is getting ready until it is live, and never '
      'underlines the target', (tester) async {
    final permission = Completer<bool>();
    final speed = AudioPlaybackSpeedController();
    addTearDown(speed.dispose);

    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: Scaffold(
          body: ReadAloudExerciseWidget(
            exercise: _exercise(),
            referenceAudio: null,
            hearItFirst: true,
            playbackSpeedController: speed,
            recorderFactory: (reference) => ReadAloudRecorder(
              reference: reference,
              hasMicPermission: () => permission.future,
              streamingSessionFactory: null,
              captureFactory: _FakeCapture.new,
              transcribe: (_) async => const [],
            ),
            onRecorded: (_, _) {},
            onMicUnavailable: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Bold alone marks the target: an underline reads as a link.
    final sentence = tester.widget<Text>(
      find.byWidgetPredicate((w) => w is Text && w.textSpan != null),
    );
    var underlined = false;
    sentence.textSpan!.visitChildren((span) {
      if (span is TextSpan &&
          span.style?.decoration == TextDecoration.underline) {
        underlined = true;
      }
      return true;
    });
    expect(underlined, isFalse);

    // Between the tap and the mic being live the item says so, and the mic
    // is neither a record nor a stop button.
    await tester.tap(find.byIcon(Icons.mic));
    await tester.pump();
    expect(find.text('Getting the microphone ready…'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.byIcon(Icons.stop), findsNothing);
    expect(
      tester.widget<IconButton>(find.byType(IconButton)).onPressed,
      isNull,
    );

    permission.complete(true);
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.stop), findsOneWidget);
    expect(find.byType(LiveAmplitudeBars), findsOneWidget);
  });

  testWidgets('a right-to-left sentence reads in order on every line, with '
      'its words still tappable', (tester) async {
    // A paragraph draws inline widgets left to right whatever its direction,
    // so the words of an Arabic sentence read backwards within each line
    // (#10356).
    const sentence = 'هل تتكلم العربية؟ نعم، قليلا.';
    const words = ['هل', 'تتكلم', 'العربية', 'نعم', 'قليلا'];
    final speed = AudioPlaybackSpeedController();
    addTearDown(speed.dispose);
    tester.view.physicalSize = const Size(260, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: Scaffold(
          body: ReadAloudExerciseWidget(
            exercise: ReadAloudPracticeExerciseModel(
              targetLemma: 'تتكلم',
              exampleTokens: [
                for (final word in [...words, '؟', '،', '.'])
                  _token(word, sentence.indexOf(word)),
              ]..sort((a, b) => a.text.offset.compareTo(b.text.offset)),
              langCode: 'ar',
              roomId: '!room',
              eventId: r'$evt',
              exampleMessage: const ExampleMessageInfo(
                exampleMessage: [TextSpan(text: sentence)],
              ),
            ),
            referenceAudio: null,
            hearItFirst: true,
            playbackSpeedController: speed,
            recorderFactory: (reference) => ReadAloudRecorder(
              reference: reference,
              hasMicPermission: () async => true,
              streamingSessionFactory: null,
              captureFactory: _FakeCapture.new,
              transcribe: (_) async => const [],
            ),
            onRecorded: (_, _) {},
            onMicUnavailable: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final lines = rightToLeftWordLines(
      tester,
      words,
      within: find.byType(ReadAloudExerciseWidget),
    );
    expect(lines.last, greaterThan(0), reason: 'the sentence wraps');
    for (final word in words) {
      expect(
        find.ancestor(
          of: find.text(word, findRichText: true),
          matching: find.byType(InkWell),
        ),
        findsOneWidget,
      );
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('the foot row holds Skip always and Continue once answered', (
    tester,
  ) async {
    var skipped = 0;
    var continued = 0;
    Future<void> pump(bool complete) => tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: Scaffold(
          body: ReadAloudContinueRow(
            complete: complete,
            onContinue: () => continued++,
            onSkip: () => skipped++,
          ),
        ),
      ),
    );

    await pump(false);
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<ElevatedButton>(
            find.widgetWithText(ElevatedButton, 'Continue'),
          )
          .onPressed,
      isNull,
    );
    // Skip is there from the start, not only after a failure.
    await tester.tap(find.widgetWithText(TextButton, 'Skip'));
    expect(skipped, 1);

    await pump(true);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ElevatedButton, 'Continue'));
    expect(continued, 1);
  });

  // The split holds on every panel: a quarter for the mic, the rest shared
  // by the message and the recording; a message too long for its part
  // scrolls inside it instead of pushing the mic off the panel.
  for (final size in const [
    Size(375, 560),
    Size(375, 667),
    Size(390, 844),
    Size(600, 1000),
    Size(1000, 1366),
  ]) {
    for (final words in const [3, 25, 150]) {
      testWidgets('keeps its parts at $size with a $words-word message', (
        tester,
      ) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);
        final speed = AudioPlaybackSpeedController();
        addTearDown(speed.dispose);

        final text = List.filled(words, 'gato').join(' ');
        await tester.pumpWidget(
          MaterialApp(
            localizationsDelegates: L10n.localizationsDelegates,
            supportedLocales: L10n.supportedLocales,
            home: Scaffold(
              body: ReadAloudExerciseWidget(
                exercise: ReadAloudPracticeExerciseModel(
                  targetLemma: 'gato',
                  exampleTokens: [
                    for (var i = 0; i < words; i++) _token('gato', i * 5),
                  ],
                  langCode: 'es',
                  roomId: '!room',
                  eventId: r'$evt',
                  exampleMessage: ExampleMessageInfo(
                    exampleMessage: [TextSpan(text: text)],
                  ),
                ),
                referenceAudio: null,
                hearItFirst: true,
                playbackSpeedController: speed,
                recorderFactory: (reference) => ReadAloudRecorder(
                  reference: reference,
                  hasMicPermission: () async => true,
                  streamingSessionFactory: null,
                  captureFactory: _FakeCapture.new,
                  transcribe: (_) async => const [],
                ),
                onRecorded: (_, _) {},
                onMicUnavailable: () {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        void expectParts() {
          expect(tester.takeException(), isNull);
          final mic = tester.getRect(find.byType(IconButton).first);
          final bars = tester.getRect(find.byType(LiveAmplitudeBars));
          // The mic's quarter is the last one; the recording's part is the
          // three eighths above it.
          expect(mic.top, greaterThanOrEqualTo(size.height * 0.75));
          expect(mic.bottom, lessThanOrEqualTo(size.height));
          expect(bars.center.dy, greaterThan(size.height * 0.375));
          expect(bars.center.dy, lessThan(size.height * 0.75));
        }

        expectParts();
        final micBefore = tester.getRect(find.byType(IconButton).first);

        await tester.tap(find.byIcon(Icons.mic));
        await tester.pumpAndSettle();
        expectParts();
        // Recording moves nothing.
        expect(tester.getRect(find.byType(IconButton).first), micBefore);
      });
    }
  }

  // The mic and Start over keep their size when the text is made smaller, so
  // the height that gives them a quarter does not shrink with it.
  for (final height in const [440.0, 500.0, 520.0]) {
    testWidgets('fits the mic and Start over at $height with small text', (
      tester,
    ) async {
      tester.view.physicalSize = Size(375, height);
      tester.view.devicePixelRatio = 1.0;
      tester.platformDispatcher.textScaleFactorTestValue = 0.85;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearAllTestValues);
      final speed = AudioPlaybackSpeedController();
      addTearDown(speed.dispose);
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: Scaffold(
            body: ReadAloudExerciseWidget(
              exercise: _exercise(),
              referenceAudio: null,
              hearItFirst: true,
              playbackSpeedController: speed,
              recorderFactory: (reference) => ReadAloudRecorder(
                reference: reference,
                hasMicPermission: () async => true,
                streamingSessionFactory: null,
                captureFactory: _FakeCapture.new,
                transcribe: (_) async => const [],
              ),
              onRecorded: (_, _) {},
              onMicUnavailable: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      for (final icon in [Icons.mic, Icons.replay]) {
        expect(
          tester.getRect(find.byIcon(icon)).bottom,
          lessThanOrEqualTo(height),
        );
      }
    });
  }

  // Short panels: what the app leaves of these screens under the status bar,
  // the panel's header and the clock, and over the panel's margin, with the
  // tip open and a player in the message.
  group('on a short screen with its tip open', () {
    late Client client;
    late SharedPreferences store;

    setUpAll(() async => store = await setUpListeningTests());
    setUp(() async => client = await getTestClient());
    tearDown(() async => client.dispose());

    for (final (screen, banner) in const [
      (Size(683, 600), true),
      (Size(390, 664), true),
      (Size(375, 548), false),
      (Size(375, 548), true),
    ]) {
      testWidgets('shows the message and the mic at $screen '
          '${banner ? 'with' : 'without'} the get-the-app banner', (
        tester,
      ) async {
        final speed = AudioPlaybackSpeedController();
        addTearDown(speed.dispose);
        final exercise = _longExercise();
        await pumpListening(
          tester,
          client: client,
          store: store,
          size: Size(screen.width - 16, screen.height - (banner ? 270 : 218)),
          child: Column(
            children: [
              Expanded(
                child: ReadAloudExerciseWidget(
                  exercise: exercise,
                  referenceAudio: PangeaAudioFile(
                    bytes: Uint8List(0),
                    name: 'clip.mp3',
                    duration: 3200,
                    waveform: List.filled(AudioPlayerWidget.wavesCount, 400),
                    tokens: null,
                  ),
                  hearItFirst: false,
                  playbackSpeedController: speed,
                  recorderFactory: (reference) => ReadAloudRecorder(
                    reference: reference,
                    hasMicPermission: () async => true,
                    streamingSessionFactory: null,
                    captureFactory: _FakeCapture.new,
                    transcribe: (_) async => const [],
                  ),
                  onRecorded: (_, _) {},
                  onMicUnavailable: () {},
                  footer: const InstructionsInlineTooltip(
                    instructionsEnum: InstructionsEnum.readAloud,
                    padding: EdgeInsets.symmetric(vertical: 8.0),
                  ),
                ),
              ),
              ReadAloudContinueRow(
                complete: false,
                onContinue: () {},
                onSkip: () {},
              ),
            ],
          ),
        );
        expect(tester.takeException(), isNull);
        final tip = find.byType(InstructionsInlineTooltip);
        expect(tester.getSize(tip).height, greaterThan(40.0));

        final mic = find.byTooltip('Record');
        final micRect = tester.getRect(mic);
        expect(
          micRect.bottom,
          lessThanOrEqualTo(
            tester.getRect(find.byType(ReadAloudContinueRow)).top,
          ),
        );
        // No scrolling can hide the mic.
        expect(
          find.ancestor(of: mic, matching: find.byType(Scrollable)),
          findsNothing,
        );

        final message = find.byType(ExampleMessageBubble);
        final list = find.ancestor(
          of: message,
          matching: find.byType(SingleChildScrollView),
        );
        // The tip gives up its room to them, and is scrolled to.
        expect(find.descendant(of: list, matching: tip), findsOneWidget);
        final shown = tester.getRect(list);
        final messageRect = tester.getRect(message);
        expect(messageRect.top, greaterThanOrEqualTo(shown.top));
        if (screen.height > 548 || !banner) {
          expect(messageRect.bottom, lessThanOrEqualTo(shown.bottom));
        } else {
          // The shortest panel shows the sentence and its play button.
          expect(
            tester.getRect(find.byType(AudioPlayerWidget)).center.dy,
            lessThan(shown.bottom),
          );
        }
        expect(shown.bottom, lessThanOrEqualTo(micRect.top));

        // The recording is reached by scrolling the same list.
        final bars = find.byType(LiveAmplitudeBars);
        await tester.ensureVisible(bars);
        await tester.pump();
        expect(
          tester.getRect(bars).bottom,
          lessThanOrEqualTo(tester.getRect(list).bottom),
        );
        expect(tester.getRect(mic), micRect);

        // Recording brings the sentence back, to be read.
        await tester.tap(mic);
        await tester.pump();
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        expect(
          tester.getRect(message).top,
          greaterThanOrEqualTo(tester.getRect(list).top),
        );
      });
    }
  });
}
