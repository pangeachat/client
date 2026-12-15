import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:record/record.dart';

import 'package:fluffychat/routes/chat/recording_take.dart';
import 'recording_fakes.dart';

/// These run as widget tests for their clock: nothing here waits for real.
/// Turning a microphone off needs real turns of the event loop, though.
void main() {
  late FakePhone phone;
  late List<RecordingEnd> ends;

  setUp(() async {
    phone = FakePhone();
    await phone.setUp();
    ends = [];
  });
  tearDown(() => phone.tearDown());

  RecordingTake take({Duration limit = const Duration(minutes: 5)}) =>
      RecordingTake(
        config: const RecordConfig(
          encoder: AudioEncoder.pcm16bits,
          sampleRate: 16000,
          numChannels: 1,
        ),
        limit: limit,
      )..onEnded = ends.add;

  Future<void> turnedOff(WidgetTester tester) async {
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(pumpEventQueue);
      await tester.pump();
    }
    expect(phone.microphone.isOn, isFalse);
  }

  testWidgets('stops at the limit, to the byte, and keeps the sound', (
    tester,
  ) async {
    final recording = take(limit: const Duration(seconds: 1));
    await recording.open();
    phone.microphone
      ..speak(900)
      ..speak(900);
    await tester.pump();

    expect(ends, [RecordingEnd.limit]);
    expect(recording.duration, const Duration(seconds: 1));
    expect(recording.toWav().length, 44 + 32000);
    await turnedOff(tester);
    expect(ends, hasLength(1));
  });

  testWidgets('a microphone that gives no more sound has stopped', (
    tester,
  ) async {
    final recording = take();
    await recording.open();
    phone.microphone.speak();
    await tester.pump(const Duration(milliseconds: 1900));
    expect(ends, isEmpty);
    phone.microphone.speak();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 2100));
    expect(ends, [RecordingEnd.microphoneStopped]);
    expect(recording.duration, const Duration(milliseconds: 200));
    await turnedOff(tester);
  });

  testWidgets('the first sound may take longer', (tester) async {
    final recording = take();
    await recording.open();
    await tester.pump(const Duration(milliseconds: 4900));
    expect(ends, isEmpty);
    await tester.pump(const Duration(milliseconds: 200));
    expect(ends, [RecordingEnd.microphoneStopped]);
    expect(recording.isAudible, isFalse);
    await turnedOff(tester);
  });

  testWidgets('a pause the phone made is an interruption; ours is not', (
    tester,
  ) async {
    final recording = take();
    await recording.open();
    phone.microphone.speak();
    await tester.pump();

    await recording.pause();
    phone.microphone
      ..isPausedByPhone = true
      ..states.add(RecordState.pause);
    await tester.pump(const Duration(minutes: 1));
    expect(ends, isEmpty);

    phone.microphone.isPausedByPhone = false;
    await recording.resume();
    // The phone's word of our own pause can arrive late.
    phone.microphone.states.add(RecordState.pause);
    await tester.pump();
    expect(ends, isEmpty);

    phone.microphone
      ..isPausedByPhone = true
      ..states.add(RecordState.pause);
    await tester.pump();
    expect(ends, [RecordingEnd.interrupted]);
    await turnedOff(tester);
  });

  testWidgets('silence is not audible, and speech is', (tester) async {
    final recording = take();
    await recording.open();
    phone.microphone.hear(100, 0);
    await tester.pump();
    expect(recording.isAudible, isFalse);
    phone.microphone.speak();
    await tester.pump();
    expect(recording.isAudible, isTrue);
    unawaited(recording.close());
    await turnedOff(tester);
  });

  testWidgets('a refused microphone is an answer, not an error', (
    tester,
  ) async {
    phone.microphone.isAllowed = false;
    final recording = take();
    expect(await recording.open(), isFalse);
    expect(phone.microphone.configs, isEmpty);
    unawaited(recording.stop());
    await turnedOff(tester);
  });
}
