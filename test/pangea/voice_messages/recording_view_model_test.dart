import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/l10n/l10n_en.dart';
import 'package:fluffychat/routes/chat/degradation_banner.dart';
import 'package:fluffychat/routes/chat/recording_composer_switch.dart';
import 'package:fluffychat/routes/chat/recording_controller.dart';
import 'package:fluffychat/routes/chat/recording_mic_button.dart';
import 'package:fluffychat/routes/chat/recording_view_model.dart';
import '../get_test_client.dart';
import 'recording_fakes.dart';

void main() {
  late FakePhone phone;
  late FakeServer server;
  late Room room;
  late Room otherRoom;
  late RecordingViewModelState state;
  final l10n = L10nEn();

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final client = await getTestClient();
    // Kept for an hour, so that its timer isn't a test's own.
    await client.getConfig();
    room = Room(id: '!voice:fakeServer.notExisting', client: client);
    otherRoom = Room(id: '!other:fakeServer.notExisting', client: client);
  });

  setUp(() async {
    phone = FakePhone();
    await phone.setUp();
    server = FakeServer();
  });

  Future<void> pump(
    WidgetTester tester, {
    bool isLive = false,
    bool isUnsupported = false,
    Room? inRoom,
    bool isReturn = false,
    String atMessage = '',
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: Scaffold(
          body: RecordingViewModel(
            key: ValueKey((inRoom ?? room, atMessage)),
            room: inRoom ?? room,
            onSend: phone.onSend,
            liveTranscriptFactory: isLive ? server.transcript : null,
            languageUnsupportedForStreaming: isUnsupported,
            builder: (context, built) {
              state = built;
              return Column(
                children: [
                  DegradationBanner(
                    kind: built.controller.banner,
                    onDismiss: built.controller.dismissBanner,
                  ),
                  RecordingComposerSwitch(
                    state: built,
                    child: Row(
                      children: [
                        const Expanded(child: TextField()),
                        RecordingMicButton(
                          focusNode: built.micFocus,
                          onPointerDown: built.startFromPress,
                          onPressed: built.startHandsFree,
                        ),
                      ],
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
    // A recording kept from before may still be turning the microphone off.
    isReturn ? await tester.pump() : await tester.pumpAndSettle();
  }

  /// Lets files, sockets and the microphone do their work, for as long as the
  /// recorder is waiting for them: a busy machine can be slow.
  Future<void> settle(WidgetTester tester) async {
    const waiting = {
      RecordingPhase.starting,
      RecordingPhase.finishing,
      RecordingPhase.sending,
    };
    for (var i = 0; i < 400; i++) {
      if (i >= 12 && !waiting.contains(state.controller.phase)) break;
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
      await tester.pump(const Duration(milliseconds: 10));
    }
  }

  /// Time passes with no chat on screen.
  Future<void> away(WidgetTester tester) async {
    for (var i = 0; i < 20; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
      await tester.pump(const Duration(milliseconds: 10));
    }
  }

  Future<void> speak(WidgetTester tester) async {
    await settle(tester);
    phone.microphone.speak();
    await settle(tester);
  }

  Finder mic() => find.byType(RecordingMicButton);
  const hold = Duration(milliseconds: 900);

  /// Ends whatever is recording, so that no timer outlives the test.
  Future<void> finish(WidgetTester tester) async {
    state.controller.cancel();
    await settle(tester);
    await tester.pump(const Duration(seconds: 6));
    expect(RecordingViewModelState.isRecordingAnywhere, isFalse);
  }

  testWidgets('holding shows how to send and cancel, and letting go sends', (
    tester,
  ) async {
    await pump(tester);
    final finger = await tester.startGesture(tester.getCenter(mic()));
    await tester.pump();
    expect(find.text(l10n.readAloudStarting), findsOneWidget);
    expect(RecordingViewModelState.isRecordingAnywhere, isTrue);
    expect(find.text(l10n.recordingHoldHint), findsNothing);
    // The text field is hidden, not gone, so a phone's keyboard stays open.
    expect(find.byType(TextField), findsNothing);
    expect(find.byType(TextField, skipOffstage: false), findsOneWidget);

    await speak(tester);
    await tester.pump(hold);
    expect(find.text(l10n.recordingHoldHint), findsOneWidget);
    expect(find.text('00:00'), findsOneWidget);

    await finger.up(timeStamp: hold);
    await tester.pump();
    expect(find.text(l10n.recordingSending), findsOneWidget);
    await settle(tester);
    expect(phone.sent, hasLength(1));
    expect(find.byType(TextField), findsOneWidget);
    await finish(tester);
  });

  testWidgets('a short press carries on hands-free', (tester) async {
    await pump(tester);
    final finger = await tester.startGesture(tester.getCenter(mic()));
    await finger.up(timeStamp: const Duration(milliseconds: 80));
    await speak(tester);
    expect(state.controller.phase, RecordingPhase.recording);
    expect(state.controller.isHold, isFalse);
    expect(phone.sent, isEmpty);
    await tester.pump(hold);
    expect(find.text(l10n.recordingHoldHint), findsNothing);

    await tester.tap(find.byTooltip(l10n.sendAudio));
    await settle(tester);
    expect(phone.sent, hasLength(1));
    await finish(tester);
  });

  testWidgets('sliding left cancels, with a finger or a mouse', (tester) async {
    await pump(tester);
    for (final kind in [PointerDeviceKind.touch, PointerDeviceKind.mouse]) {
      final press = await tester.startGesture(
        tester.getCenter(mic()),
        kind: kind,
      );
      await speak(tester);
      await press.moveBy(const Offset(-60, 0));
      await tester.pump();
      expect(state.press!.slide.value, closeTo(0.6, 0.1));
      await press.moveBy(const Offset(-40, 0));
      await tester.pump();
      expect(state.isRecording, isFalse);
      await press.up(timeStamp: hold);
      await settle(tester);
      expect(phone.sent, isEmpty);
    }
    await finish(tester);
  });

  testWidgets('a right click does not record', (tester) async {
    await pump(tester);
    final press = await tester.startGesture(
      tester.getCenter(mic()),
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryButton,
    );
    await press.up();
    await tester.pump();
    expect(state.isRecording, isFalse);
  });

  testWidgets('a press the system takes carries on hands-free', (tester) async {
    await pump(tester);
    final finger = await tester.startGesture(tester.getCenter(mic()));
    await finger.cancel();
    await speak(tester);
    expect(state.controller.phase, RecordingPhase.recording);
    expect(state.controller.isHold, isFalse);
    await finish(tester);
  });

  testWidgets('a keyboard starts with one press, gets the controls, cancels '
      'with Escape and gets the microphone back', (tester) async {
    await pump(tester);
    state.micFocus.requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    await tester.pump();
    expect(state.controlsFocus.hasPrimaryFocus, isTrue);
    await speak(tester);
    expect(state.controlsFocus.hasPrimaryFocus, isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    await tester.pump();
    expect(state.isRecording, isFalse);
    expect(state.micFocus.hasPrimaryFocus, isTrue);
    await settle(tester);
    expect(phone.sent, isEmpty);
    await finish(tester);
  });

  for (final (key, button) in [
    (LogicalKeyboardKey.enter, l10n.cancel),
    (LogicalKeyboardKey.escape, l10n.cancel),
    (LogicalKeyboardKey.escape, l10n.pause),
  ]) {
    testWidgets('${key.keyLabel} on $button gives the microphone the focus '
        'back', (tester) async {
      await pump(tester);
      state.startHandsFree();
      await speak(tester);
      Focus.of(
        tester.element(
          find.descendant(
            of: find.byTooltip(button),
            matching: find.byType(Icon),
          ),
        ),
      ).requestFocus();
      await tester.pump();
      expect(state.controlsFocus.hasFocus, isFalse);
      await tester.sendKeyEvent(key);
      await tester.pump();
      await tester.pump();
      expect(state.isRecording, isFalse);
      expect(state.micFocus.hasPrimaryFocus, isTrue);
      await finish(tester);
    });
  }

  testWidgets('each change is announced', (tester) async {
    await pump(tester);
    state.startHandsFree();
    await speak(tester);
    state.controller.pause();
    await settle(tester);
    state.controller.resume();
    await settle(tester);
    state.controller.send();
    await settle(tester);
    expect(tester.takeAnnouncements().map((a) => a.message), [
      l10n.readAloudStarting,
      l10n.recording,
      l10n.recordingPaused,
      l10n.recording,
      l10n.recordingSending,
      l10n.recordingSent,
    ]);
    await finish(tester);
  });

  testWidgets('the words show as they are heard and can be fixed after '
      'stopping', (tester) async {
    await pump(tester, isLive: true);
    state.startHandsFree();
    await speak(tester);
    server
      ..sayReady()
      ..partial('hola mun');
    await settle(tester);
    expect(find.text('hola mun'), findsOneWidget);
    expect(find.byTooltip(l10n.pause), findsNothing);

    server.settle('hola mundo');
    await settle(tester);
    await tester.tap(find.byTooltip(l10n.stop));
    await settle(tester);
    await tester.enterText(find.byType(TextField), 'hola, mundo');
    await tester.tap(find.byTooltip(l10n.sendAudio));
    await settle(tester);
    expect(phone.sent.single.words!.text, 'hola, mundo');
    await finish(tester);
  });

  testWidgets('says why a hold sent nothing, and how to turn the microphone '
      'on', (tester) async {
    phone.microphone.isAllowed = false;
    await pump(tester);
    state.startHandsFree();
    await settle(tester);
    await tester.pump(const Duration(seconds: 1));
    expect(find.text(l10n.recordingMicrophoneOffTitle), findsOneWidget);
    expect(find.text(l10n.settings), findsOneWidget);
    expect(state.isRecording, isFalse);
    await finish(tester);
  });

  testWidgets('an Android app that leaves the screen ends the recording and '
      'keeps it', (tester) async {
    await pump(tester);
    state.startHandsFree();
    await speak(tester);
    for (final lifecycle in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(lifecycle);
    }
    await settle(tester);
    expect(state.controller.phase, RecordingPhase.ended);
    expect(find.text(l10n.recordingInterrupted), findsOneWidget);
    expect(phone.sent, isEmpty);
    await tester.tap(find.byTooltip(l10n.sendAudio));
    await settle(tester);
    expect(phone.sent, hasLength(1));
    await finish(tester);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('a language without live words says so until dismissed', (
    tester,
  ) async {
    await pump(tester, isUnsupported: true);
    state.startHandsFree();
    await speak(tester);
    final notice = find.text(l10n.streamingSttLanguageUnsupportedBanner);
    expect(notice, findsOneWidget);
    await tester.tap(find.byTooltip(l10n.close));
    await tester.pump();
    expect(notice, findsNothing);
    await finish(tester);
  });

  testWidgets('a recording a call ended is kept while the call opens another '
      'chat, and can be sent on return (#10406)', (tester) async {
    await pump(tester);
    state.startHandsFree();
    await speak(tester);
    RecordingViewModelState.endForCall();
    // Answering opens the caller's chat at once, before the microphone is off.
    await tester.pumpWidget(const SizedBox());
    expect(RecordingViewModelState.isRecordingAnywhere, isFalse);
    await away(tester);
    expect(phone.microphone.isOn, isFalse);
    expect(tester.takeException(), isNull);

    await pump(tester, isReturn: true);
    await settle(tester);
    expect(state.controller.phase, RecordingPhase.ended);
    expect(find.text(l10n.recordingInterrupted), findsOneWidget);
    expect(phone.sent, isEmpty);
    await tester.tap(find.byTooltip(l10n.sendAudio));
    await settle(tester);
    expect(phone.sent.single.recording.milliseconds, 100);
    await finish(tester);
  });

  testWidgets('a recording a call ended is not shown in another chat', (
    tester,
  ) async {
    await pump(tester);
    state.startHandsFree();
    await speak(tester);
    RecordingViewModelState.endForCall();
    await tester.pumpWidget(const SizedBox());
    await away(tester);

    await pump(tester, inRoom: otherRoom);
    expect(state.isRecording, isFalse);
    await pump(tester, isReturn: true);
    await settle(tester);
    expect(state.controller.phase, RecordingPhase.ended);
    await finish(tester);
  });

  testWidgets('a recording a call ended is still there when its chat opens '
      'again before the old screen has closed', (tester) async {
    await pump(tester, atMessage: r'$event');
    state.startHandsFree();
    await speak(tester);
    RecordingViewModelState.endForCall();
    // Answering in this same chat opens it without the message it was at.
    await pump(tester, isReturn: true);
    await tester.pump();
    await settle(tester);
    expect(state.controller.phase, RecordingPhase.ended);
    expect(find.text(l10n.recordingInterrupted), findsOneWidget);
    await tester.tap(find.byTooltip(l10n.sendAudio));
    await settle(tester);
    expect(phone.sent, hasLength(1));
    await finish(tester);
  });

  testWidgets('a recording kept through a call stays kept until it is sent or '
      'deleted, and goes when its account signs out', (tester) async {
    await pump(tester);
    state.startHandsFree();
    await speak(tester);
    RecordingViewModelState.endForCall();
    await tester.pumpWidget(const SizedBox());
    await away(tester);
    await pump(tester, isReturn: true);
    await settle(tester);
    await tester.pumpWidget(const SizedBox());
    await away(tester);
    await pump(tester, isReturn: true);
    await settle(tester);
    expect(state.controller.phase, RecordingPhase.ended);

    await tester.pumpWidget(const SizedBox());
    RecordingViewModelState.dropKept(room.client);
    await away(tester);
    await pump(tester);
    expect(state.isRecording, isFalse);
    await finish(tester);
  });

  testWidgets('a kept recording on screen goes when its account signs out', (
    tester,
  ) async {
    await pump(tester);
    state.startHandsFree();
    await speak(tester);
    RecordingViewModelState.endForCall();
    await settle(tester);
    RecordingViewModelState.dropKept(room.client);
    await settle(tester);
    expect(state.isRecording, isFalse);
    await tester.pumpWidget(const SizedBox());
    await away(tester);
    await pump(tester);
    expect(state.isRecording, isFalse);
    await finish(tester);
  });

  testWidgets('a kept recording that turned out silent says so on return', (
    tester,
  ) async {
    await pump(tester);
    state.startHandsFree();
    await settle(tester);
    phone.microphone.hear(500, 0);
    await settle(tester);
    // The chat closes before the microphone is off.
    final stopping = phone.microphone.stopping = Completer<void>();
    RecordingViewModelState.endForCall();
    await tester.pumpWidget(const SizedBox());
    stopping.complete();
    await away(tester);
    await pump(tester, isReturn: true);
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(milliseconds: 300));
    expect(state.isRecording, isFalse);
    expect(find.text(l10n.recordingNoSound), findsOneWidget);
    await finish(tester);
  });

  testWidgets('leaving a chat by hand still drops its recording', (
    tester,
  ) async {
    await pump(tester);
    state.startHandsFree();
    await speak(tester);
    await tester.pumpWidget(const SizedBox());
    await away(tester);
    await pump(tester);
    expect(state.isRecording, isFalse);
    await finish(tester);
  });

  testWidgets('a message sent just before the chat is left is still sent '
      '(CLIENT-AN1)', (tester) async {
    await pump(tester);
    state.startHandsFree();
    await speak(tester);
    state.controller.send();
    await tester.pumpWidget(const SizedBox());
    await settle(tester);
    expect(phone.sent.single.recording.milliseconds, 100);
    expect(tester.takeException(), isNull);
    expect(RecordingViewModelState.isRecordingAnywhere, isFalse);
    await tester.pump(const Duration(seconds: 6));
  });
}
