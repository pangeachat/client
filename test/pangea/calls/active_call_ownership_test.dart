// ActiveCall: two devices, one call -- ownership.
// Fakes and setup: active_call_fixture.dart.

import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/routes/chat/calls/active_call.dart';
import 'package:fluffychat/routes/chat/calls/call_roster.dart';
import 'active_call_fixture.dart';

void main() {
  setUpActiveCallTests();

  group('two devices, one call -- ownership', () {
    // Brings a call up alone, then puts one of this account's OTHER devices in
    // the SFU roster carrying [siblingAttrs].
    Future<(ActiveCall, FakeCalls, FakeCapture)> upWithSibling(
      String sibling, {
      Map<String, String> siblingAttrs = const {},
    }) async {
      final (call, calls, _, capture) = await build();
      calls.roster!.myJoin = (true, fakeJoinTime);
      calls.remotePresent = true;
      await call.start(roomStub(calls.client), video: false);
      await pumpEventQueue();
      final id = '${calls.client.userID}:$sibling';
      calls.roster!.attributes = {id: siblingAttrs};
      calls.devicesInCall = [calls.client.deviceID!, sibling];
      await pumpEventQueue();
      return (call, calls, capture);
    }

    bool published(FakeCalls calls, String value) => calls.roster!.publishedMaps
        .any((m) => m[CallRoster.chosenAttribute] == value);

    test('announces pangea_chosen: no unconditionally on joining', () async {
      final (call, calls, _, _) = await build();
      calls.roster!.myJoin = (true, fakeJoinTime);
      await call.start(roomStub(calls.client), video: false);
      await pumpEventQueue();
      expect(
        published(calls, 'no'),
        isTrue,
        reason: 'the standing no is what makes a sibling silence mean older',
      );
    });

    test('holds the media the instant a sibling is seen', () async {
      final (call, _, _) = await upWithSibling(
        'SIB',
        siblingAttrs: {CallRoster.chosenAttribute: 'no'},
      );
      expect(call.mediaHeld, isTrue, reason: 'mute on first sighting');
      expect(call.carriedOn, isFalse);
    });

    test('an ordinary single-device call never holds and carries on', () async {
      final (call, calls, _, _) = await build();
      calls.roster!.myJoin = (true, fakeJoinTime);
      calls.remotePresent = true;
      calls.devicesInCall = [calls.client.deviceID!];
      await call.start(roomStub(calls.client), video: false);
      await pumpEventQueue();
      expect(call.mediaHeld, isFalse);
      expect(call.carriedOn, isTrue);
    });

    test('a sibling claim ends this device as MOVED, not ended', () async {
      final (call, _, _) = await upWithSibling(
        'SIB',
        siblingAttrs: {CallRoster.chosenAttribute: 'yes'},
      );
      expect(
        call.outcome,
        CallOutcome.movedToOtherDevice,
        reason: 'positive evidence the call continues on the sibling',
      );
      expect(
        call.carriedOn,
        isFalse,
        reason: 'a device that did not carry on writes no half or analytics',
      );
    });

    test(
      'Use this device publishes the claim only through the reconcile',
      () async {
        final (call, calls, _) = await upWithSibling(
          'SIB',
          siblingAttrs: {CallRoster.chosenAttribute: 'no'},
        );
        expect(
          published(calls, 'yes'),
          isFalse,
          reason: 'no claim from a button',
        );
        call.chooseThisDevice();
        await pumpEventQueue();
        expect(
          published(calls, 'yes'),
          isTrue,
          reason: 'the reconcile is the one site that publishes a claim',
        );
      },
    );

    test('a leaving device keeps captureHeld asserted through teardown, so an '
        'in-flight open rolls back', () async {
      final (call, calls, media, _) = await build();
      calls.roster!.myJoin = (true, fakeJoinTime);
      calls.remotePresent = true;
      await call.start(roomStub(calls.client), video: false);
      await pumpEventQueue();
      final id = '${calls.client.userID}:SIB';
      // A participating sibling holds this device -> captureHeld true.
      calls.roster!.attributes = {
        id: {CallRoster.chosenAttribute: 'no'},
      };
      calls.devicesInCall = [calls.client.deviceID!, 'SIB'];
      await pumpEventQueue();
      expect(media.captureHeld, isTrue, reason: 'held by the sibling');
      // The sibling claims: this device is chosen against and LEAVES.
      calls.roster!.attributes = {
        id: {CallRoster.chosenAttribute: 'yes'},
      };
      calls.roster!.recompute();
      await pumpEventQueue();
      await pumpEventQueue();
      expect(call.outcome, CallOutcome.movedToOtherDevice);
      expect(
        media.captureHeld,
        isTrue,
        reason:
            'a leaving device holds the gate through teardown, so a mic or '
            'camera open in flight when the hold landed rolls back at its '
            'post-await re-check instead of republishing on its way out',
      );
    });

    test('the surviving device clears captureHeld on resume', () async {
      final (call, calls, media, _) = await build();
      calls.roster!.myJoin = (true, fakeJoinTime);
      calls.remotePresent = true;
      await call.start(roomStub(calls.client), video: false);
      await pumpEventQueue();
      calls.roster!.attributes = {
        '${calls.client.userID}:SIB': {CallRoster.chosenAttribute: 'no'},
      };
      calls.devicesInCall = [calls.client.deviceID!, 'SIB'];
      await pumpEventQueue();
      expect(media.captureHeld, isTrue, reason: 'held first');
      // The sibling leaves: this device is the survivor and resumes.
      calls.devicesInCall = [calls.client.deviceID!];
      await pumpEventQueue();
      expect(
        media.captureHeld,
        isFalse,
        reason: 'only the survivor clears the gate, on its resume',
      );
      // The survivor is still live -- end it so its presence timer is cancelled.
      await call.hangUp();
      await pumpEventQueue();
    });

    // client#9173: a HELD device is frozen out of the recorder election.
    test('a held device keeps the recording it had when a sibling that sorts '
        'lower arrives', () async {
      final (call, calls, _, _) = await build();
      calls.roster!.myJoin = (true, fakeJoinTime);
      calls.remotePresent = true;
      calls.devicesInCall = [calls.client.deviceID!];
      await call.start(roomStub(calls.client), video: false);
      await pumpEventQueue();
      expect(call.isRecording, isTrue);
      trace.steps.clear();

      calls.roster!.attributes = {
        '${calls.client.userID}:AAAAAAAAAA': {CallRoster.chosenAttribute: 'no'},
      };
      await calls.participantsBecome(['AAAAAAAAAA', calls.client.deviceID!]);

      expect(call.mediaHeld, isTrue);
      expect(
        call.isRecording,
        isTrue,
        reason: 'the stretch before the hold stays where it was captured',
      );
      expect(trace.steps, isNot(contains('capture.stop')));
      await call.hangUp();
      await pumpEventQueue();
    });

    test(
      'a device joining beside a sibling is held from its first reading, '
      'never records while held, and records once it is the one left',
      () async {
        final (call, calls, _, _) = await build();
        calls.roster!.myJoin = (true, fakeJoinTime);
        // The sibling sorts AFTER this device, so the election alone would have
        // started recording here at once.
        calls.roster!.attributes = {
          '${calls.client.userID}:zzzzzzzzzz': {
            CallRoster.chosenAttribute: 'no',
          },
        };
        calls.remotePresent = true;
        calls.devicesInCall = [calls.client.deviceID!, 'zzzzzzzzzz'];
        await call.start(roomStub(calls.client), video: false);
        await pumpEventQueue();

        expect(call.mediaHeld, isTrue);
        expect(call.isRecording, isFalse);
        expect(trace.steps, isNot(contains('capture.start')));

        await calls.participantsBecome([calls.client.deviceID!]);
        expect(call.mediaHeld, isFalse);
        expect(call.isRecording, isTrue, reason: 'it records on resume');
        await call.hangUp();
        await pumpEventQueue();
      },
    );

    group('a predecessor', () {
      const t0 = 1756468800000;

      /// An answered call with the other person on it, then -- [siblingAfter]
      /// past this device's own SFU join -- a sibling that claims the call.
      Future<ActiveCall> movedAfter(
        Duration siblingAfter, {
        bool siblingAtStart = false,
        Duration? ringLifetime,
      }) async {
        final (call, calls, media, _) = await build(
          answeredRingLifetime: ringLifetime,
        );
        media.anchorClocksTo((secondsMs: t0, ms: 0));
        calls.roster!.myJoin = (true, DateTime.fromMillisecondsSinceEpoch(t0));
        final sibling = '${calls.client.userID}:SIB';
        calls.roster!.joins = {
          sibling: (
            true,
            DateTime.fromMillisecondsSinceEpoch(t0).add(siblingAfter),
          ),
        };
        calls.roster!.attributes = {
          sibling: {CallRoster.chosenAttribute: 'no'},
        };
        calls.remotePresent = true;
        calls.devicesInCall = [
          calls.client.deviceID!,
          if (siblingAtStart) 'SIB',
        ];
        await call.start(roomStub(calls.client), video: false, answering: true);
        await pumpEventQueue();
        calls.devicesInCall = [calls.client.deviceID!, 'SIB'];
        await pumpEventQueue();
        calls.roster!.attributes = {
          sibling: {CallRoster.chosenAttribute: 'yes'},
        };
        calls.roster!.recompute();
        await pumpEventQueue();
        await pumpEventQueue();
        expect(call.outcome, CallOutcome.movedToOtherDevice);
        return call;
      }

      test(
        'is a device the call moved on from after the ring window',
        () async {
          final call = await movedAfter(const Duration(minutes: 3));
          expect(call.carriedOn, isFalse);
          expect(call.isPredecessor, isTrue);
          expect(call.continuingOnDeviceId, 'SIB');
        },
      );

      // client#9173: the window is the ring's OWN lifetime (30 s by default)
      // plus margins, not always the 90 s cap -- so a move a minute or two in
      // is a move, while two devices answering the same ring stay a race.
      test(
        'a move about seventy seconds in, after a 30 s ring, is a move',
        () async {
          final call = await movedAfter(
            const Duration(seconds: 70),
            ringLifetime: const Duration(seconds: 30),
          );
          expect(call.isPredecessor, isTrue);
        },
      );

      test(
        'a sibling that answered the same 30 s ring is still a race',
        () async {
          final call = await movedAfter(
            const Duration(seconds: 25),
            ringLifetime: const Duration(seconds: 30),
          );
          expect(call.isPredecessor, isFalse);
        },
      );

      test('with no known ring lifetime the cap still applies', () async {
        final call = await movedAfter(const Duration(seconds: 70));
        expect(call.isPredecessor, isFalse);
      });

      test('is NOT a device whose sibling joined inside the ring window: that '
          'is an answer race', () async {
        final call = await movedAfter(const Duration(seconds: 40));
        expect(call.isPredecessor, isFalse);
      });

      test(
        'is NOT a device that never talked before it saw the sibling',
        () async {
          final call = await movedAfter(
            const Duration(minutes: 3),
            siblingAtStart: true,
          );
          expect(call.isPredecessor, isFalse);
        },
      );
    });
  });
}
