// ActiveCall: stage and outcome, hangups landing mid-step, both people
// calling at once, and taps that die.
// Fakes and setup: active_call_fixture.dart.

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/routes/chat/calls/active_call.dart';
import 'package:fluffychat/routes/chat/calls/call_service.dart';
import 'active_call_fixture.dart';

void main() {
  setUpActiveCallTests();

  test('notifies listeners as the stage changes', () async {
    final (call, calls, _, _) = await buildElection();
    var notifications = 0;
    call.addListener(() => notifications++);
    await call.start(roomStub(calls.client), video: false);
    await call.hangUp();
    expect(
      notifications,
      3,
      reason:
          'connected, then the outcome the moment ending begins, then '
          'ended once teardown finishes',
    );
  });
  group('the outcome', () {
    test('is decided and notified the INSTANT ending begins, not after '
        'teardown', () async {
      // The receiver's screen closes off this. The stage only reaches ended
      // after the whole unwind — a held flush here stands in for the seconds
      // of tap detach and upload settling — and waiting for it is exactly the
      // 5-10s dead screen the user reported.
      final (call, calls, _, capture) = await build();
      calls.remotePresent = true;
      await call.start(roomStub(calls.client), video: false);

      CallOutcome? seenOutcome;
      call.addListener(() => seenOutcome ??= call.outcome);

      final teardown = Completer<void>();
      capture.holdStop = teardown;
      final hangingUp = call.hangUp();
      expect(
        seenOutcome,
        CallOutcome.ended,
        reason: 'the outcome must be known before teardown even starts',
      );
      expect(
        call.stage,
        isNot(CallStage.ended),
        reason:
            'stage lags — that '
            'is the point of the outcome',
      );

      teardown.complete();
      await hangingUp;
      expect(call.stage, CallStage.ended);
    });

    test('is failed when the account is already in a call', () async {
      // The refusal must be a FAILED outcome, not a stage alone: the session
      // and the start guard both key off the outcome, and without it this sat
      // as a live-looking call that blocked every later start.
      final (call, calls, _, _) = await build();
      calls.joinError = const AlreadyInACall();
      await call.start(roomStub(calls.client), video: false);
      expect(call.outcome, CallOutcome.failed);
    });

    test('is declined when the peer turned the call down', () async {
      final (call, calls, _, _) = await build();
      await call.start(roomStub(calls.client), video: false);
      await calls.peerDeclines();
      // A decline waits a beat for an answer on the peer's other device;
      // nobody answers here, so it stands.
      await call.declineTimeoutForTest();
      expect(call.outcome, CallOutcome.declined);
    });

    test(
      'is failed, with the error, before the failure teardown runs',
      () async {
        final (call, calls, _, _) = await build();
        calls.remotePresent = true;
        calls.announceError = StateError('state event rejected');

        CallOutcome? seen;
        Object? seenError;
        call.addListener(() {
          if (seen == null && call.outcome != null) {
            seen = call.outcome;
            seenError = call.error;
          }
        });
        await call.start(roomStub(calls.client), video: false);
        expect(seen, CallOutcome.failed);
        expect(
          seenError,
          isStateError,
          reason: 'the screen shows WHAT failed the moment it fails',
        );
      },
    );
  });

  group('a hangup landing while the call is still coming up', () {
    test('does not report the call connected after it was torn down', () async {
      // start() checks for a hangup after every await for a reason: without the
      // check after ringing, teardown runs, then start() resumes and moves the
      // stage to connected. The screen then shows a live call that no longer
      // exists, and the microphone is already released.
      final (call, calls, _, _) = await build();
      final held = Completer<void>();
      calls.holdRing = held;

      final starting = call.start(roomStub(calls.client), video: false);
      await pumpEventQueue();

      await call.hangUp();
      held.complete();
      await starting;

      expect(call.stage, isNot(CallStage.connecting));
      expect(
        call.stage,
        anyOf(CallStage.ended, CallStage.declined),
        reason: 'a torn-down call must not come back as connected',
      );
    });

    test('leaves nothing subscribed for a decline', () async {
      // Teardown cancels the decline subscription, then start() resumed and
      // made a NEW one — after the only thing that could cancel it had already
      // run. It then outlived the call for the lifetime of the client.
      final (call, calls, _, _) = await build();
      final held = Completer<void>();
      calls.holdRing = held;

      final starting = call.start(roomStub(calls.client), video: false);
      await pumpEventQueue();
      await call.hangUp();
      held.complete();
      await starting;
      await pumpEventQueue();

      expect(
        calls.watchingForDeclines,
        isFalse,
        reason: 'an abandoned call must leave nothing subscribed',
      );
    });

    test('a decline that beats the ring home is not lost', () async {
      // The subscription is older than the id it matches, so a decline can
      // arrive while our own send is still returning. Dropping it left the
      // caller ringing at someone who had already turned them down.
      final (call, calls, _, _) = await build();
      final held = Completer<void>();
      calls.holdRing = held;

      final starting = call.start(roomStub(calls.client), video: false);
      await pumpEventQueue();
      // Turned down before ring() has even returned.
      await calls.peerDeclines();
      held.complete();
      await starting;
      await call.settled;
      await call.declineTimeoutForTest();

      expect(call.wasDeclined, isTrue);
      expect(call.stage, CallStage.declined);
    });

    test('still remembers that the other side was rung', () async {
      // Their phone rang. A hangup a moment later must still leave a record —
      // otherwise a call someone saw and missed leaves no trace at all.
      final (call, calls, _, _) = await build();
      final held = Completer<void>();
      calls.holdRing = held;

      final starting = call.start(roomStub(calls.client), video: false);
      await pumpEventQueue();
      final hangingUp = call.hangUp();
      held.complete();
      await starting;
      await hangingUp;

      expect(call.notificationEventId, isNotNull);
    });

    test('a call joined with no ring can still be credited', () async {
      // Neither rang nor was rung — a device joining a call already under way.
      // Its membership is the only event in the room it can anchor to, and
      // without it every word its learner spoke went uncredited.
      final (call, calls, _, _) = await build();
      calls.remotePresent = true;
      await call.start(roomStub(calls.client), video: false);

      expect(call.placedCall, isFalse);
      expect(call.notificationEventId, isNull);
      expect(call.membershipEventId, isNotNull);
    });
  });
  group('a hangup during the LAST step of coming up', () {
    test('abandons rather than reporting the call connected', () async {
      // The final step is the one a missing guard actually shows up in: every
      // earlier step is masked by the NEXT step's check, so only here can an
      // unguarded await let a torn-down call report itself connected.
      final (call, calls, _, capture) = await buildElection();
      final ringGate = Completer<void>();
      final stopGate = Completer<void>();
      calls.holdRing = ringGate;
      capture.holdStop = stopGate;

      final starting = call.start(roomStub(calls.client), video: false);
      await pumpEventQueue();

      // The peer ANSWERS while our ring is still sending — recording starts
      // (nothing records until somebody is on the call), and then a sibling
      // that outranks us appears, so the election queues a held handover that
      // the final step will wait on. Without the peer the displacement stops
      // nothing and the race this test exists to arrange is not arranged (it
      // passed vacuously for a while exactly that way).
      calls.remotePresent = true;
      await pumpEventQueue();
      calls.devicesInCall = ['AAAAAAAAAA', calls.client.deviceID!];
      await pumpEventQueue();
      ringGate.complete();
      await pumpEventQueue();

      // Every stage this call ever reports. Asserting only the final one cannot
      // see the defect: the hangup's own transition to ended lands afterwards
      // and overwrites it, so a call that briefly announced itself connected
      // looks identical to one that never did.
      final seen = <CallStage>[];
      call.addListener(() => seen.add(call.stage));

      // Now the hangup lands, with only the final await left to catch it.
      final hangingUp = call.hangUp();
      stopGate.complete();
      await starting;
      await hangingUp;

      expect(
        seen,
        isNot(contains(CallStage.connected)),
        reason:
            'a torn-down call must never report itself connected, even once',
      );
      expect(call.stage, CallStage.ended);
    });
  });

  group('a hangup during any step of coming up', () {
    // Coming up is a sequence of network round-trips and a hangup can land
    // inside any of them. Every step must abandon the call, and this covers
    // them ALL rather than the one a review happened to name — a step added
    // later that forgets the guard fails here.
    for (final step in const ['join', 'connect', 'announce', 'ring']) {
      test('a hangup during $step abandons the call', () async {
        final (call, calls, media, _) = await build();
        final gate = Completer<void>();
        switch (step) {
          case 'join':
            calls.holdJoin = gate;
          case 'connect':
            media.beforeConnect = gate.future;
          case 'announce':
            calls.holdAnnounce = gate;
          case 'ring':
            calls.holdRing = gate;
        }

        final starting = call.start(roomStub(calls.client), video: false);
        await pumpEventQueue();
        final hangingUp = call.hangUp();
        gate.complete();
        await starting;
        await hangingUp;

        expect(
          call.stage,
          CallStage.ended,
          reason: 'a hangup during $step must abandon, not connect or fail',
        );
      });
    }
  });
  group('when both people call at the same moment', () {
    test('a caller alone does not think the peer also called', () async {
      final (call, calls, _, _) = await build();
      await call.start(roomStub(calls.client), video: false);
      expect(call.placedCall, isTrue);
      expect(call.peerAlsoPlaced, isFalse);
    });

    test('the peer ringing us while we ring them is noticed', () async {
      // Both then believe they placed the call, so both would write it to the
      // room. Noticing it is what lets exactly one of them do so — and noticing
      // it from their ring rather than from an ordering keeps a call nobody
      // answered written, since only the caller runs that teardown.
      final (call, calls, _, _) = await build();
      final ringGate = Completer<void>();
      calls.holdRing = ringGate;

      final starting = call.start(roomStub(calls.client), video: false);
      await pumpEventQueue();
      await calls.peerAlsoCalls();
      ringGate.complete();
      await starting;

      expect(call.placedCall, isTrue);
      expect(call.peerAlsoPlaced, isTrue);
    });

    // The failure a skew allowance cannot fix: glare used to compare OUR local
    // start against a timestamp from THEIR device (or from the server), so a
    // device two minutes out fell outside a three-second window. One side saw
    // the glare and the other did not, they both wrote the call, and the
    // conversation carried two cards for one call. Nothing here reads their
    // clock at all now.
    // Their ring is a timeline event and their membership is room state; the
    // two arrive independently, and the ring routinely wins. Requiring the
    // state to be there ALREADY meant a ring that beat it was dropped and
    // never revisited: neither side saw the glare, both wrote the call, and
    // the conversation carried it twice.
    test('a ring that beats their membership state is still glare', () async {
      final (call, calls, _, _) = await build();
      await call.start(roomStub(calls.client), video: false);
      calls.remotePresent = true;
      await pumpEventQueue();
      // Nothing of theirs has synced yet: neither presence nor absence.
      calls.callerPresenceOverride = PeerPresence.unknown;

      await calls.peerAlsoCalls();
      expect(
        call.peerAlsoPlaced,
        isTrue,
        reason: 'silence from room state is not proof they are not calling',
      );
    });

    test('a caller whose clock is hours out is still glare', () async {
      final (call, calls, _, _) = await build();
      await call.start(roomStub(calls.client), video: false);
      calls.remotePresent = true;
      await pumpEventQueue();

      await calls.peerAlsoCalls(age: const Duration(hours: -2));
      expect(
        call.peerAlsoPlaced,
        isTrue,
        reason: 'their ring reached us as we began; their clock is not ours',
      );
    });

    test('a ring placed later is a new call of theirs, not this one', () async {
      // A ring sent well after this call began belongs to a call they placed
      // while we were already in one. Counted, this side believes the other
      // also placed THIS call; the write is then settled by comparing ids, and
      // the side that actually placed it can stand aside — so nobody writes it
      // and the call is missing from the conversation.
      final (call, calls, _, _) = await build();
      await call.start(roomStub(calls.client), video: false);
      calls.remotePresent = true;
      await pumpEventQueue();
      expect(call.hadPeer, isTrue);

      // Their ring REACHES us thirty seconds after we began, which is how a
      // call they placed while we were already in one actually arrives.
      // (Backdating our start is the same thing measured from the other end,
      // and does not need the test to wait thirty seconds.)
      call.backdateStartForTest(const Duration(seconds: 30));
      await calls.peerAlsoCalls();
      expect(call.peerAlsoPlaced, isFalse);
    });

    test('names who else was calling, for deciding who writes', () async {
      // The room cannot always say who the other person is — a direct chat
      // whose peer has not resolved — and both sides then defaulted to writing,
      // putting two cards in the conversation for one call. Their ring is proof
      // of who it was, and it is only ever needed when that ring exists.
      final (call, calls, _, _) = await build();
      await call.start(roomStub(calls.client), video: false);
      await calls.peerAlsoCalls();

      expect(call.peerAlsoPlaced, isTrue);
      expect(call.peerRingSenderId, '@peer:server');
    });

    test('an answerer does not mistake the caller ring for glare', () async {
      // Answering shows a banner from the caller's own ring, and a quick answer
      // lands inside the glare window of it. That ring is not evidence the peer
      // ALSO placed a call — this side placed nothing — so it must not set the
      // flag the who-writes decision reads. Glare is only ever between two
      // callers, and an answerer is not one.
      final (call, calls, _, _) = await build();
      calls.remotePresent = true; // the caller is already on the call
      await call.start(roomStub(calls.client), video: false, answering: true);
      await calls.peerAlsoCalls(); // the caller's own ring, landing now

      expect(call.placedCall, isFalse);
      expect(
        call.peerAlsoPlaced,
        isFalse,
        reason: 'an answered call has no glare to detect',
      );
    });

    test('is noticed even when they get here before their ring', () async {
      // Each side joins the SFU before it rings, so in a genuine simultaneous
      // call their presence routinely reaches us BEFORE their ring does.
      // Standing the ring down because they were already here left both sides
      // believing they alone had placed the call, so both wrote it and the
      // conversation carried two cards for one call.
      final (call, calls, _, _) = await build();
      await call.start(roomStub(calls.client), video: false);
      calls.remotePresent = true;
      await pumpEventQueue();
      expect(call.hadPeer, isTrue, reason: 'they are here first');

      await calls.peerAlsoCalls();
      expect(call.peerAlsoPlaced, isTrue);
    });

    test('a ring from a call of theirs that ended is not glare', () async {
      // A ring stays valid for up to a minute and a half. One from a call that
      // already ended — they rang, nobody answered, they hung up — is still
      // unexpired when we call them back moments later. Counted, this side
      // stands aside from writing a call the other side is not writing either,
      // and it is missing from the conversation.
      final (call, calls, _, _) = await build();
      await call.start(roomStub(calls.client), video: false);
      // Sent twenty seconds ago and still well inside its lifetime -- but
      // they hung up, so the device that rang holds no call any more. That,
      // not the timestamp, is what tells the two apart: an old ring and a
      // fresh one arrive the same way.
      calls.callerHoldsMembership = false;
      await calls.peerAlsoCalls(age: const Duration(seconds: 20));
      expect(call.peerAlsoPlaced, isFalse);
    });

    // pangeachat/.github#410: the same abandoned ring, on a device that has
    // never synced their membership at all. The reading is then neither live
    // nor gone, and the ring used to be settled as glare on the spot -- so a
    // call BACK named them as its caller and left its card to the survivor
    // path. Silence is not evidence either way: the ring stays undecided
    // until their membership arrives, and is settled by what arrives.
    group('a ring whose membership this device has not seen yet', () {
      test('is not glare once their retraction arrives', () async {
        final (call, calls, _, _) = await build();
        await call.start(roomStub(calls.client), video: false);
        calls.callerPresenceOverride = PeerPresence.unknown;
        await calls.peerAlsoCalls(age: const Duration(seconds: 20));

        // Undecided, and until something decides it the answer stays the one
        // that cannot write the call twice.
        expect(call.peerAlsoPlaced, isTrue);
        expect(call.peerRingSenderId, '@peer:server');
        expect(calls.watchingCallerState, isTrue);

        // They gave up: the device that rang retracts, after the ring.
        await calls.callerStateBatch([
          calls.peerMember(r'$left', holding: false),
        ], collapsed: PeerPresence.gone);
        expect(
          call.peerAlsoPlaced,
          isFalse,
          reason: 'their membership says the ring belongs to a call that ended',
        );
        expect(call.peerRingSenderId, isNull);
        expect(call.peerRingMembershipId, isNull);
        expect(calls.watchingCallerState, isFalse);

        // They then ANSWER our call back. Nothing is listening, and nothing
        // re-reads the settled ring.
        await calls.callerStateBatch([
          calls.peerMember(r'$answer', holding: true),
        ], collapsed: PeerPresence.gone);
        expect(call.peerAlsoPlaced, isFalse);
      });

      test('is not glare when the first thing to arrive is their answer to '
          'our call back', () async {
        // A fresh membership written after the ring, not the one it names.
        final (call, calls, _, _) = await build();
        await call.start(roomStub(calls.client), video: false);
        calls.callerPresenceOverride = PeerPresence.unknown;
        await calls.peerAlsoCalls(age: const Duration(seconds: 20));
        expect(call.peerAlsoPlaced, isTrue);

        await calls.callerStateBatch([
          calls.peerMember(r'$answer', holding: true),
        ], collapsed: PeerPresence.gone);
        expect(call.peerAlsoPlaced, isFalse);
      });

      test('is glare once the membership it names arrives, and stays glare '
          'after they hang up', () async {
        // Genuine simultaneous calling, where each side routinely has not
        // synced the other's membership when the ring lands. Settling this as
        // "not glare" would have both sides write the call.
        final (call, calls, _, _) = await build();
        await call.start(roomStub(calls.client), video: false);
        calls.callerPresenceOverride = PeerPresence.unknown;
        await calls.peerAlsoCalls();
        expect(call.peerAlsoPlaced, isTrue);

        await calls.callerStateBatch([
          calls.peerMember(r'$theirmembership', holding: true),
        ], collapsed: PeerPresence.live);
        expect(call.peerAlsoPlaced, isTrue);
        expect(call.peerRingSenderId, '@peer:server');
        expect(call.peerRingMembershipId, '\$theirmembership');
        expect(calls.watchingCallerState, isFalse);

        // Their retraction at the end of the call is the end of THIS call,
        // not evidence about the ring, and must not undo the decision.
        await calls.callerStateBatch([
          calls.peerMember(r'$left', holding: false),
        ], collapsed: PeerPresence.gone);
        expect(call.peerAlsoPlaced, isTrue);
        expect(call.peerRingSenderId, '@peer:server');
      });

      test('is glare when the membership it names and their retraction land '
          'in ONE sync', () async {
        // Room state keeps only the newest event per key, so re-reading it
        // after this sync finds only the retraction -- and a genuine
        // simultaneous call read back that way looks like a call that had
        // already ended, so both sides write it. The membership was live
        // when it arrived, and it arrived first.
        final (call, calls, _, _) = await build();
        await call.start(roomStub(calls.client), video: false);
        calls.callerPresenceOverride = PeerPresence.unknown;
        await calls.peerAlsoCalls();
        expect(call.peerAlsoPlaced, isTrue);

        await calls.callerStateBatch([
          calls.peerMember(r'$theirmembership', holding: true),
          calls.peerMember(r'$left', holding: false),
        ], collapsed: PeerPresence.gone);
        expect(
          call.peerAlsoPlaced,
          isTrue,
          reason: 'the membership the ring names was live as it arrived',
        );
        expect(call.peerRingSenderId, '@peer:server');
        expect(call.peerRingMembershipId, '\$theirmembership');
        expect(calls.watchingCallerState, isFalse);
      });

      test('stays undecided while what arrives says nothing about the '
          'call that rang', () async {
        // A membership left from an earlier call, written before the ring:
        // it predates the membership the ring was sent for.
        final (call, calls, _, _) = await build();
        await call.start(roomStub(calls.client), video: false);
        calls.callerPresenceOverride = PeerPresence.unknown;
        await calls.peerAlsoCalls();

        await calls.callerStateBatch([
          calls.peerMember(
            r'$old',
            holding: false,
            at: DateTime.now().subtract(const Duration(minutes: 5)),
          ),
        ], collapsed: PeerPresence.unknown);
        expect(call.peerAlsoPlaced, isTrue);
        expect(call.peerRingSenderId, '@peer:server');
        expect(call.peerRingMembershipId, '\$theirmembership');
        expect(calls.watchingCallerState, isTrue);

        // Hanging up stops the wait and keeps the answer the card is
        // written on; nothing is left listening.
        await call.hangUp();
        expect(calls.watchingCallerState, isFalse);
        expect(call.peerAlsoPlaced, isTrue);
      });
    });

    test('an old call of theirs is not somebody calling now', () async {
      // Sync replays events. Counting a stale one would make this side stand
      // aside from writing the call, while the other side — not in a call at
      // all — never writes it either, and the call would vanish.
      final (call, calls, _, _) = await build();
      final ringGate = Completer<void>();
      calls.holdRing = ringGate;

      final starting = call.start(roomStub(calls.client), video: false);
      await pumpEventQueue();
      await calls.peerAlsoCalls(age: const Duration(hours: 1));
      ringGate.complete();
      await starting;

      expect(call.peerAlsoPlaced, isFalse);
    });
  });
  group('when both people call at the same moment', () {
    test('a caller alone does not think the peer also called', () async {
      final (call, calls, _, _) = await build();
      await call.start(roomStub(calls.client), video: false);
      expect(call.placedCall, isTrue);
      expect(call.peerAlsoPlaced, isFalse);
    });

    test('the peer ringing us while we ring them is noticed', () async {
      // Both then believe they placed the call, so both would write it to the
      // room. Noticing it is what lets exactly one of them do so — and noticing
      // it from their ring rather than from an ordering keeps a call nobody
      // answered written, since only the caller runs that teardown.
      final (call, calls, _, _) = await build();
      final ringGate = Completer<void>();
      calls.holdRing = ringGate;

      final starting = call.start(roomStub(calls.client), video: false);
      await pumpEventQueue();
      await calls.peerAlsoCalls();
      ringGate.complete();
      await starting;

      expect(call.placedCall, isTrue);
      expect(call.peerAlsoPlaced, isTrue);
    });
  });
  group('a device where no tap could be attached', () {
    test('is tried again by the next election', () async {
      // Starting succeeds and records nothing — no point to read from, or the
      // platform side not up yet. Treating that as recording would stop every
      // later election from trying, and the call would go uncredited for a
      // failure that may have been momentary.
      final (call, calls, _, capture) = await build();
      capture.attachesNothing = true;
      await call.start(roomStub(calls.client), video: false);

      final first = trace.steps.where((s) => s == 'capture.start').length;
      capture.attachesNothing = false;
      // A real change to who is in the call, so an election actually runs.
      calls.remotePresent = true;
      await pumpEventQueue();

      expect(
        trace.steps.where((s) => s == 'capture.start').length,
        greaterThan(first),
        reason: 'a tap that did not attach must be attempted again',
      );
      expect(call.isRecording, isTrue);
    });
  });

  group('a recording whose tap dies mid-call', () {
    /// A call with somebody on it and this device recording. Nothing is
    /// captured while a call is still ringing, so the peer has to be here.
    Future<(ActiveCall, FakeCalls, FakeCapture)> recording() async {
      final (call, calls, _, capture) = await build();
      calls.remotePresent = true;
      calls.devicesInCall = [calls.client.deviceID!];
      await call.start(roomStub(calls.client), video: false);
      expect(call.isRecording, isTrue, reason: 'the premise of these tests');
      trace.steps.clear();
      return (call, calls, capture);
    }

    test('is re-attached at once when the recorder says so', () async {
      // A stop the recorder performed by itself leaves this side's record of
      // "I am recording" describing a recording that no longer exists, and
      // that record is what every later election short-circuits on. Detecting
      // the death and then swallowing it one layer up is the worse failure of
      // the two: the device goes on out-ranking its siblings for the rest of
      // the call while recording nothing.
      final (call, _, capture) = await recording();

      capture.loseTap();
      await pumpEventQueue();

      expect(
        trace.steps.where((s) => s == 'capture.start'),
        hasLength(1),
        reason: 'the death re-enters the election rather than ending recording',
      );
      expect(call.isRecording, isTrue);
    });

    test('is recovered by the presence clock even if nobody says so', () async {
      // The floor under the wiring above. An election that short-circuits on
      // its own cached answer can never notice a recording that stopped
      // without it; one that asks the recorder recovers the call on the next
      // tick however the capture was lost, including in ways nothing here is
      // wired to hear.
      final (call, _, capture) = await recording();

      capture.loseTapUnannounced();
      await call.tickReelectionForTest();

      expect(trace.steps.where((s) => s == 'capture.start'), hasLength(1));
      expect(call.isRecording, isTrue);
    });

    test('a repeated election over a live recording changes nothing', () async {
      // The counterweight. Asking the recorder rather than the cache must not
      // turn every election into a restart -- the check is only there to catch
      // a recording that has actually gone.
      final (call, _, _) = await recording();

      await call.tickReelectionForTest();
      await call.tickReelectionForTest();

      expect(
        trace.steps.where((s) => s.startsWith('capture.')),
        isEmpty,
        reason: 'a live recording is already what was wanted',
      );
    });

    test('the cleared record is what makes the restart stick', () async {
      // The restart above can rescue a record nobody cleared -- it reaches the
      // recorder either way, because the recorder answers that it is not
      // recording -- so it cannot show whether the record was cleared at all.
      // Here the recorder refuses to attach, and this side's own record is the
      // only thing left describing the call. Left saying "recording", it says
      // so for the rest of the call over a tap that is gone.
      final (call, _, capture) = await recording();
      capture.startError = StateError('the tap will not attach');

      capture.loseTap();
      await pumpEventQueue();

      expect(
        call.isRecording,
        isFalse,
        reason: 'a recording that ended is not still described as running',
      );
    });

    test('a device that is not the recorder is left alone', () async {
      // The other half of the truth-reading guard: the recorder is only ever
      // consulted about a recording that is WANTED. Nothing starts a recording
      // behind this method's back, so on a device that is deferring there is no
      // lie to catch -- and consulting it anyway turns every presence tick into
      // a stop against a recorder that is not recording, plus its log line,
      // every two seconds for the whole call.
      final (call, calls, _, capture) = await build();
      calls.remotePresent = true;
      calls.devicesInCall = ['AAAAAAAAAA', calls.client.deviceID!];
      await call.start(roomStub(calls.client), video: false);
      expect(call.isRecording, isFalse, reason: 'the premise of this test');
      capture.stopSettledDeliveries.clear();

      await call.tickReelectionForTest();
      await call.tickReelectionForTest();

      expect(
        capture.stopSettledDeliveries,
        isEmpty,
        reason: 'deferring is not something to keep telling the recorder',
      );
    });
  });
  group('a peer who leaves while the call is still coming up', () {
    test('is still remembered as having been there', () async {
      // Someone already here can go while the first handover settles. Reading
      // their presence afterwards had this call believe nobody ever answered —
      // no teardown when they left, and the conversation recorded as unanswered.
      final (call, calls, _, capture) = await build();
      calls.remotePresent = true;
      // Hold the first handover open, which is the window this is about.
      final handover = Completer<void>();
      capture.holdStart = handover;

      final starting = call.start(roomStub(calls.client), video: false);
      await pumpEventQueue();
      // They go while the first handover is still settling.
      calls.remotePresent = false;
      handover.complete();
      await starting;
      await call.settled;

      expect(
        call.hadPeer,
        isTrue,
        reason: 'they were here, so the call was answered',
      );
    });
  });

  group('when the microphone is released', () {
    test('before anything waits on uploads or transcription', () async {
      // Finishing waits for what has been recorded to be sent and transcribed,
      // which can take a minute. Holding the devices through that meant the
      // learner hung up and was still being heard.
      final (call, calls, _, _) = await build();
      await call.start(roomStub(calls.client), video: false);
      trace.steps.clear();
      await call.hangUp();

      expect(
        trace.steps.indexOf('media.dispose'),
        lessThan(trace.steps.indexOf('capture.finish')),
        reason: 'the microphone goes first; sending audio does not need one',
      );
    });
  });

  group('a hangup landing the instant a join returns', () {
    test('still gives the call back', () async {
      // The service holds the call from the moment joining returns. Giving up
      // without writing that down skipped the retract, and the service then
      // believed it was still in a call and refused every later one — the
      // learner could not call again at all.
      final (call, calls, _, _) = await build();
      final joinGate = Completer<void>();
      calls.holdJoin = joinGate;

      final starting = call.start(roomStub(calls.client), video: false);
      await pumpEventQueue();
      final hangingUp = call.hangUp();
      joinGate.complete();
      await starting;
      await hangingUp;

      expect(
        trace.steps,
        contains('retract'),
        reason: 'a call that was joined must always be given back',
      );
    });
  });

  group('the anchor a joining device credits its speech to', () {
    test('is read before the call is given up, not after', () async {
      // Retracting releases what identifies the call, and the membership can no
      // longer be matched to it afterwards — which is exactly the device that
      // needs it: one that joined a call already under way and so has no ring of
      // its own to point at.
      final (call, calls, _, _) = await build();
      calls.remotePresent = true;
      // The echo did not arrive in time, so announcing returned nothing — the
      // case the late read exists for.
      calls.membershipId = null;
      await call.start(roomStub(calls.client), video: false);
      await call.hangUp();

      expect(call.placedCall, isFalse);
      expect(call.notificationEventId, isNull);
      expect(
        call.membershipEventId,
        isNotNull,
        reason: 'without this the whole call goes uncredited',
      );
    });
  });

  group('a ring arriving before our media is up', () {
    test('still counts as the two of us calling at once', () async {
      // The window starts when our call does, not when our media happens to be
      // ready. Watching only from there let a simultaneous call through, and
      // both sides would write the call to the room.
      final (call, calls, media, _) = await build();
      final connecting = Completer<void>();
      media.beforeConnect = connecting.future;

      final starting = call.start(roomStub(calls.client), video: false);
      await pumpEventQueue();
      await calls.peerAlsoCalls();
      connecting.complete();
      await starting;

      expect(call.peerAlsoPlaced, isTrue);
    });
  });
  group('a decline replayed out of the room history', () {
    test('does not end a call that has only just started', () async {
      // Sync replays events. A decline from an earlier call arriving as this one
      // begins would end it on the spot, and the learner would watch their call
      // hang up by itself.
      final (call, calls, _, _) = await build();
      final ringGate = Completer<void>();
      calls.holdRing = ringGate;

      final starting = call.start(roomStub(calls.client), video: false);
      await pumpEventQueue();
      await calls.peerDeclinedLongAgo();
      ringGate.complete();
      await starting;
      await call.settled;

      expect(call.wasDeclined, isFalse);
      expect(call.stage, CallStage.connected);
    });
  });
}
