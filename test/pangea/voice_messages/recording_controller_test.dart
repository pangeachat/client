import 'dart:async';

import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:record/record.dart';

import 'package:fluffychat/routes/chat/degradation_banner.dart';
import 'package:fluffychat/routes/chat/recording_controller.dart';
import 'recording_fakes.dart';

void main() {
  late FakePhone phone;
  late FakeServer server;
  late RecordingController recording;
  late List<RecordingProblem> problems;
  late int sentCount;

  FakeMicrophone mic() => phone.microphone;

  setUp(() async {
    phone = FakePhone();
    await phone.setUp();
    server = FakeServer();
    problems = [];
    sentCount = 0;
    recording = RecordingController(
      onSend: phone.onSend,
      onSent: () => sentCount++,
      onProblem: problems.add,
    );
  });

  tearDown(() async {
    recording.dispose();
    await pumpEventQueue();
  });

  Future<void> until(bool Function() isSo) async {
    for (var i = 0; i < 2000 && !isSo(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(isSo(), isTrue);
  }

  Future<void> reaches(RecordingPhase phase) =>
      until(() => recording.phase == phase);

  /// Starts and speaks, so that sound is being kept.
  Future<void> record({required bool isHold, bool isLive = false}) async {
    unawaited(
      recording.start(
        isHold: isHold,
        live: isLive
            ? server.transcript(
                finishTimeout: const Duration(milliseconds: 100),
              )
            : null,
      ),
    );
    await until(() => mic().isOn);
    mic().speak();
    await reaches(RecordingPhase.recording);
    if (!isLive) return;
    server.sayReady();
    await until(() => server.sounds.isNotEmpty);
  }

  group('a hold', () {
    test('sends the whole recording to be transcribed, live words or '
        'not', () async {
      await record(isHold: true, isLive: true);
      server.settle('hola');
      await until(() => recording.liveText.value == 'hola');
      mic().speak(200);
      await until(() => recording.elapsed.value.inMilliseconds == 300);

      recording.letGo();
      await reaches(RecordingPhase.idle);

      final message = phone.sent.single;
      expect(message.words, isNull);
      expect(message.recording.milliseconds, 300);
      expect(message.recording.wav.sublist(0, 4), 'RIFF'.codeUnits);
      expect(message.recording.wav.length, 44 + 16 * 2 * 300);
      expect(message.recording.waveform, hasLength(2));
      expect(sentCount, 1);
      expect(mic().isOn, isFalse);
    });

    test('that ends before any sound is kept sends nothing and says '
        'so', () async {
      mic().opening = Completer();
      unawaited(recording.start(isHold: true));
      await until(() => mic().configs.isNotEmpty);
      recording.letGo();
      expect(recording.phase, RecordingPhase.idle);
      expect(problems, [RecordingProblem.letGoTooSoon]);

      mic().opening!.complete();
      await until(() => mic().stopCount == 1);
      expect(phone.sent, isEmpty);
      expect(mic().isOn, isFalse);
    });

    test('let go to answer whether the microphone is allowed turns '
        'hands-free', () async {
      phone.wasAllowed = false;
      mic().opening = Completer();
      unawaited(recording.start(isHold: true));
      await until(() => mic().configs.isNotEmpty);
      recording.letGo();
      expect(recording.isHold, isFalse);

      mic().opening!.complete();
      await until(() => mic().isOn);
      mic().speak();
      await reaches(RecordingPhase.recording);
      expect(problems, isEmpty);
    });

    test('still sends when it is let go after the limit', () async {
      await record(isHold: true);
      mic().speak(301000);
      await reaches(RecordingPhase.ended);
      expect(recording.banner, DegradationBannerKind.limitReached);
      expect(phone.sent, isEmpty);

      recording.letGo();
      await reaches(RecordingPhase.idle);
      expect(phone.sent.single.recording.milliseconds, 300000);
    });

    test('that a call interrupts is kept, and the learner sends it', () async {
      await record(isHold: true);
      mic()
        ..isPausedByPhone = true
        ..states.add(RecordState.pause);
      await reaches(RecordingPhase.ended);
      expect(recording.isHold, isFalse);
      expect(recording.banner, DegradationBannerKind.interrupted);

      recording.letGo();
      await pumpEventQueue();
      expect(phone.sent, isEmpty);
      await recording.send();
      expect(phone.sent, hasLength(1));
    });
  });

  group('hands-free', () {
    test('with live words, stops to check them and sends the checked '
        'text', () async {
      server.lastWords = ['mundo'];
      await record(isHold: false, isLive: true);
      server.settle('ola');
      await until(() => recording.liveText.value == 'ola');
      expect(recording.stopsToCheck, isTrue);

      await recording.stop();
      expect(recording.phase, RecordingPhase.checking);
      final text = recording.editableController!;
      expect(text.text, 'ola mundo');
      expect(phone.sent, isEmpty);

      text.value = const TextEditingValue(text: 'hola mundo');
      await recording.send();
      final words = phone.sent.single.words!;
      expect(words.text, 'hola mundo');
      expect(words.originalAsrText, 'ola mundo');
      expect(words.isEdited, isTrue);
      expect(words.langCode, 'es');
      expect(recording.phase, RecordingPhase.idle);
    });

    test('with live transcription that heard no words, sends at once '
        '(#8209)', () async {
      await record(isHold: false, isLive: true);
      await recording.stop();
      expect(phone.sent.single.words, isNull);
      expect(recording.phase, RecordingPhase.idle);
    });

    test('without live transcription, sends at once and can pause', () async {
      await record(isHold: false);
      expect(recording.stopsToCheck, isFalse);
      expect(recording.canPause, isTrue);
      await recording.pause();
      expect(recording.phase, RecordingPhase.paused);
      await recording.resume();
      mic().speak();
      await pumpEventQueue();
      await recording.send();
      expect(phone.sent.single.recording.milliseconds, 200);
      expect(mic().configs.single.sampleRate, isNot(16000));
    });

    test('two presses on stop or send send once', () async {
      await record(isHold: false, isLive: true);
      server.settle('hola');
      await until(() => recording.liveText.value == 'hola');
      await Future.wait([recording.stop(), recording.stop()]);
      phone.sending = Completer();
      final sends = Future.wait([recording.send(), recording.send()]);
      await until(() => phone.sent.isNotEmpty);
      phone.sending!.complete();
      await sends;
      expect(phone.sent, hasLength(1));
    });

    test('a send that fails keeps the checked text to try again', () async {
      phone.sendFails = true;
      await record(isHold: false, isLive: true);
      server.settle('hola');
      await until(() => recording.liveText.value == 'hola');
      await recording.stop();
      await recording.send();
      expect(recording.phase, RecordingPhase.checking);
      expect(problems, [RecordingProblem.sendFailed]);

      recording.editableController!.value = const TextEditingValue(
        text: 'hola, Ana',
      );
      phone.sendFails = false;
      await recording.send();
      expect(phone.sent.last.words!.text, 'hola, Ana');
      expect(phone.sent.last.words!.isEdited, isTrue);
      expect(recording.phase, RecordingPhase.idle);
    });

    test('a message the server refuses is not called sent', () async {
      phone.isRefusedByServer = true;
      await record(isHold: false);
      await recording.send();
      expect(recording.phase, RecordingPhase.idle);
      expect(phone.sent, hasLength(1));
      expect(sentCount, 0);
      expect(problems, isEmpty);
    });

    test('a microphone that dies leaves the words to check', () async {
      await record(isHold: false, isLive: true);
      server.settle('hola');
      await until(() => recording.liveText.value == 'hola');
      mic().states.add(RecordState.stop);
      await reaches(RecordingPhase.checking);
      expect(recording.banner, DegradationBannerKind.microphoneStopped);
      expect(phone.sent, isEmpty);
    });
  });

  group('a call in the app', () {
    test('ends the recording, keeps it and says why', () async {
      await record(isHold: false);
      expect(recording.isKeptForReturn, isFalse);
      recording.endForCall();
      expect(recording.isKeptForReturn, isTrue);
      await reaches(RecordingPhase.ended);
      expect(mic().isOn, isFalse);
      expect(recording.banner, DegradationBannerKind.interrupted);
      expect(recording.isKeptForReturn, isTrue);

      // The chat closes and opens again: nobody hears from it in between.
      recording.setAside();
      await recording.send();
      expect(recording.phase, RecordingPhase.ended);
      expect(problems, isEmpty);
      recording
        ..onSend = phone.onSend
        ..onSent = () => sentCount++;
      await recording.send();
      expect(phone.sent, hasLength(1));
      expect(sentCount, 1);
      expect(recording.isKeptForReturn, isFalse);
    });

    test('keeps the words to check', () async {
      await record(isHold: false, isLive: true);
      server.settle('hola');
      await until(() => recording.liveText.value == 'hola');
      recording.endForCall();
      await reaches(RecordingPhase.checking);
      expect(recording.isKeptForReturn, isTrue);
    });

    test('drops a recording that has kept no sound yet', () async {
      unawaited(recording.start(isHold: false));
      recording.endForCall();
      expect(recording.phase, RecordingPhase.idle);
      expect(recording.isKeptForReturn, isFalse);
      expect(problems, isEmpty);
    });

    test('keeps a recording the learner ended and is still checking', () async {
      await record(isHold: false, isLive: true);
      server.settle('hola');
      await until(() => recording.liveText.value == 'hola');
      await recording.stop();
      expect(recording.isKeptForReturn, isFalse);
      recording.endForCall();
      expect(recording.phase, RecordingPhase.checking);
      expect(recording.isKeptForReturn, isTrue);
    });

    test('keeps a recording the phone stopped when the call rang', () async {
      await record(isHold: false);
      mic()
        ..isPausedByPhone = true
        ..states.add(RecordState.pause);
      await reaches(RecordingPhase.ended);
      expect(recording.isKeptForReturn, isFalse);
      recording.endForCall();
      expect(recording.isKeptForReturn, isTrue);
      expect(recording.banner, DegradationBannerKind.interrupted);
    });

    test('a hold set aside can be sent with a press on return', () async {
      await record(isHold: true);
      mic().speak(301000);
      await reaches(RecordingPhase.ended);
      expect(recording.isHold, isTrue);
      recording
        ..endForCall()
        ..setAside();
      expect(recording.isHold, isFalse);
      expect(recording.isKeptForReturn, isTrue);
      recording.onSend = phone.onSend;
      await recording.send();
      expect(phone.sent, hasLength(1));
    });

    test(
      'remembers why a recording was dropped with its chat closed',
      () async {
        unawaited(recording.start(isHold: false));
        await until(() => mic().isOn);
        mic().hear(500, 0);
        await reaches(RecordingPhase.recording);
        recording
          ..endForCall()
          ..setAside();
        await reaches(RecordingPhase.idle);
        expect(problems, isEmpty);
        expect(recording.problemWhileAside, RecordingProblem.noSound);
      },
    );
  });

  test('live words that stop leave the recording going, and it is transcribed '
      'in full', () async {
    await record(isHold: false, isLive: true);
    server.settle('hola');
    await until(() => recording.liveText.value == 'hola');
    server.hangUp();
    await until(() => !recording.isLive);
    expect(recording.phase, RecordingPhase.recording);
    expect(recording.banner, DegradationBannerKind.degradedToBatch);

    recording.dismissBanner();
    expect(recording.banner, DegradationBannerKind.none);
    mic().speak();
    await pumpEventQueue();
    await recording.send();
    expect(phone.sent.single.words, isNull);
    expect(phone.sent.single.recording.milliseconds, 200);
  });

  test('live words that stop after the limit leave its message up', () async {
    await record(isHold: true, isLive: true);
    mic().speak(5 * 60 * 1000);
    await reaches(RecordingPhase.ended);
    expect(recording.banner, DegradationBannerKind.limitReached);
    server.hangUp();
    await until(() => !recording.isLive);
    expect(recording.banner, DegradationBannerKind.limitReached);
  });

  test('a backup engine is mentioned and stays live', () async {
    await record(isHold: false, isLive: true);
    server.sayBackupEngine();
    await until(() => recording.banner == DegradationBannerKind.degradedLive);
    expect(recording.isLive, isTrue);
  });

  test('silence is not sent', () async {
    unawaited(recording.start(isHold: false));
    await until(() => mic().isOn);
    mic().hear(500, 0);
    await reaches(RecordingPhase.recording);
    await recording.send();
    expect(phone.sent, isEmpty);
    expect(problems, [RecordingProblem.noSound]);
    expect(recording.phase, RecordingPhase.idle);
  });

  test('a refused microphone and a broken one are told apart', () async {
    mic().isAllowed = false;
    await recording.start(isHold: false);
    expect(problems, [RecordingProblem.refused]);

    mic()
      ..isAllowed = true
      ..openError = PlatformException(code: 'record');
    await recording.start(isHold: false);
    expect(problems.last, RecordingProblem.microphoneUnavailable);
    expect(recording.phase, RecordingPhase.idle);
  });

  test('canceling while the last words are awaited drops them', () async {
    server.closesOnStop = false;
    await record(isHold: false, isLive: true);
    server.settle('hola');
    await until(() => recording.liveText.value == 'hola');
    final stopping = recording.stop();
    await reaches(RecordingPhase.finishing);
    recording.cancel();
    await stopping;
    expect(recording.phase, RecordingPhase.idle);
    expect(recording.editableController, isNull);
    expect(server.sink.isClosed, isTrue);
  });

  test('a screen that cannot be kept on does not stop the recording', () async {
    phone.wakelock.fails = true;
    await record(isHold: false);
    expect(problems, isEmpty);
  });

  test('keeps the screen on only while a message is being made', () async {
    await record(isHold: false);
    expect(phone.wakelock.isOn, isTrue);
    recording.cancel();
    await pumpEventQueue();
    expect(phone.wakelock.isOn, isFalse);
  });
}
