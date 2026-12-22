// ActiveCall: which device records, and what the devices tell each other
// and the roster.
// Fakes and setup: active_call_fixture.dart.

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/routes/chat/calls/active_call.dart';
import 'package:fluffychat/routes/chat/calls/call_roster.dart';
import 'package:fluffychat/routes/chat/calls/call_token_repo.dart';
import 'package:fluffychat/routes/chat/calls/capture_election.dart';
import 'active_call_fixture.dart';
import 'call_token_repo_test.dart' show jwtWith;

void main() {
  setUpActiveCallTests();

  group('which device records', () {
    test('this one, when it is alone in the call', () async {
      final (call, calls, _, _) = await build();
      // A call has to have somebody on it to be recorded: nothing is
      // captured while it is still ringing.
      calls.remotePresent = true;
      calls.devicesInCall = [calls.client.deviceID!];
      await call.start(roomStub(calls.client), video: false);
      expect(call.isRecording, isTrue);
    });

    test(
      'not this one, when a device sorting lower is already there',
      () async {
        final (call, calls, _, _) = await build();
        calls.devicesInCall = ['AAAAAAAAAA', calls.client.deviceID!];
        await call.start(roomStub(calls.client), video: false);

        expect(call.isRecording, isFalse);
        expect(
          trace.steps,
          isNot(contains('capture.start')),
          reason: 'the other device is recording; this one would double-count',
        );
      },
    );

    test('this one takes over when the other device leaves', () async {
      final (call, calls, _, _) = await build();
      // A call has to have somebody on it to be recorded: nothing is
      // captured while it is still ringing.
      calls.remotePresent = true;
      calls.devicesInCall = ['AAAAAAAAAA', calls.client.deviceID!];
      await call.start(roomStub(calls.client), video: false);
      expect(call.isRecording, isFalse);

      await calls.participantsBecome([calls.client.deviceID!]);
      expect(call.isRecording, isTrue, reason: 'it is alone now');
      expect(trace.steps, contains('capture.start'));
    });

    test('this one stops when a device sorting lower arrives', () async {
      final (call, calls, _, _) = await buildElection();
      // A call has to have somebody on it to be recorded: nothing is
      // captured while it is still ringing.
      calls.remotePresent = true;
      calls.devicesInCall = [calls.client.deviceID!];
      await call.start(roomStub(calls.client), video: false);
      expect(call.isRecording, isTrue);
      trace.steps.clear();

      await calls.participantsBecome(['AAAAAAAAAA', calls.client.deviceID!]);
      expect(call.isRecording, isFalse);
      expect(
        trace.steps,
        contains('capture.stop'),
        reason: 'and what was already said is flushed, not dropped',
      );
    });

    test('a device sorting higher does not displace this one', () async {
      final (call, calls, _, _) = await build();
      // A call has to have somebody on it to be recorded: nothing is
      // captured while it is still ringing.
      calls.remotePresent = true;
      calls.devicesInCall = [calls.client.deviceID!];
      await call.start(roomStub(calls.client), video: false);
      trace.steps.clear();

      await calls.participantsBecome(['zzzzzzzzzz', calls.client.deviceID!]);
      expect(call.isRecording, isTrue);
      expect(trace.steps, isNot(contains('capture.stop')));
    });

    /// A device the SDK cannot name, which is a logout landing mid-call.
    ///
    /// The election breaks its tie on device id, and the empty string this used
    /// to substitute for a missing one sorts BEFORE every real id — so such a
    /// device elected ITSELF over every sibling, unconditionally, and both went
    /// on to deliver the same stretch. Duplicate analytics is the one outcome
    /// the election exists to prevent.
    test('a device with no id stands aside rather than winning', () async {
      final (call, calls, _, _) = await buildElection();
      final myDeviceId = calls.client.deviceID!;
      calls.remotePresent = true;
      calls.devicesInCall = [myDeviceId];
      await call.start(roomStub(calls.client), video: false);
      expect(call.isRecording, isTrue);
      trace.steps.clear();

      (calls.client as ForgetfulClient).forgotDevice = true;
      // A sibling this device BEAT while it still had a name, so the outcome
      // here can only have come from the missing id.
      await calls.participantsBecome(['zzzzzzzzzz']);

      expect(call.isRecording, isFalse);
      expect(
        trace.steps,
        contains('capture.stop'),
        reason: 'and what it already holds is flushed, not dropped',
      );
    });

    test('a device with no id still records when it is alone', () async {
      // Standing aside is for somebody. Alone there is nobody to produce a
      // duplicate with, and refusing would cost the call's analytics to
      // prevent nothing.
      final (call, calls, _, _) = await build();
      final myDeviceId = calls.client.deviceID!;
      calls.remotePresent = true;
      calls.devicesInCall = ['AAAAAAAAAA', myDeviceId];
      await call.start(roomStub(calls.client), video: false);
      expect(call.isRecording, isFalse, reason: 'the other device sorts lower');

      (calls.client as ForgetfulClient).forgotDevice = true;
      await calls.participantsBecome([]);

      expect(call.isRecording, isTrue);
    });

    test('a recorder that will not start does not fail the call', () async {
      // Recording is not the call. A tap that cannot open costs analytics; it
      // must never stop someone placing a voice call.
      final (call, calls, _, capture) = await build();
      calls.devicesInCall = [calls.client.deviceID!];
      capture.startError = StateError('no renderer available');

      await call.start(roomStub(calls.client), video: false);

      expect(call.stage, CallStage.connected);
      expect(trace.steps, contains('announce'));
    });

    test('a handover is not overtaken by the one before it', () async {
      // A device can be displaced and reinstated faster than a flush completes.
      // Starting the new recording while the old stop is still unwinding would
      // let that stop cancel the new tap and close its sink underneath it.
      final (call, calls, _, capture) = await buildElection();
      // A call has to have somebody on it to be recorded: nothing is
      // captured while it is still ringing.
      calls.remotePresent = true;
      calls.devicesInCall = [calls.client.deviceID!];
      await call.start(roomStub(calls.client), video: false);
      trace.steps.clear();

      capture.holdStop = Completer<void>();
      await calls.participantsBecome(['AAAAAAAAAA', calls.client.deviceID!]);
      await calls.participantsBecome([calls.client.deviceID!]);

      expect(trace.steps, [
        'capture.stop',
      ], reason: 'the restart waits for the stop it follows');

      capture.holdStop!.complete();
      await pumpEventQueue();
      expect(trace.steps, ['capture.stop', 'capture.start']);
    });

    test('hanging up waits for a flush already in progress', () async {
      // A device displaced moments before the hangup has a stop still unwinding
      // while it no longer counts as capturing. Finishing teardown then would
      // let the call be written before the last words were transcribed.
      final (call, calls, _, capture) = await build();
      // A call has to have somebody on it to be recorded: nothing is
      // captured while it is still ringing.
      calls.remotePresent = true;
      calls.devicesInCall = [calls.client.deviceID!];
      await call.start(roomStub(calls.client), video: false);

      capture.holdStop = Completer<void>();
      await calls.participantsBecome(['AAAAAAAAAA', calls.client.deviceID!]);

      var torn = false;
      final hangingUp = call.hangUp().then((_) => torn = true);
      await pumpEventQueue();
      expect(torn, isFalse, reason: 'teardown is waiting on the flush');

      capture.holdStop!.complete();
      await hangingUp;
      expect(torn, isTrue);
    });

    test('hanging up asks the recorder not to wait for choreo', () async {
      // The one place this is decided. Teardown must release the microphone and
      // the membership without waiting on a transcription, because until the
      // membership is back this account reads as busy -- which refuses the next
      // call AND silently swallows an incoming ring.
      final (call, calls, _, capture) = await build();
      calls.remotePresent = true;
      calls.devicesInCall = [calls.client.deviceID!];
      await call.start(roomStub(calls.client), video: false);

      await call.hangUp();

      expect(
        capture.stopSettledDeliveries.first,
        isFalse,
        reason: 'teardown must not hold the call open for choreo',
      );
    });

    test('a start that threw is retried by the next election', () async {
      // Recording state must follow what actually happened, not what was
      // intended, or a failed tap is remembered as open and never reattempted.
      final (call, calls, _, capture) = await buildElection();
      // A call has to have somebody on it to be recorded: nothing is
      // captured while it is still ringing.
      calls.remotePresent = true;
      calls.devicesInCall = [calls.client.deviceID!];
      capture.startError = StateError('no renderer');
      await call.start(roomStub(calls.client), video: false);

      expect(call.isRecording, isFalse, reason: 'it did not actually start');

      capture.startError = null;
      trace.steps.clear();
      await calls.participantsBecome([calls.client.deviceID!, 'zzzzzzzzzz']);
      expect(trace.steps, contains('capture.start'));
      expect(call.isRecording, isTrue);
    });

    test('a phantom sibling is dropped by the periodic re-election', () async {
      // A sibling device that crashed leaves a membership that lapses on a
      // timer, not an event. This device deferred to it; the periodic tick is
      // what lets it notice the phantom is gone and take over recording.
      final (call, calls, _, _) = await build();
      // A call has to have somebody on it to be recorded: nothing is
      // captured while it is still ringing.
      calls.remotePresent = true;
      calls.devicesInCall = ['AAAAAAAAAA', calls.client.deviceID!];
      await call.start(roomStub(calls.client), video: false);
      expect(call.isRecording, isFalse, reason: 'deferred to the lower id');

      // The phantom expires and leaves room state.
      calls.devicesInCall = [calls.client.deviceID!];
      await call.tickReelectionForTest();

      expect(call.isRecording, isTrue, reason: 'it took over');
    });

    test('participant changes after hangup are ignored', () async {
      final (call, calls, _, _) = await build();
      calls.devicesInCall = [calls.client.deviceID!];
      await call.start(roomStub(calls.client), video: false);
      await call.hangUp();
      trace.steps.clear();

      await calls.participantsBecome(['AAAAAAAAAA']);
      expect(trace.steps, isEmpty, reason: 'the call is over');
    });
  });

  group('a device that cannot record says so', () {
    /// A call with somebody on it, this device recording, and one sibling
    /// sorting ABOVE this device -- so device id alone would never displace it
    /// and anything that does is capability.
    Future<(ActiveCall, FakeCalls, FakeCapture)>
    recordingBesideAHigherSibling() async {
      final (call, calls, _, capture) = await buildElection();
      calls.remotePresent = true;
      calls.devicesInCall = [calls.client.deviceID!, 'zzzzzzzzzz'];
      await call.start(roomStub(calls.client), video: false);
      expect(call.isRecording, isTrue, reason: 'the premise of these tests');
      trace.steps.clear();
      return (call, calls, capture);
    }

    test('a device with nothing published tells its siblings', () async {
      // A trackless device used to leave the election before ranking, so it
      // published nothing and every sibling went on deferring to it on device
      // id -- and NOBODY recorded the call.
      final (call, calls, _, _) = await buildElection(hasTrack: false);
      calls.remotePresent = true;
      calls.devicesInCall = [calls.client.deviceID!, 'zzzzzzzzzz'];

      await call.start(roomStub(calls.client), video: false);

      expect(call.isRecording, isFalse, reason: 'nothing to record from');
      expect(calls.roster!.announced, contains(false));
    });

    test('a device whose tap is gone tells its siblings', () async {
      // Every reason a device cannot record reaches BOTH the ranking and the
      // announcement through one expression, so there is no way to stand aside
      // quietly -- which is the state in which every sibling defers to a device
      // that is recording nothing.
      final (_, calls, capture) = await recordingBesideAHigherSibling();

      capture.loseTapForGood();
      await pumpEventQueue();

      expect(calls.roster!.announced, contains(false));
    });

    test('it does not stand aside until that has landed', () async {
      // The pessimistic local answer must never run ahead of what the siblings
      // can see. A device that flipped to "cannot" while the write was stalled
      // would tie every sibling on capability and lose the device-id tiebreak
      // to itself: nobody records at all, for as long as the signal is stuck.
      final (call, calls, capture) = await recordingBesideAHigherSibling();
      calls.roster!.holdAnnounce = Completer<void>();

      capture.loseTapForGood();
      await pumpEventQueue();

      expect(
        trace.steps,
        contains('capture.start'),
        reason: 'it keeps trying while its siblings still read it as able',
      );
      expect(call.isRecording, isFalse, reason: 'and honestly reports failure');
      calls.roster!.holdAnnounce!.complete();
    });

    test('and once it has landed, the capable sibling takes over', () async {
      // The point of the whole ranking. Without it the device that just failed
      // wins the election again on device id, attaches the same tap for the
      // same reason, and the call goes untranscribed while a working sibling
      // sits second in line.
      final (call, calls, capture) = await recordingBesideAHigherSibling();
      // Published for real. Left to the roster's silence-means-able default the
      // check at the end would be reading the fixture back out of itself, and
      // no change to how a sibling's capability is parsed or ranked could move
      // it.
      calls.roster!.attributes = {
        '${calls.client.userID}:zzzzzzzzzz': {
          CallRoster.canCaptureAttribute: 'yes',
        },
      };
      calls.roster!.recompute();

      capture.loseTapForGood();
      await pumpEventQueue();
      // The announcement has landed by here, and this device has already had
      // its one optimistic restart while its siblings still read it as able.
      trace.steps.clear();
      await call.tickReelectionForTest();

      expect(
        trace.steps,
        isNot(contains('capture.start')),
        reason: 'it stopped handing itself a recording it cannot perform',
      );
      expect(call.isRecording, isFalse);
      expect(
        calls.roster!.siblingCanCapture('zzzzzzzzzz'),
        isTrue,
        reason: 'and it stood aside for a sibling that says it can',
      );
    });

    test('and it does not take the recording back until that has', () async {
      // The other direction, and the one that costs the learner. A device whose
      // microphone came back ranks itself able the instant it finds out --
      // while every sibling still reads the "cannot" it published, and one of
      // them is recording precisely because of it. Both are then elected in
      // their own view, so both capture the same seconds and NEITHER discards:
      // the convergence duplicate this whole feature exists to remove, in a
      // window the discard does not cover.
      final (call, calls, capture) = await recordingBesideAHigherSibling();
      capture.loseTapForGood();
      await pumpEventQueue();
      await call.tickReelectionForTest();
      expect(call.isRecording, isFalse, reason: 'the premise: it stood aside');

      // The microphone comes back while the "yes" is still on the wire.
      calls.roster!.holdAnnounce = Completer<void>();
      capture.tapWorks = true;
      trace.steps.clear();
      await call.tickReelectionForTest();

      expect(
        trace.steps,
        isNot(contains('capture.start')),
        reason: 'its siblings still read it as unable, and one is recording',
      );
      expect(call.isRecording, isFalse);
      calls.roster!.holdAnnounce!.complete();
    });

    test('a microphone acquired after connect re-enters the election', () async {
      // An unmute republishes the audio track, so a device that connected
      // before its microphone was up has one only later. Read once at connect,
      // it stayed trackless -- and silent -- for the whole call.
      final (call, calls, media, capture) = await buildElection(
        hasTrack: false,
      );
      calls.remotePresent = true;
      calls.devicesInCall = [calls.client.deviceID!];
      await call.start(roomStub(calls.client), video: false);
      expect(call.isRecording, isFalse, reason: 'nothing to record from yet');
      trace.steps.clear();

      media.hasTrack = true;
      await call.tickReelectionForTest();

      expect(trace.steps, contains('capture.start'));
      expect(call.isRecording, isTrue);
      expect(capture.discardRequests.last, isFalse);
    });
  });

  group('two devices that answered the same ring at once', () {
    // Whole seconds, because that is all the SFU's stamp ever carries.
    final joinedAt = DateTime.utc(2026, 8, 29, 12, 0, 30);
    final aSecondEarlier = joinedAt.subtract(const Duration(seconds: 1));

    /// A sibling naming an uninterrupted run of captured audio.
    Map<String, String> recording(String run, {bool alsoAble = true}) => {
      if (alsoAble) CallRoster.canCaptureAttribute: 'yes',
      CallRoster.capturingAttribute: CaptureReport.published(run),
    };

    /// A sibling that has SAID it is not recording, which is a different thing
    /// from one that has said nothing.
    Map<String, String> idle() => {
      CallRoster.capturingAttribute: CaptureReport.published(null),
    };

    test('a successor only seen AFTER we started keeps our tail', () async {
      // It joined a whole resolution step earlier and it names a run, so both
      // of the readings taken at the handover say discard. But this device was
      // recording before it could see the sibling at all, and nothing it
      // observed says what the sibling was doing then -- the run token proves
      // continuity forward from the moment it was first seen and no further
      // back. An earlier join stamp does not fill that in: it says the sibling
      // was in the ROOM first, and a device can sit in a call for a long time
      // before its first frame arrives.
      final (call, calls, _, capture) = await buildElection();
      calls.roster!.myJoin = (true, joinedAt);
      calls.roster!.joins = {
        '${calls.client.userID}:AAAAAAAAAA': (true, aSecondEarlier),
      };
      calls.roster!.attributes = {
        '${calls.client.userID}:AAAAAAAAAA': recording('7'),
      };
      calls.remotePresent = true;
      calls.devicesInCall = [calls.client.deviceID!];
      await call.start(roomStub(calls.client), video: false);
      expect(call.isRecording, isTrue);

      await calls.participantsBecome(['AAAAAAAAAA', calls.client.deviceID!]);

      expect(call.isRecording, isFalse, reason: 'displaced all the same');
      expect(capture.discardRequests.last, isFalse);
    });

    test('a successor that only says it CAN record keeps our tail', () async {
      // Its join time and its device id both say discard, and it advertises
      // that it can record -- but capability is TRUE FOR SILENCE, so a device
      // whose tap attached and then produced nothing goes on saying it for the
      // fifteen seconds its own watchdog takes to fire. Reading that as "it
      // recorded" throws away the only copy of what the learner said, on
      // exactly the failure the watchdog exists to detect.
      final (call, calls, _, capture) = await buildElection();
      calls.roster!.myJoin = (true, joinedAt);
      calls.roster!.joins = {
        '${calls.client.userID}:AAAAAAAAAA': (true, aSecondEarlier),
      };
      calls.roster!.attributes = {
        '${calls.client.userID}:AAAAAAAAAA': {
          CallRoster.canCaptureAttribute: 'yes',
        },
      };
      calls.remotePresent = true;
      calls.devicesInCall = [calls.client.deviceID!];
      await call.start(roomStub(calls.client), video: false);
      expect(call.isRecording, isTrue);

      await calls.participantsBecome(['AAAAAAAAAA', calls.client.deviceID!]);

      expect(call.isRecording, isFalse, reason: 'displaced all the same');
      expect(capture.discardRequests.last, isFalse);
    });

    /// This device recording beside a sibling that joined much earlier and
    /// sorts AFTER it on device id, so this device wins the election and the
    /// sibling only takes over once this one loses its tap. The sibling's
    /// opening statement is the variable each of the next three tests changes.
    Future<(ActiveCall, FakeCalls, FakeCapture)> recordingBeside(
      Map<String, String> saying, {
      void Function(FakeCalls calls)? afterFirstFrame,
    }) async {
      final (call, calls, _, capture) = await buildElection();
      if (afterFirstFrame != null) {
        capture.afterFirstFrame = () => afterFirstFrame(calls);
      }
      calls.roster!.myJoin = (true, joinedAt);
      calls.roster!.joins = {
        '${calls.client.userID}:zzzzzzzzzz': (
          true,
          joinedAt.subtract(const Duration(seconds: 20)),
        ),
      };
      calls.roster!.attributes = {'${calls.client.userID}:zzzzzzzzzz': saying};
      calls.remotePresent = true;
      calls.devicesInCall = [calls.client.deviceID!, 'zzzzzzzzzz'];
      await call.start(roomStub(calls.client), video: false);
      expect(call.isRecording, isTrue, reason: 'the premise of these tests');
      return (call, calls, capture);
    }

    /// The sibling ends up recording run 7 and this device hands over to it.
    Future<void> handOverTo(
      ActiveCall call,
      FakeCalls calls,
      FakeCapture capture,
    ) async {
      calls.roster!.attributes = {
        '${calls.client.userID}:zzzzzzzzzz': recording('7'),
      };
      calls.roster!.recompute();
      await pumpEventQueue();
      capture.loseTapForGood();
      await pumpEventQueue();
      await call.tickReelectionForTest();
      expect(call.isRecording, isFalse, reason: 'the sibling has it now');
    }

    test(
      'a successor that goes quiet mid-stretch still takes our tail',
      () async {
        // Silence is not a denial. The sibling was already recording run 7 when
        // this stretch opened; a dropped attribute update, or a write that failed
        // and has not been re-asserted, leaves us hearing nothing from it for a
        // while. Reading that as "it stopped" and remembering it keeps a
        // duplicate of a stretch the sibling really holds.
        final (call, calls, capture) = await recordingBeside(recording('7'));

        calls.roster!.attributes = {
          '${calls.client.userID}:zzzzzzzzzz': const {},
        };
        calls.roster!.recompute();
        await pumpEventQueue();

        await handOverTo(call, calls, capture);

        expect(capture.discardRequests.last, isTrue);
      },
    );

    test('the ledger opens at our first frame, not at a later election', () async {
      // The gap between the two is up to a whole presence tick, and a sibling
      // that changed what it was doing inside it would be judged on the later
      // reading as though it were the opening one. Here the sibling was in run
      // 7 when this stretch opened and has moved to run 8 by the time the next
      // election looks -- a stop and a restart, with a hole in the middle that
      // only the opening reading can reveal.
      final (call, calls, capture) = await recordingBeside(
        recording('7'),
        // It stops and restarts INSIDE that window. Only a reading taken at our
        // own first frame catches run 7; every later one sees run 8 alone, and
        // reads a sibling that has already broken as one that never did.
        afterFirstFrame: (calls) {
          calls.roster!.attributes = {
            '${calls.client.userID}:zzzzzzzzzz': recording('8'),
          };
          calls.roster!.recompute();
        },
      );

      capture.loseTapForGood();
      await pumpEventQueue();
      await call.tickReelectionForTest();

      expect(call.isRecording, isFalse, reason: 'the sibling has it now');
      expect(capture.discardRequests.last, isFalse);
    });

    test('a successor first heard from mid-stretch keeps our tail', () async {
      // The same observation sequence as the test above with the OPPOSITE truth
      // underneath it, and this device cannot tell them apart: the sibling was
      // silent when we opened because its `no` was in flight, or was overwritten
      // by its own run before we ever read it, and its first frame came after
      // ours. It holds the second half of this stretch and not the first. Since
      // the two are indistinguishable, the tie goes to keeping the audio -- a
      // duplicate is a wrong number, a discard is a thing the learner said that
      // nothing anywhere still holds.
      final (call, calls, capture) = await recordingBeside(const {});

      await handOverTo(call, calls, capture);

      expect(capture.discardRequests.last, isFalse);
    });

    test('a successor that SAID it was idle stays disqualified', () async {
      // The other side of the same coin, and why devices publish "no" at all.
      // A sibling that TOLD us it was not recording while our stretch ran holds
      // none of what came before it took over -- and unlike silence, that is a
      // sentence it actually said. Without the explicit denial this case is
      // indistinguishable from the one above, and one of the two has to be
      // wrong.
      final (call, calls, capture) = await recordingBeside(idle());

      await handOverTo(call, calls, capture);

      expect(capture.discardRequests.last, isFalse);
    });

    test(
      'a successor recording the same run throughout takes our tail',
      () async {
        // The shape that proves a duplicate, and the only one that can. This
        // device WATCHED the sibling recording run 7 from its own first frame
        // through to the handover, so every second it is about to destroy is a
        // second the sibling was holding. Delivering it would credit the learner
        // twice for saying something once, because the sink keys a result by
        // capture session and two devices are two sessions.
        final (call, calls, capture) = await recordingBeside(recording('7'));

        await handOverTo(call, calls, capture);

        expect(capture.discardRequests.last, isTrue);
      },
    );

    test('a successor whose run changed mid-stretch keeps our tail', () async {
      // A sibling that stopped and started again holds a stretch with a hole in
      // it. Attribute writes are last-write-wins, so the `no` in between can
      // never reach us and both readings say "recording" -- the run token
      // changing is the ONLY evidence the gap happened. Without it this tail is
      // dropped and the seconds in the gap belong to nobody.
      final (call, calls, capture) = await recordingBeside(recording('6'));

      await handOverTo(call, calls, capture);

      expect(capture.discardRequests.last, isFalse);
    });

    test('two devices that joined in the same second keep their tails', () async {
      // The stamp is derived from a whole-second field, so a device that joined
      // at 12:00:30.001 and one that joined at 12:00:30.900 read as EQUAL --
      // and the earlier one, discarding on that equality, destroys nine hundred
      // milliseconds the other was never in the room for. The successor IS
      // recording here, which is the point: the join stamps are what refuse.
      final (call, calls, _, capture) = await buildElection();
      calls.roster!.myJoin = (true, joinedAt);
      calls.roster!.joins = {
        '${calls.client.userID}:AAAAAAAAAA': (true, joinedAt),
      };
      calls.roster!.attributes = {
        '${calls.client.userID}:AAAAAAAAAA': recording('7'),
      };
      calls.remotePresent = true;
      calls.devicesInCall = [calls.client.deviceID!];
      await call.start(roomStub(calls.client), video: false);
      expect(call.isRecording, isTrue);

      await calls.participantsBecome(['AAAAAAAAAA', calls.client.deviceID!]);

      expect(call.isRecording, isFalse);
      expect(capture.discardRequests.last, isFalse);
    });

    /// The same handover [recordingBeside] sets up -- a sibling recording run 7
    /// from before our first frame, taking over when our tap dies -- with both
    /// devices stamped inside ONE second, so the coarse readings order nothing
    /// and only the SFU's millisecond stamps can decide.
    ///
    /// [siblingMs] and [mineMs] are offsets into that second. The identity our
    /// own stamp is filed under is deliberately NOT `'$userId:$deviceId'`: the
    /// key is the string the SFU used, and a call site that composed one out of
    /// the parts this device holds would look up a device nobody named, fall
    /// back to the second, and look perfectly correct while doing it.
    Future<bool> discardsWithFineStamps({
      required int siblingMs,
      required int mineMs,
      bool siblingSentFineField = true,
    }) async {
      final (call, calls, media, capture) = await buildElection();
      const myIdentity = '@somebody:elsewhere:PHONE:2';
      final siblingIdentity = '${calls.client.userID}:zzzzzzzzzz';
      final secondsMs = joinedAt.millisecondsSinceEpoch;
      calls.roster!.myMemberIdentity = myIdentity;
      calls.roster!.myJoin = (true, joinedAt);
      calls.roster!.joins = {siblingIdentity: (true, joinedAt)};
      calls.roster!.attributes = {siblingIdentity: recording('7')};
      media.recordJoinStamps([
        (
          identity: myIdentity,
          secondsMs: secondsMs,
          ms: secondsMs + mineMs,
          sid: 'PA_mine',
          version: 0,
          hasLeft: false,
        ),
        (
          identity: siblingIdentity,
          secondsMs: secondsMs,
          // Zero is what an SFU older than livekit-server v1.8.4 leaves on the
          // wire, and it is indistinguishable from one that set the field to
          // zero on purpose.
          ms: siblingSentFineField ? secondsMs + siblingMs : 0,
          sid: 'PA_sibling',
          version: 0,
          hasLeft: false,
        ),
      ]);
      calls.remotePresent = true;
      calls.devicesInCall = [calls.client.deviceID!, 'zzzzzzzzzz'];
      await call.start(roomStub(calls.client), video: false);
      expect(call.isRecording, isTrue, reason: 'the premise of these tests');

      capture.loseTapForGood();
      await pumpEventQueue();
      await call.tickReelectionForTest();
      expect(call.isRecording, isFalse, reason: 'the sibling has it now');

      return capture.discardRequests.last;
    }

    test('the SFU millisecond stamps order a pair one second cannot', () async {
      // The narrowing, end to end. Everything else is identical to the test
      // above -- which keeps its tail because two whole-second stamps order
      // nothing -- and the millisecond readings the SFU sent for the same two
      // joins put the sibling in the room 452ms first.
      expect(await discardsWithFineStamps(siblingMs: 48, mineMs: 500), isTrue);
    });

    test('the same pair the other way round still keeps our tail', () async {
      // The shape the two-device experiment actually produced, and the reason
      // the finer reading is not simply more discards: the sibling joined AFTER
      // us inside the same second, so it holds none of what we recorded first.
      expect(await discardsWithFineStamps(siblingMs: 500, mineMs: 48), isFalse);
    });

    test('a sibling behind an older SFU is still judged by the second', () async {
      // A pair, not a deployment. Our own join is stated to the millisecond and
      // the sibling's is not, and the two readings measure different things --
      // one an instant, the other the second it fell in. Comparing them anyway
      // would put the sibling 500ms ahead of us and destroy the tail.
      expect(
        await discardsWithFineStamps(
          siblingMs: 48,
          mineMs: 500,
          siblingSentFineField: false,
        ),
        isFalse,
      );
    });

    test('the request is in before the reconcile that stops the tap', () async {
      // Teardown stops the recorder DIRECTLY, outside the serialised handover
      // chain, so its stop can reach the flush while this election's reconcile
      // is still queued. A request made inside the reconcile would arrive after
      // the audio had already gone -- whatever its value would have been.
      final (call, calls, _, capture) = await buildElection();
      calls.roster!.myJoin = (true, joinedAt);
      calls.roster!.joins = {
        '${calls.client.userID}:AAAAAAAAAA': (true, aSecondEarlier),
      };
      calls.roster!.attributes = {
        '${calls.client.userID}:AAAAAAAAAA': recording('7'),
      };
      calls.remotePresent = true;
      calls.devicesInCall = [calls.client.deviceID!];
      await call.start(roomStub(calls.client), video: false);
      trace.steps.clear();
      final before = capture.discardRequests.length;
      // Deliberately NOT pumped: the roster notifies synchronously, so this is
      // the instant after the election decided and before anything it queued
      // has run.
      calls.devicesInCall = ['AAAAAAAAAA', calls.client.deviceID!];

      expect(
        trace.steps,
        isNot(contains('capture.stop')),
        reason: 'the reconcile has not run yet',
      );
      expect(
        capture.discardRequests.length,
        greaterThan(before),
        reason: 'and the election has already stated the tail is fate',
      );
    });

    test('a successor that arrived later keeps our tail', () async {
      // It was not in the call while we were recording, so nobody else holds
      // those words and discarding them destroys the only copy. It IS recording
      // now, which is the point: the join times are what refuse.
      final (call, calls, _, capture) = await buildElection();
      calls.roster!.myJoin = (true, joinedAt);
      calls.roster!.joins = {
        '${calls.client.userID}:AAAAAAAAAA': (
          true,
          joinedAt.add(const Duration(seconds: 20)),
        ),
      };
      calls.roster!.attributes = {
        '${calls.client.userID}:AAAAAAAAAA': recording('7'),
      };
      calls.remotePresent = true;
      calls.devicesInCall = [calls.client.deviceID!];
      await call.start(roomStub(calls.client), video: false);
      await calls.participantsBecome(['AAAAAAAAAA', calls.client.deviceID!]);

      expect(call.isRecording, isFalse, reason: 'displaced all the same');
      expect(capture.discardRequests.last, isFalse);
    });

    test('a stop that is not a handover still delivers its tail', () async {
      // The peer leaving, a grace lapsing, a hangup -- none of them mean
      // another device recorded this stretch. Without the election gate a
      // higher-sorting sibling that merely joined earlier would silently drop
      // audio nobody else has.
      final (call, calls, _, capture) = await buildElection();
      calls.roster!.myJoin = (true, joinedAt);
      calls.roster!.joins = {
        '${calls.client.userID}:zzzzzzzzzz': (
          true,
          joinedAt.subtract(const Duration(seconds: 20)),
        ),
      };
      calls.roster!.attributes = {
        '${calls.client.userID}:zzzzzzzzzz': recording('7'),
      };
      calls.remotePresent = true;
      calls.devicesInCall = [calls.client.deviceID!, 'zzzzzzzzzz'];
      await call.start(roomStub(calls.client), video: false);
      expect(call.isRecording, isTrue, reason: 'it out-ranks the higher id');

      // They leave. This device is still the elected recorder; it simply has
      // nobody left to record a conversation with.
      calls.remotePresent = false;
      await calls.participantsBecome([calls.client.deviceID!, 'zzzzzzzzzz']);

      expect(call.isRecording, isFalse);
      expect(capture.discardRequests.last, isFalse);
    });

    test('two devices that both gave up keep their tails', () async {
      // The successor joined first and takes the recording on device id, but a
      // device that says it CANNOT record is certainly not one naming a run --
      // and whichever of two such devices the id hands the call to is recording
      // nothing. Dropping this tail destroys the only copy.
      final (call, calls, _, capture) = await buildElection();
      calls.roster!.myJoin = (true, joinedAt);
      calls.roster!.joins = {
        '${calls.client.userID}:AAAAAAAAAA': (true, aSecondEarlier),
      };
      calls.roster!.attributes = {
        '${calls.client.userID}:AAAAAAAAAA': {
          CallRoster.canCaptureAttribute: 'no',
        },
      };
      calls.remotePresent = true;
      calls.devicesInCall = [calls.client.deviceID!, 'AAAAAAAAAA'];
      await call.start(roomStub(calls.client), video: false);
      expect(
        call.isRecording,
        isTrue,
        reason: 'able out-ranks a lower id that says it cannot',
      );

      capture.loseTapForGood();
      await pumpEventQueue();
      await call.tickReelectionForTest();

      expect(call.isRecording, isFalse, reason: 'the lower id has it now');
      expect(capture.discardRequests.last, isFalse);
    });

    test('a handover forced by capability keeps our tail', () async {
      // This device loses its tap and a sibling that has been idle all call
      // takes over. Whatever its join time says, it was not recording while the
      // learner was speaking here, and it has never said it was.
      final (call, calls, _, capture) = await buildElection();
      calls.roster!.myJoin = (true, joinedAt);
      calls.roster!.joins = {
        '${calls.client.userID}:zzzzzzzzzz': (
          true,
          joinedAt.subtract(const Duration(seconds: 20)),
        ),
      };
      calls.roster!.attributes = {'${calls.client.userID}:zzzzzzzzzz': idle()};
      calls.remotePresent = true;
      calls.devicesInCall = [calls.client.deviceID!, 'zzzzzzzzzz'];
      await call.start(roomStub(calls.client), video: false);
      expect(call.isRecording, isTrue);

      capture.loseTapForGood();
      await pumpEventQueue();
      await call.tickReelectionForTest();

      expect(call.isRecording, isFalse);
      expect(capture.discardRequests.last, isFalse);
    });
  });

  group('what the roster is told about the token', () {
    // The roster is built from the media, which only dials with the token; the
    // token itself is the call's. Without carrying it across, a write the SFU
    // REFUSED and an SFU that stopped answering arrive at the roster's report
    // as the same thrown error — and only one of them is a deployment we have
    // to change. That indistinguishability is why the refusal read as an
    // ordinary flake for the life of the feature.
    test('carries a grant that cannot publish attributes', () async {
      final (call, calls, media, _) = await build();
      calls.grant = CallToken(
        url: 'ws://sfu',
        jwt: jwtWith({
          'video': {'roomJoin': true, 'canPublish': true},
        }),
      );

      await call.start(roomStub(calls.client), video: false);

      expect(media.rosterGrant, MetadataGrant.absent);
    });

    test('and one that can', () async {
      final (call, calls, media, _) = await build();
      calls.grant = CallToken(
        url: 'ws://sfu',
        jwt: jwtWith({
          'video': {'roomJoin': true, 'canUpdateOwnMetadata': true},
        }),
      );

      await call.start(roomStub(calls.client), video: false);

      expect(media.rosterGrant, MetadataGrant.granted);
    });
  });

  group('telling the other devices what this one is doing', () {
    final joinedAt = DateTime.utc(2026, 8, 29, 12, 0, 30);

    test('an idle device says so rather than staying silent', () async {
      // Silence means nothing to a reader, so a device that is not recording
      // has to SAY it. Without this a sibling cannot tell an idle device from
      // one it has not heard from, and the two want opposite answers.
      final (call, calls, _, _) = await buildElection(hasTrack: false);
      calls.roster!.myJoin = (true, joinedAt);
      calls.remotePresent = true;
      calls.devicesInCall = [calls.client.deviceID!];
      await call.start(roomStub(calls.client), video: false);
      await pumpEventQueue();

      expect(call.isRecording, isFalse);
      expect(calls.roster!.announcedCapturing, contains(null));
      expect(calls.roster!.announcedCapturing, isNot(contains(isNotNull)));
    });

    test('a recording device names its run', () async {
      final (call, calls, _, _) = await buildElection();
      calls.roster!.myJoin = (true, joinedAt);
      calls.remotePresent = true;
      calls.devicesInCall = [calls.client.deviceID!];
      await call.start(roomStub(calls.client), video: false);
      await pumpEventQueue();

      expect(call.isRecording, isTrue);
      expect(calls.roster!.announcedCapturing.last, isNotNull);
    });

    test('the retraction goes out on the DECISION, not on the stop', () async {
      // Every reading a sibling takes is of a snapshot published some
      // unknowable time earlier, so a "no" that waits for the audio to stop is
      // already too late: the sibling can still be reading the run while this
      // device's tail is being flushed, and destroy its own copy on it.
      //
      // THE ELECTION HERE SETTLES TWO FACTS AT ONCE, which is the case that
      // caught it out. This device loses its tap and is displaced in the same
      // pass, so the capability write and the retraction are decided together.
      // Composed one at a time, the retraction goes out behind a whole signal
      // round trip -- and lands after the audio it describes has stopped.
      final (call, calls, _, capture) = await buildElection();
      calls.roster!.myJoin = (true, joinedAt);
      calls.roster!.joins = {
        '${calls.client.userID}:zzzzzzzzzz': (
          true,
          joinedAt.subtract(const Duration(seconds: 20)),
        ),
      };
      calls.remotePresent = true;
      calls.devicesInCall = [calls.client.deviceID!, 'zzzzzzzzzz'];
      await call.start(roomStub(calls.client), video: false);
      await pumpEventQueue();
      expect(call.isRecording, isTrue);
      trace.steps.clear();
      calls.roster!.traceWrites = true;

      capture.tapWorks = false;
      calls.devicesInCall = ['AAAAAAAAAA', calls.client.deviceID!];
      await pumpEventQueue();

      expect(
        trace.steps.indexOf('publish(not recording)'),
        allOf(
          greaterThanOrEqualTo(0),
          lessThan(trace.steps.indexOf('capture.stop')),
        ),
        reason: 'the siblings hear it before the audio stops, not after',
      );
    });

    test('the audio waits for a retraction stuck behind another write', () async {
      // THE CASE A HEAD START DOES NOT COVER. The announcer serialises, so when
      // an earlier election's capability write is still in flight the
      // retraction is only STORED -- no write starts -- and the reconcile can
      // stop the audio before the "no" ever reaches the wire. In that window a
      // sibling reads a run this device no longer holds and destroys its own
      // tail for it.
      final (call, calls, _, capture) = await buildElection();
      calls.roster!.myJoin = (true, joinedAt);
      calls.roster!.joins = {
        '${calls.client.userID}:zzzzzzzzzz': (
          true,
          joinedAt.subtract(const Duration(seconds: 20)),
        ),
      };
      calls.remotePresent = true;
      calls.devicesInCall = [calls.client.deviceID!, 'zzzzzzzzzz'];
      await call.start(roomStub(calls.client), video: false);
      await pumpEventQueue();
      expect(call.isRecording, isTrue);
      trace.steps.clear();
      calls.roster!.traceWrites = true;

      // An earlier turn's capability write goes out and stays in flight.
      final held = Completer<void>();
      calls.roster!.holdAnnounce = held;
      capture.tapWorks = false;
      await call.tickReelectionForTest();
      calls.roster!.holdAnnounce = null;

      // Now, in a later turn, this device is displaced and must stop.
      calls.devicesInCall = [
        'AAAAAAAAAA',
        calls.client.deviceID!,
        'zzzzzzzzzz',
      ];
      await pumpEventQueue();

      expect(
        trace.steps,
        isNot(contains('capture.stop')),
        reason: 'the siblings have not been told yet',
      );

      held.complete();
      await pumpEventQueue();

      expect(
        trace.steps.indexOf('publish(not recording)'),
        allOf(
          greaterThanOrEqualTo(0),
          lessThan(trace.steps.indexOf('capture.stop')),
        ),
        reason: 'and the audio stopped only once they had been',
      );
    });

    test(
      'a stop parked on its retraction obeys the election that reversed it',
      () async {
        // The wait for the retraction is a signal round trip, and elections are
        // synchronous listeners on the roster -- they are not serialised behind
        // the handover chain the way reconciles are. So one can run start to
        // finish while the reconcile is parked, put this device back in charge,
        // and stop-anyway would stop a recorder the latest election wants
        // running. This is the invariant this test owns.
        //
        // Adapted for two-devices-one-call (doc "The learner's choice"): a
        // sibling in the call now HOLDS this device -- the recorder is muted
        // while the sibling is present -- so the sequence runs alone -> sibling
        // appears (which both displaces the recorder AND holds it) -> sibling
        // leaves (which both reinstates and RESOLVES ownership, making this
        // device the survivor). Run CONTINUITY across the sibling's presence is
        // deliberately gone (the hold muted this device meanwhile); the
        // preserved invariant is that the parked reconcile obeyed the reversal
        // and left the survivor RECORDING.
        final (call, calls, _, capture) = await buildElection();
        calls.roster!.myJoin = (true, joinedAt);
        calls.remotePresent = true;
        // Alone: recording, and not held.
        calls.devicesInCall = [calls.client.deviceID!];
        await call.start(roomStub(calls.client), video: false);
        await pumpEventQueue();
        expect(call.isRecording, isTrue);
        expect(capture.captureRun, isNotNull, reason: 'recording, not held');
        trace.steps.clear();

        // A lower-id sibling appears: the election displaces this device (its
        // reconcile parks on a retraction that cannot land yet) and ownership
        // holds it.
        final held = Completer<void>();
        calls.roster!.holdAnnounce = held;
        calls.devicesInCall = ['AAAAAAAAAA', calls.client.deviceID!];
        await pumpEventQueue();
        expect(
          trace.steps,
          isNot(contains('capture.stop')),
          reason: 'the premise: it is waiting on the retraction',
        );

        // And put straight back in charge while it waits: the sibling leaves,
        // which both reinstates this device and resolves ownership.
        calls.roster!.holdAnnounce = null;
        calls.devicesInCall = [calls.client.deviceID!];
        held.complete();
        await pumpEventQueue();

        expect(
          trace.steps,
          isNot(contains('capture.stop')),
          reason: 'the decision it was carrying out had been reversed',
        );
        expect(call.isRecording, isTrue);
        expect(
          capture.captureRun,
          isNotNull,
          reason:
              'the survivor records; the parked reconcile left it recordable',
        );
      },
    );

    test('a device alone does not hold its stop open for nobody', () async {
      // The wait is for the benefit of a sibling that could act on the stale
      // claim. With no sibling in the call there is nobody to mislead, and
      // holding the microphone open for a signal round trip would keep
      // recording audio after this device was told to stop -- which is the very
      // thing the stop was ordered for.
      final (call, calls, _, capture) = await buildElection();
      calls.roster!.myJoin = (true, joinedAt);
      calls.remotePresent = true;
      calls.devicesInCall = [calls.client.deviceID!];
      await call.start(roomStub(calls.client), video: false);
      await pumpEventQueue();
      expect(call.isRecording, isTrue);
      trace.steps.clear();

      // Nothing this device announces can land from here on.
      calls.roster!.holdAnnounce = Completer<void>();
      calls.remotePresent = false;
      await calls.participantsBecome([calls.client.deviceID!]);

      expect(trace.steps, contains('capture.stop'));
      expect(call.isRecording, isFalse);
      calls.roster!.holdAnnounce!.complete();
    });

    test('a mute retracts the run at once', () async {
      // A mute is a gap in what this device holds. A sibling still reading the
      // run through it would drop its own tail believing this device had the
      // words spoken during the mute.
      final (call, calls, _, _) = await buildElection();
      calls.roster!.myJoin = (true, joinedAt);
      calls.remotePresent = true;
      calls.devicesInCall = [calls.client.deviceID!];
      await call.start(roomStub(calls.client), video: false);
      await pumpEventQueue();
      expect(calls.roster!.announcedCapturing.last, isNotNull);

      call.setMuted(true);
      await pumpEventQueue();

      expect(calls.roster!.announcedCapturing.last, isNull);
    });
  });
}
