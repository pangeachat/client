import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/lemmas/lemma.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/analytics_practice_session_model.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/practice_exercise_focus.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/read_aloud_exercise_widget.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/read_aloud_recorder.dart';
import 'package:fluffychat/routes/chat/events/audio_playback_speed_controller.dart';
import 'package:fluffychat/routes/chat/events/models/pangea_token_model.dart';
import 'package:fluffychat/routes/chat/events/models/pangea_token_text_model.dart';
import 'package:fluffychat/routes/chat/events/streaming_stt/stt_audio_capture.dart';
import 'package:fluffychat/routes/chat/live_amplitude_bars.dart';
import 'package:fluffychat/routes/chat/toolbar/practice_exercises/practice_exercise_model.dart';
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
    Size(320, 420),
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
}
