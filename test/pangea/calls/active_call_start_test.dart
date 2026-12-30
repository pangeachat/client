// ActiveCall: bringing a call up, a call that fails, and hanging up.
// Fakes and setup: active_call_fixture.dart.

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart' as matrix show Room;
import 'package:matrix/matrix.dart' hide Room;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fluffychat/routes/chat/calls/active_call.dart';
import 'package:fluffychat/routes/chat/calls/call_breadcrumb.dart';
import 'package:fluffychat/routes/chat/calls/call_service.dart';
import 'active_call_fixture.dart';

void main() {
  setUpActiveCallTests();

  group('a call cannot outlive the room it is in', () {
    // Leaving the chat goes straight to the SDK and knows nothing about
    // calls: the media, the recording and Android's foreground service all
    // carried on afterwards, and the learner had to notice and hang up
    // separately.
    test('leaving the room ends the call', () async {
      final (call, calls, _, _) = await build();
      calls.remotePresent = true;
      final room = matrix.Room(
        id: '!r:server',
        client: calls.client,
        membership: Membership.join,
      );
      await call.start(room, video: false);
      expect(call.stage, CallStage.connected);

      room.membership = Membership.leave;
      await Future<void>.delayed(ActiveCall.presenceRecheck * 2);
      await pumpEventQueue();

      expect(
        call.stage,
        CallStage.ended,
        reason: 'the call went on in a room the learner had left',
      );
    });
  });

  group('how long the call is recorded as having lasted', () {
    test('does not charge the conversation for its own teardown', () async {
      final (call, calls, _, capture) = await build();
      calls.remotePresent = true;
      await call.start(roomStub(calls.client), video: false);
      expect(call.hadPeer, isTrue);

      // Teardown held open, standing in for the flush, the upload and the wait
      // for a transcript that follow a real hangup.
      final teardown = Completer<void>();
      capture.holdStop = teardown;
      final ending = call.hangUp();
      await Future<void>.delayed(const Duration(milliseconds: 60));
      teardown.complete();
      await ending;

      // The window closed when the call was asked to end. Measured after
      // teardown instead, this reads at least the 60ms the flush was held for.
      expect(call.talkDuration, lessThan(const Duration(milliseconds: 60)));
    });

    test('counts a peer who arrived and left before the stage moved', () async {
      final (call, calls, media, _) = await build();
      // Present before this device even looks: the ordinary case for whoever
      // answers, since the caller is already in the room.
      calls.remotePresent = true;
      // Held at the announce so the call cannot reach connected, and they leave
      // inside that window — somebody was genuinely on the call, but the stage
      // never moved.
      final announce = Completer<void>();
      calls.holdAnnounce = announce;
      final starting = call.start(
        roomStub(calls.client),
        video: false,
        answering: true,
      );
      await Future<void>.delayed(Duration.zero);
      calls.remotePresent = false;
      announce.complete();
      await starting;

      // They were here, so this was a conversation and not a missed call —
      // and it has to have lasted something, or it is written as answered with
      // nothing in it.
      expect(call.hadPeer, isTrue);
      expect(call.talkStartedAt, isNotNull);
      expect(call.talkDuration, greaterThan(Duration.zero));
      expect(media, isNotNull);
    });

    test('says when it has let go of the media', () async {
      final (call, calls, media, _) = await build();
      await call.start(roomStub(calls.client), video: false);
      var released = false;
      unawaited(call.mediaReleased.then((_) => released = true));
      await pumpEventQueue();
      expect(released, isFalse, reason: 'the call is still up');

      await call.hangUp();
      await pumpEventQueue();
      expect(released, isTrue);
    });

    test('says so even when releasing the media failed', () async {
      final (call, calls, media, _) = await build();
      media.disposeError = StateError('dispose failed');
      await call.start(roomStub(calls.client), video: false);
      await call.hangUp();
      await expectLater(call.mediaReleased, completes);
    });

    test('a call nobody answered lasted no time at all', () async {
      final (call, calls, _, _) = await build();
      await call.start(roomStub(calls.client), video: false);
      await call.hangUp();
      expect(call.hadPeer, isFalse);
      expect(call.talkStartedAt, isNull);
      expect(call.talkDuration, Duration.zero);
    });
  });

  group('what is recorded, and from when', () {
    test('nothing is recorded while the call is still ringing', () async {
      final (call, calls, _, _) = await build();
      await call.start(roomStub(calls.client), video: false);
      // Their phone is ringing. Anything said here is said to nobody, and
      // crediting it to the call would put words in an analytics record that
      // no learner ever heard.
      expect(trace.steps, isNot(contains('capture.start')));
    });

    test('recording begins when they answer', () async {
      final (call, calls, _, _) = await build();
      await call.start(roomStub(calls.client), video: false);
      calls.remotePresent = true;
      await Future<void>.delayed(Duration.zero);
      expect(trace.steps, contains('capture.start'));
    });

    test('whoever answers records from the first word', () async {
      final (call, calls, _, _) = await build();
      calls.remotePresent = true;
      await call.start(roomStub(calls.client), video: false, answering: true);
      // The caller is already there, so there is no waiting for an arrival that
      // has already happened — the roster is read rather than listened for.
      expect(trace.steps, contains('capture.start'));
    });
  });

  group('a connection that drops mid-call', () {
    test('stops recording, and starts again when it comes back', () async {
      final (call, calls, media, _) = await build();
      calls.remotePresent = true;
      await call.start(roomStub(calls.client), video: false);
      expect(call.isRecording, isTrue);

      // The roster deliberately holds its last picture across a reconnect, so
      // they still read as present — but nothing this learner says is reaching
      // them, and none of it should be credited as call speech.
      media.fakeRoster!.connected = false;
      media.fakeRoster!.recovering = true;
      media.fakeRoster!.recompute();
      await pumpEventQueue();
      expect(
        call.isRecording,
        isFalse,
        reason: 'words that went nowhere are not part of the conversation',
      );

      media.fakeRoster!.connected = true;
      media.fakeRoster!.recovering = false;
      media.fakeRoster!.recompute();
      await pumpEventQueue();
      expect(call.isRecording, isTrue, reason: 'and it picks back up');
    });
  });

  group('what a joiner anchors its analytics to', () {
    test('survives a hangup landing inside the announce', () async {
      // The id comes back and the hangup lands before it is kept. A device with
      // no ring of its own — anyone who JOINED the call — then has nothing to
      // attach its learner's words to, and the whole call goes uncredited.
      final (call, calls, _, _) = await build();
      calls.roomMembershipId = null; // the room has not echoed it yet
      final announcing = Completer<void>();
      calls.holdAnnounce = announcing;

      final starting = call.start(
        roomStub(calls.client),
        video: false,
        answering: true,
      );
      await pumpEventQueue();
      final ending = call.hangUp();
      announcing.complete();
      await starting;
      await ending;

      expect(call.membershipEventId, '\$membership');
    });

    test('is taken while the call runs, not once at the end', () async {
      // A device that JOINED a call has no ring of its own to point at, so its
      // membership is the only thing its speaking analytics can hang on. That
      // can only be read while the session is here.
      final (call, calls, _, _) = await build();
      calls.membershipId = null; // announce's own echo timed out
      calls.remotePresent = true;
      await call.start(roomStub(calls.client), video: false, answering: true);

      // The echo lands during the call, as it does in practice.
      calls.roomMembershipId = '\$membership';
      await call.tickReelectionForTest();

      // And by the time it ends, the room no longer answers — the single read
      // at teardown would come back with nothing, and every word this learner
      // spoke would be dropped for want of something to attach it to.
      calls.roomMembershipId = null;
      await call.hangUp();

      expect(call.membershipEventId, '\$membership');
    });
  });

  group('hanging up while the call is still coming up', () {
    test('gives the account its calling back at once', () async {
      final (call, calls, _, _) = await build();
      calls.holdJoin = Completer<void>();
      final starting = call.start(roomStub(calls.client), video: false);
      await pumpEventQueue();
      expect(calls.joinClaimed, isTrue);

      // The screen is closed while the join is still out on the network. Held,
      // the claim suppressed every incoming ring and refused every new call
      // until the network finally answered.
      await call.hangUp();
      expect(
        calls.joinClaimed,
        isFalse,
        reason: 'a call nobody is waiting for must not hold the account',
      );

      calls.holdJoin!.complete();
      await starting;
    });
  });

  group('a call that failed', () {
    // A rejoin whose token, focus or SFU connect missed tears down like any
    // other failure. Erasing the breadcrumb there threw away the learner's
    // only way back to a call that is still live, with the peer sitting in it
    // waiting -- and the failed-call screen offers only Close.
    test('keeps the breadcrumb, so returning can be tried again', () async {
      SharedPreferences.setMockInitialValues({});
      await CallBreadcrumb.drop(
        account: 'active-call-test',
        roomId: '!r:server',
        membershipEventId: r'$original-membership',
      );

      final (call, calls, _, _) = await build();
      calls.joinError = StateError('no focus');
      await call.start(
        roomStub(calls.client),
        video: false,
        rejoinAnchor: r'$original-membership',
      );

      expect(call.stage, CallStage.failed);
      await pumpEventQueue();
      expect(
        await CallBreadcrumb.read('active-call-test'),
        isNotNull,
        reason: 'the way back must outlive a failed attempt to take it',
      );
    });

    test('a call that ENDED cleanly erases it', () async {
      SharedPreferences.setMockInitialValues({});
      final (call, calls, _, _) = await build();
      calls.remotePresent = true;
      await call.start(roomStub(calls.client), video: false);
      await pumpEventQueue();
      expect(
        await CallBreadcrumb.read('active-call-test'),
        isNotNull,
        reason: 'dropped on join',
      );

      await call.hangUp();
      await pumpEventQueue();
      expect(await CallBreadcrumb.read('active-call-test'), isNull);
    });
  });

  group('a membership whose echo is late', () {
    // The ring must name our membership, and the wait for that id is bounded
    // so a caller is never left hanging. When the echo merely arrives LATE,
    // skipping the ring outright meant the callee's phone never rang, no push
    // went out, and the caller sat through the answer timeout for a call the
    // other person was never told about.
    test('still rings, once the id arrives', () async {
      final (call, calls, _, _) = await build();
      calls.membershipId = null; // announce comes back with nothing
      calls.roomMembershipId = null; // and state has not caught up either
      calls.remotePresent = false;

      await call.start(roomStub(calls.client), video: false);
      expect(
        trace.steps,
        isNot(contains('ring')),
        reason: 'there is nothing to name the ring after yet',
      );

      // The echo lands: state now knows our membership.
      calls.roomMembershipId = r'$late-membership';
      call.lookForALateAnchorNow();
      await pumpEventQueue();

      expect(trace.steps, contains('ring'));
      expect(call.rangOut, isTrue);
    });
  });

  group('waiting for an answer', () {
    test('does not start the clock before they have been rung', () async {
      final (call, calls, _, _) = await build();
      calls.holdRing = Completer<void>();
      final starting = call.start(roomStub(calls.client), video: false);
      await pumpEventQueue();

      // Their phone has not rung yet, so there is nothing to be waiting on.
      // Started earlier, the caller's patience was spent on announcing and
      // ringing — on a slow network it could give up and write a missed call
      // while the callee was still being asked.
      await call.waitForPeerTimeoutForTest();
      expect(
        call.stage,
        isNot(CallStage.ended),
        reason: 'nobody has been asked yet, so nobody has failed to answer',
      );

      calls.holdRing!.complete();
      await starting;
      await call.waitForPeerTimeoutForTest();
      expect(call.stage, CallStage.ended, reason: 'and now it is running');
    });
  });

  group('answering a call whose caller is already in the room', () {
    // The answerer's very first roster snapshot already has the caller in it,
    // so the first CHANGE it sees can be the caller leaving. The peer's
    // identity used to be derived only on a change where they were present,
    // so it was never learned -- and every read that asks whether they
    // retracted answered "no peer, no opinion", turning a deliberate hangup
    // back into a 20-second wait for someone who had already gone.
    test(
      'a hangup by that caller ends the call at once, not after the grace',
      () async {
        final (call, calls, _, _) = await build();
        calls.devicesInCall = [calls.client.deviceID!];
        calls.remotePresent = true;
        await call.start(roomStub(calls.client), video: false, answering: true);
        expect(call.stage, CallStage.connected);

        // They hang up: the roster drops them AND their membership is retracted.
        calls.peerMembershipPresent = false;
        calls.remotePresent = false;
        await calls.participantsBecome([calls.client.deviceID!]);
        await call.tickReelectionForTest();

        expect(
          call.peerReconnecting,
          isFalse,
          reason: 'a retraction is a departure, not a disconnection',
        );
        expect(call.stage, CallStage.ended);
        expect(call.peerEndedCall, isTrue, reason: 'they pressed end');
      },
    );
  });

  group('a retraction that is the FIRST state we ever see of them', () {
    // The answerer's hardest case: the caller is already in the SFU when we
    // join, and their Matrix state has not reached us yet -- so we never see
    // them "live" in state at all. Then they hang up, and the first state we
    // ever see for them is the retraction. Requiring a prior sighting before
    // believing a departure swallowed exactly this, and the answerer waited
    // out a 20-second grace for someone who had already gone.
    // ...but not before we can date our own join. Until then the newest thing
    // the peer wrote is the retraction that ended the LAST call, which on a
    // redial is seconds old -- and acting on it tore down calls two seconds
    // after they were answered. The browser suite caught that; nothing in
    // this file could, because the fake always knew when we joined.
    test('but not before this device can date its own join', () async {
      final (call, calls, _, _) = await build();
      calls.devicesInCall = [calls.client.deviceID!];
      calls.remotePresent = true;
      calls.ourJoinAt = null; // our membership is not readable yet
      calls.peerPresenceOverride = PeerPresence.unknown;
      await call.start(roomStub(calls.client), video: false, answering: true);
      expect(call.stage, CallStage.connected);

      // The previous call's retraction, still the newest thing they wrote.
      calls.peerPresenceOverride = PeerPresence.gone;
      calls.remotePresent = false;
      await calls.participantsBecome([calls.client.deviceID!]);
      await call.tickReelectionForTest();

      expect(
        call.stage,
        isNot(CallStage.ended),
        reason: 'an undateable departure must not end a call that just began',
      );
    });

    test('is believed without having seen them live first', () async {
      final (call, calls, _, _) = await build();
      calls.devicesInCall = [calls.client.deviceID!];
      calls.remotePresent = true;
      // Their state has not synced: neither presence nor departure.
      calls.peerPresenceOverride = PeerPresence.unknown;
      await call.start(roomStub(calls.client), video: false, answering: true);
      expect(call.stage, CallStage.connected);

      // They hang up. The retraction is the first thing we ever see.
      calls.peerPresenceOverride = PeerPresence.gone;
      calls.remotePresent = false;
      await calls.participantsBecome([calls.client.deviceID!]);
      await call.tickReelectionForTest();

      expect(
        call.peerReconnecting,
        isFalse,
        reason: 'a retraction is a departure, whoever saw what first',
      );
      expect(call.stage, CallStage.ended);
    });
  });

  group('a peer that drops without retracting', () {
    // THE NON-INITIATOR BUG, end to end through the election. In a 1:1 call the
    // answerer's peer leaves; the SFU reports them gone before their membership
    // retraction syncs, so the first "peer gone" tick takes the GRACE path, not
    // the deliberate-hangup path. That grace pause stops recording -- but it is
    // NOT a sibling handover (no other device of this account is here), so the
    // recorder must be told to KEEP this device's carrier status for the hangup
    // that follows when the grace lapses. Told wrong, the half is silently
    // dropped and a 1:1 call records only ONE side.
    test(
      'pauses recording as a CARRIER PAUSE, not a handover, so its half survives',
      () async {
        final (call, calls, _, capture) = await build();
        calls.remotePresent = true;
        await call.start(roomStub(calls.client), video: false, answering: true);
        expect(call.isRecording, isTrue);

        // The peer VANISHES: gone from the SFU, but their membership is NOT
        // retracted -- a drop, not a deliberate hangup -- so this device holds
        // their place through the grace window rather than ending at once.
        calls.remotePresent = false; // peerMembershipPresent stays true
        await calls.participantsBecome([calls.client.deviceID!]);
        await call.tickReelectionForTest();

        expect(
          call.peerReconnecting,
          isTrue,
          reason: 'a vanish without a retraction opens the grace window',
        );
        expect(
          call.isRecording,
          isFalse,
          reason: 'recording pauses while nobody is there to hear it',
        );
        expect(
          capture.stopPreserveCarrier,
          contains(true),
          reason:
              'the grace pause is a carrier pause, not a sibling handover -- '
              'the recorder must keep this device\'s half for the hangup, or a '
              '1:1 call records only the side that hung up',
        );

        // The grace lapses with nobody back, so the call ends. The carrier fact
        // set on the pause above is what lets the half publish at finish.
        await call.peerGraceLapseForTest();
        expect(call.stage, CallStage.ended);
      },
    );

    test('a sibling successor appearing DURING the retract makes the stop a '
        'handover, not a stale carrier pause', () async {
      // THE STALE-REASON RACE. The reconcile that stops on a peer-drop pause
      // decides `preserveCarrier` at the moment its stop LATCHES, not when it
      // was queued. Its retract awaits a signal round trip, and an election
      // runs UNSERIALISED inside that await -- so if a sibling that out-ranks
      // this device joins there, the pause has BECOME a sibling handover
      // while `wanted` stayed false, which `_decisionHolds` alone cannot
      // tell apart from a still-genuine pause. A carrier reason snapshotted
      // before the await would then latch this device's half for a stretch
      // the sibling now publishes -- the account credited twice for one
      // stretch, the duplicate the design forbids. The LIVE reason must win.
      final (call, calls, _, capture) = await buildElection();
      calls.remotePresent = true;
      // A sibling this device OUT-RANKS (a higher device id) is present from
      // the start, so this device records AND `hasSiblings` is true. The
      // second half matters: a lone device's retract skips the round trip
      // entirely, and the race needs that await to stand in.
      calls.devicesInCall = ['ZZZZZZZZZZ', calls.client.deviceID!];
      await call.start(roomStub(calls.client), video: false, answering: true);
      expect(call.isRecording, isTrue);
      // Let this device's "recording:1" run announcement actually LAND before
      // the drop, so the later retraction to "no" is a real change the
      // announcer must write -- which is the round trip the held retract
      // parks on. Without it the device still advertises "no" and the retract
      // is a no-op that never waits, closing the race window this test needs.
      await pumpEventQueue();

      // Freeze the retraction announce in flight, so the peer-drop reconcile
      // parks on its retract await with the stop still ahead of it -- the one
      // window in which an election can change the reason out from under it.
      final retract = Completer<void>();
      calls.roster!.holdAnnounce = retract;

      // The peer VANISHES without retracting: a drop, so the grace opens and
      // recording pauses. This queues the stop, whose reconcile parks on the
      // held retraction.
      calls.remotePresent = false; // peerMembershipPresent stays true
      await calls.participantsBecome(['ZZZZZZZZZZ', calls.client.deviceID!]);
      expect(
        call.peerReconnecting,
        isTrue,
        reason: 'a vanish without a retraction opens the grace window',
      );
      expect(
        capture.stopPreserveCarrier,
        isEmpty,
        reason:
            'the stop must still be PARKED on the held retract here -- the '
            'whole race is that the reason can change before it latches',
      );

      // WHILE the stop is parked, a sibling that OUT-RANKS this device (a
      // lower device id) joins. The next election makes it the recording
      // successor, so this is no longer a peer-drop pause but a sibling
      // handover -- yet `wanted` is still false, so the decision is unchanged
      // by every measure except the reason itself.
      await calls.participantsBecome([
        'AAAAAAAAAA',
        'ZZZZZZZZZZ',
        calls.client.deviceID!,
      ]);

      // Let the retraction land; the parked reconcile resumes and stops.
      retract.complete();
      await pumpEventQueue();

      expect(
        capture.stopPreserveCarrier,
        isNotEmpty,
        reason: 'the peer-drop pause must still have stopped the recorder',
      );
      expect(
        capture.stopPreserveCarrier,
        isNot(contains(true)),
        reason:
            'a sibling successor appeared during the retract, so the stop is '
            'a HANDOVER -- this device must NOT claim carrier, or both it and '
            'the sibling publish the same stretch (a duplicate). A carrier '
            'reason snapshotted before the await would wrongly latch true; '
            'the live election verdict, read at the stop, is false.',
      );

      // Cleaned up so the grace timer does not outlive the test.
      await call.peerGraceLapseForTest();
      expect(call.stage, CallStage.ended);
    });
  });

  group('a decline that arrives before the ring has returned', () {
    // The subscription is deliberately older than the id it matches, so a
    // busy line can answer before our own send does. Remembering only THAT it
    // happened lost the reason, and the caller was told they had been turned
    // down when the truth was the other line was engaged: no engaged tone, and
    // the wrong line in their history.
    test('is replayed with the reason it carried', () async {
      final (call, calls, _, _) = await build();
      calls.holdRing = Completer<void>();
      final starting = call.start(roomStub(calls.client), video: false);
      await pumpEventQueue();

      await calls.peerDeclines(reason: CallService.declineBusy);
      expect(call.peerWasBusy, isFalse, reason: 'nothing to match it to yet');

      calls.holdRing!.complete();
      await starting;
      await pumpEventQueue();
      expect(
        call.peerWasBusy,
        isTrue,
        reason: 'the reason has to survive the wait for our own ring id',
      );
    });

    test(
      'a person turning it down still reads as an ordinary decline',
      () async {
        final (call, calls, _, _) = await build();
        calls.holdRing = Completer<void>();
        final starting = call.start(roomStub(calls.client), video: false);
        await pumpEventQueue();
        await calls.peerDeclines();
        calls.holdRing!.complete();
        await starting;
        await pumpEventQueue();
        expect(call.peerWasBusy, isFalse);
      },
    );
  });

  group('bringing a call up', () {
    test('placing into an empty call rings the other side', () async {
      final (call, calls, _, _) = await build();
      await call.start(roomStub(calls.client), video: false);
      expect(trace.steps, contains('ring'));
      expect(call.placedCall, isTrue);
    });

    test('a stale membership cannot silence a new call', () async {
      // Placing is decided by who is actually in the call, per the SFU. Matrix
      // membership is not consulted at all — it holds a crashed peer's entry
      // for around twelve minutes, and reading it would send a genuine new call
      // out silent.
      final (call, calls, _, _) = await build();
      await call.start(roomStub(calls.client), video: false);
      expect(trace.steps, contains('ring'));
    });

    test(
      'this account own second device joining does not ring again',
      () async {
        // The caller's second device is a different device of the same user.
        // Anyone already in the call — peer or sibling — means this is a join.
        final (call, calls, _, _) = await build();
        calls.devicesInCall = ['AAAAAAAAAA', calls.client.deviceID!];
        await call.start(roomStub(calls.client), video: false);
        expect(trace.steps, isNot(contains('ring')));
        expect(call.placedCall, isFalse);
      },
    );

    test('a call the user ended is not reported as failed', () async {
      // Teardown running underneath a step in flight is what made it throw.
      // Reporting that as a failure showed an error for a call the user had
      // deliberately ended.
      final (call, calls, media, _) = await build();
      final gate = Completer<void>();
      media.beforeConnect = gate.future;
      media.connectError = StateError('socket closed by teardown');

      final starting = call.start(roomStub(calls.client), video: false);
      await pumpEventQueue();
      await call.hangUp();
      gate.complete();
      await starting;
      await call.settled;

      expect(call.stage, isNot(CallStage.failed));
      expect(call.stage, CallStage.ended);
    });

    test('answering never rings, even if the caller already left', () async {
      // The callee reaches the SFU after the caller gave up, so the room looks
      // empty. Deriving placing from that made the answerer ring the caller
      // back — a call nobody placed, from the wrong side.
      final (call, calls, _, _) = await build();
      await call.start(roomStub(calls.client), video: false, answering: true);

      expect(trace.steps, isNot(contains('ring')));
      expect(
        call.placedCall,
        isFalse,
        reason: 'someone who was rung is never the one placing',
      );
    });

    test('joining an existing call does not ring the caller back', () async {
      // A call someone is already in is one this device is joining, and a ring
      // from it would ring the caller who is already there. This holds however
      // the join is reached — the banner, the header button, or a deep link.
      final (call, calls, _, _) = await build();
      calls.remotePresent = true;
      await call.start(roomStub(calls.client), video: false);
      expect(trace.steps, isNot(contains('ring')));
      expect(call.stage, CallStage.connected);
      expect(
        call.placedCall,
        isFalse,
        reason: 'the answering side must not also write the call to the room',
      );
    });

    test('media and recording start before the peer is told', () async {
      final (call, calls, _, _) = await build();
      // Somebody is already on the call, so this is joining one rather than
      // placing one — hence no ring — and there is somebody to record with from
      // the first moment.
      calls.remotePresent = true;
      await call.start(roomStub(calls.client), video: false);

      // Recording is running before this device announces itself, so the peer
      // never learns we are here ahead of us being able to hear them.
      expect(trace.steps, [
        'join',
        'connect(video: false)',
        'capture.start',
        'announce',
      ]);
      expect(call.stage, CallStage.connected);
      expect(call.isRecording, isTrue);
    });

    test('video is published when asked for', () async {
      final (call, calls, _, _) = await build();
      await call.start(roomStub(calls.client), video: true);
      expect(trace.steps, contains('connect(video: true)'));
    });

    test('a call with no publishable audio still connects', () async {
      // Losing analytics is worse than nothing; refusing the call is worse still.
      final (call, calls, _, _) = await build(hasTrack: false);
      await call.start(roomStub(calls.client), video: false);
      expect(call.stage, CallStage.connected);
      expect(call.isRecording, isFalse);
      expect(trace.steps, isNot(contains('capture.start')));
    });
  });

  group('a failure while coming up', () {
    test('a refused join leaves nothing behind', () async {
      final (call, calls, _, _) = await build();
      calls.joinError = StateError('no focus');
      await call.start(roomStub(calls.client), video: false);

      expect(call.stage, CallStage.failed);
      expect(call.error, isStateError);
      expect(trace.steps, [
        'join',
        'media.dispose',
        'capture.finish',
      ], reason: 'nothing was announced and no membership to retract');
    });

    test('a call the account has no room for fails without stranding '
        'itself or the call already up', () async {
      final (call, calls, _, _) = await build();
      // The account is already in a call, so the service refuses this join.
      calls.joinError = const AlreadyInACall();
      await call.start(roomStub(calls.client), video: false);

      // The screen must be able to close. A start that leaves the stage at
      // connecting is a call the user can only sit and stare at.
      expect(call.stage, CallStage.failed);

      // A ring landing after the failure must not stir the dead call: the
      // subscription it opened before the join has to be gone.
      await calls.peerAlsoCalls();
      expect(
        call.peerAlsoPlaced,
        isFalse,
        reason: 'a failed call must not keep listening for rings',
      );

      // And it must not have given back the claim it never held — that one
      // belongs to the call already up. joinClaimed stands in for that claim;
      // abandonJoin would clear it.
      await call.hangUp();
      await pumpEventQueue();
      expect(
        calls.joinClaimed,
        isTrue,
        reason: 'the other call still holds the account',
      );
    });

    test('media that will not connect retracts the join', () async {
      final (call, calls, media, _) = await build();
      media.connectError = StateError('sfu unreachable');
      await call.start(roomStub(calls.client), video: false);

      expect(call.stage, CallStage.failed);
      expect(trace.steps, [
        'join',
        'connect(video: false)',
        'media.dispose',
        'retract',
        'capture.finish',
      ]);
    });

    test('a failure to announce tears the whole call down', () async {
      final (call, calls, _, _) = await build();
      // A call has to have somebody on it to be recorded: nothing is
      // captured while it is still ringing.
      calls.remotePresent = true;
      calls.announceError = StateError('state event rejected');
      await call.start(roomStub(calls.client), video: false);

      expect(call.stage, CallStage.failed);
      expect(trace.steps, [
        'join',
        'connect(video: false)',
        'capture.start',
        'announce',
        'media.dispose',
        'retract',
        'capture.stop',
        'capture.finish',
      ], reason: 'the recording is flushed even on a failed call');
    });
  });

  group('hanging up', () {
    // The order is the contract, and each position was paid for:
    //   media.dispose  first, so the peer stops hearing a learner who has
    //                  hung up -- nothing in the recording teardown may
    //                  delay it.
    //   retract        immediately after, because it is the ONLY thing that
    //                  tells the other side this was deliberate rather than
    //                  a crash, and they decide that within seconds. Behind
    //                  the recorder teardown -- a tap detach is allowed five
    //                  -- it could arrive after they had already started
    //                  waiting for someone who was never coming back.
    //   capture.stop   with the devices already free.
    //   capture.finish last, the only wait on the transcription service.
    test('unwinds in reverse', () async {
      final (call, calls, _, _) = await build();
      // A call has to have somebody on it to be recorded: nothing is
      // captured while it is still ringing.
      calls.remotePresent = true;
      await call.start(roomStub(calls.client), video: false);
      trace.steps.clear();
      await call.hangUp();

      expect(trace.steps, [
        'media.dispose',
        'retract',
        'capture.stop',
        'capture.finish',
      ]);
      expect(call.stage, CallStage.ended);
    });

    test('twice tears down once', () async {
      final (call, calls, _, _) = await build();
      // A call has to have somebody on it to be recorded: nothing is
      // captured while it is still ringing.
      calls.remotePresent = true;
      await call.start(roomStub(calls.client), video: false);
      trace.steps.clear();
      await Future.wait([call.hangUp(), call.hangUp()]);
      expect(trace.steps, [
        'media.dispose',
        'retract',
        'capture.stop',
        'capture.finish',
      ]);
    });

    test('a recording that will not flush still frees the microphone '
        'and retracts the membership', () async {
      final (call, calls, _, capture) = await build();
      // A call has to have somebody on it to be recorded: nothing is
      // captured while it is still ringing.
      calls.remotePresent = true;
      await call.start(roomStub(calls.client), video: false);
      capture.stopError = StateError('flush failed');
      trace.steps.clear();
      await call.hangUp();

      expect(trace.steps, [
        'media.dispose',
        'retract',
        'capture.stop',
        'capture.finish',
      ]);
      expect(call.stage, CallStage.ended);
    });

    test('a recording that HANGS still frees the microphone at once', () async {
      // Stopping the recording detaches the tap — a platform round-trip that can
      // stall — and waits on chunks still uploading. The peer stops hearing us
      // only when the media is released, and that must NOT wait behind any of
      // it: gating the release behind a stalled stop kept the microphone live to
      // the other side long after the learner had hung up.
      final (call, calls, _, capture) = await build();
      calls.remotePresent = true;
      await call.start(roomStub(calls.client), video: false);

      // The stop never completes. Teardown must reach the media release anyway.
      capture.holdStop = Completer<void>();
      trace.steps.clear();
      final hangingUp = call.hangUp();

      await pumpEventQueue();
      expect(
        trace.steps,
        contains('media.dispose'),
        reason: 'the peer is freed without waiting for the recording to stop',
      );

      // And once the recording does finish, the rest of teardown follows.
      capture.holdStop!.complete();
      await hangingUp;
      expect(trace.steps, contains('capture.finish'));
      expect(call.stage, CallStage.ended);
    });

    test('a stalled recorder handover does not delay freeing the mic', () async {
      // The recorder election runs on the handover chain, and a reconcile is a
      // platform start/stop that can stall. Freeing the peer must not wait
      // behind THAT either — not just behind the teardown's own stop.
      final (call, calls, _, capture) = await build();
      calls.remotePresent = true;
      calls.devicesInCall = [calls.client.deviceID!]; // this device records
      await call.start(roomStub(calls.client), video: false);

      // A sibling sorting lower arrives, so this device is displaced and its
      // reconcile calls capture.stop — held here, so the handover is stuck.
      capture.holdStop = Completer<void>();
      await calls.participantsBecome(['AAAAAAAAAA', calls.client.deviceID!]);
      await pumpEventQueue();

      trace.steps.clear();
      final hangingUp = call.hangUp();
      await pumpEventQueue();
      expect(
        trace.steps,
        contains('media.dispose'),
        reason: 'the mic is freed even with the recorder handover stalled',
      );

      capture.holdStop!.complete();
      await hangingUp;
      expect(call.stage, CallStage.ended);
    });

    test('media that will not close does not strand the rest', () async {
      final (call, calls, media, _) = await build();
      // A call has to have somebody on it to be recorded: nothing is
      // captured while it is still ringing.
      calls.remotePresent = true;
      await call.start(roomStub(calls.client), video: false);
      media.disposeError = StateError('socket stuck');
      trace.steps.clear();
      await call.hangUp();

      expect(trace.steps, [
        'media.dispose',
        'retract',
        'capture.stop',
        'capture.finish',
      ], reason: 'a stuck socket must not strand the rest of teardown');
      expect(call.stage, CallStage.ended);
    });

    test('a retract that reports failure stays retryable', () async {
      // The service releases the session either way so calling is not blocked,
      // so a failure that did not throw would otherwise be taken for success and
      // the one retry that could help would never happen.
      final (call, calls, _, _) = await build();
      await call.start(roomStub(calls.client), video: false);

      calls.retractFails = true;
      await call.hangUp();
      expect(trace.steps, contains('retract'));

      calls.retractFails = false;
      trace.steps.clear();
      await call.hangUp();
      expect(
        trace.steps,
        contains('retract'),
        reason: 'the second hangup tries again',
      );
    });

    test('a failed retract stays retryable', () async {
      // Memoizing a teardown that could not retract would make every later
      // hangup return that same finished future, so the membership would stay
      // advertised until it expired with nothing able to take it back.
      final (call, calls, _, _) = await build();
      await call.start(roomStub(calls.client), video: false);

      calls.retractError = StateError('server refused');
      await call.hangUp();
      expect(trace.steps, contains('retract'));

      calls.retractError = null;
      trace.steps.clear();
      await call.hangUp();
      expect(
        trace.steps,
        contains('retract'),
        reason: 'the second hangup actually tries again',
      );
    });

    test('a membership that will not retract still ends the call', () async {
      final (call, calls, _, _) = await build();
      await call.start(roomStub(calls.client), video: false);
      calls.retractError = StateError('server refused');
      await call.hangUp();
      expect(call.stage, CallStage.ended);
    });
  });

  test('disposing hangs up without notifying a disposed listener', () async {
    // Teardown is asynchronous, so the transition to ended lands after dispose
    // has returned. Notifying then throws — on the ordinary path of closing the
    // call screen.
    final (call, calls, _, _) = await build();
    // A call has to have somebody on it to be recorded: nothing is
    // captured while it is still ringing.
    calls.remotePresent = true;
    await call.start(roomStub(calls.client), video: false);
    trace.steps.clear();

    call.dispose();
    await pumpEventQueue();

    expect(trace.steps, [
      'media.dispose',
      'retract',
      'capture.stop',
      'capture.finish',
    ]);
    expect(call.stage, CallStage.ended);
  });

  test('the peer stops hearing us before anything slow runs', () async {
    // What the other person sees is the SFU, not Matrix room state: their
    // client reads who is present from the roster. So leaving the media session
    // is what tells them we have gone, and it is also what closes the
    // microphone. Everything slow — retracting a membership nobody is watching,
    // then waiting on uploads and transcription — belongs after it. The other
    // way round, which is how this once was, left them hearing a learner who
    // had already hung up for as long as a state write takes.
    final (call, calls, _, _) = await build();
    // A call has to have somebody on it to be recorded: nothing is
    // captured while it is still ringing.
    calls.remotePresent = true;
    await call.start(roomStub(calls.client), video: false);
    trace.steps.clear();

    await call.hangUp();
    expect(
      trace.steps.indexOf('media.dispose'),
      lessThan(trace.steps.indexOf('retract')),
      reason: 'the peer sees us go before the bookkeeping',
    );
    expect(
      trace.steps.indexOf('media.dispose'),
      lessThan(trace.steps.indexOf('capture.finish')),
      reason: 'and long before the uploads settle',
    );
  });

  test('a hangup during connect stops the call coming up', () async {
    final (call, calls, media, _) = await build();
    final connecting = Completer<void>();
    media.beforeConnect = connecting.future;

    final starting = call.start(roomStub(calls.client), video: false);
    await pumpEventQueue();
    final hangingUp = call.hangUp();

    connecting.complete();
    await Future.wait([starting, hangingUp]);

    expect(call.stage, CallStage.ended);
    expect(
      trace.steps,
      isNot(contains('announce')),
      reason: 'a call the user abandoned must not finish assembling itself',
    );
    expect(trace.steps, contains('retract'));
  });
}
