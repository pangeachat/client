// ActiveCall: the other person leaving or declining, nobody answering, the
// background-survival service, and returning after a reload.
// Fakes and setup: active_call_fixture.dart.

import 'dart:async';

import 'package:flutter/services.dart' show PlatformException;

import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/routes/chat/calls/active_call.dart';
import 'package:fluffychat/routes/chat/calls/call_notification.dart';
import 'package:fluffychat/routes/chat/calls/call_service.dart';
import 'active_call_fixture.dart';

void main() {
  setUpActiveCallTests();

  group('the floors a departure is measured against', () {
    // Both floors are derived from this device's membership event, and that
    // anchor is CORRECTABLE: it is filled lazily from room state, where the
    // call id is the room id -- so any unexpired membership of ours in this
    // room answers, including one a previous call left standing when its
    // retract was given up on. announce() then overwrites it with the one this
    // call actually wrote.
    //
    // A floor frozen against the old anchor is always OLDER than the truth,
    // and both floors are lower bounds, so the error is always in the same
    // direction: too permissive, always biased toward reading the peer as
    // gone. On any tick where the peer is in the SFU but their new membership
    // has not synced, their newest visible state is the previous call's
    // emptied one -- which a too-old goneAfter lets through as a departure
    // from THIS call. That is leftDeliberately, and the call the learner has
    // just answered is torn down within a second or two with "The other
    // participant ended the call" while they are still talking. It is verbatim
    // the regression goneAfter was added to prevent.
    test('move to the membership this call announced', () async {
      final (call, calls, _, _) = await build();
      calls.remotePresent = true;

      final previousCall = DateTime.now().subtract(const Duration(minutes: 5));
      final thisCall = DateTime.now();
      // What room state answers before this call has announced.
      calls.roomMembershipId = r'$previousCall';
      // What announcing returns: the membership this call actually wrote.
      calls.membershipId = r'$thisCall';
      calls.writtenAt = {
        r'$previousCall': previousCall,
        r'$thisCall': thisCall,
      };

      // Held so the stale anchor is the only one there is while the presence
      // reads below run. That is the ordinary shape of answering: the room's
      // state is already here, and our own membership has not been written
      // yet.
      final announcing = Completer<void>();
      calls.holdAnnounce = announcing;
      final starting = call.start(
        roomStub(calls.client),
        video: false,
        answering: true,
      );
      await pumpEventQueue();

      // Twice: the first tick fills the anchor from room state, the second is
      // the one that derives the floors from it.
      await call.tickReelectionForTest();
      await call.tickReelectionForTest();
      expect(
        calls.lastGoneAfter,
        previousCall,
        reason:
            'the stale membership is the only anchor there is yet, so this '
            'read has to be measuring against it for the test to mean anything',
      );

      announcing.complete();
      await starting;
      await call.tickReelectionForTest();

      expect(
        calls.lastGoneAfter,
        thisCall,
        reason:
            'the anchor was corrected by announce, so the departure floor '
            'must be too -- an older one lets the PREVIOUS call ending pass '
            'as this one ending',
      );
      expect(
        calls.lastNotBefore,
        CallService.callFloorFrom(thisCall),
        reason: 'the staleness floor is derived from the same anchor',
      );
    });

    // client#9173: a device joining a call already under way -- a learner
    // moving the call to another device -- finds the other person's
    // membership up to one SDK refresh old. The ring floor skipped it and the
    // joiner hung up on somebody who was talking.
    test(
      'reach back one refresh for a device joining a call under way',
      () async {
        final (call, calls, _, _) = await build();
        calls.remotePresent = true;
        final joined = DateTime.now();
        calls.ourJoinAt = joined;
        await call.start(roomStub(calls.client), video: false);
        expect(call.placedCall, isFalse, reason: 'the peer was already here');
        await call.tickReelectionForTest();
        expect(
          calls.lastNotBefore,
          CallService.callFloorFrom(joined, joinedUnderWay: true),
        );
        expect(
          calls.lastNotBefore,
          joined.subtract(const Duration(minutes: 2, seconds: 30)),
        );
      },
    );

    test('keep the ring floor for a device that answered', () async {
      final (call, calls, _, _) = await build();
      calls.remotePresent = true;
      final joined = DateTime.now();
      calls.ourJoinAt = joined;
      await call.start(roomStub(calls.client), video: false, answering: true);
      await call.tickReelectionForTest();
      expect(calls.lastNotBefore, joined.subtract(CallNotification.lifetime));
    });

    test('are still re-asked until the room can date the anchor', () async {
      // The memo may not answer null from a cache. State lags a write, so the
      // first read after the anchor lands can find nothing to date it by, and
      // remembering that "no answer" would freeze the floors off for the whole
      // call -- which is the same too-permissive direction.
      final (call, calls, _, _) = await build();
      calls.remotePresent = true;
      calls.ourJoinAt = null;
      calls.writtenAt = const {};

      await call.start(roomStub(calls.client), video: false, answering: true);
      await call.tickReelectionForTest();
      expect(calls.lastGoneAfter, isNull, reason: 'nothing can date it yet');

      final landed = DateTime.now();
      calls.ourJoinAt = landed;
      await call.tickReelectionForTest();

      expect(
        calls.lastGoneAfter,
        landed,
        reason: 'the write echoed, so the floor is available now',
      );
    });
  });

  group('when the other person leaves', () {
    // The transition table under test, row by row. A vanished peer gets the
    // SFU's departure timeout to come back; the old behaviour — routing every
    // absence into the same immediate hangUp — is exactly what these used to
    // pin, and a mid-call browser refresh killed the call for both sides.

    Future<(ActiveCall, FakeCalls, FakeCapture)> connectedCall() async {
      final (call, calls, _, capture) = await build();
      calls.devicesInCall = [calls.client.deviceID!];
      calls.remotePresent = true;
      await call.start(roomStub(calls.client), video: false);
      expect(call.stage, CallStage.connected);
      return (call, calls, capture);
    }

    test('their place is held instead of the call ending', () async {
      final (call, calls, _) = await connectedCall();

      calls.remotePresent = false;
      await calls.participantsBecome([calls.client.deviceID!]);

      expect(call.stage, CallStage.connected, reason: 'grace, not gone');
      expect(call.peerReconnecting, isTrue);
      expect(
        trace.steps,
        isNot(contains('retract')),
        reason: 'nothing torn down while their return is possible',
      );
    });

    test('the microphone captures nothing while nobody can hear it', () async {
      final (call, calls, _) = await connectedCall();
      expect(trace.steps, contains('capture.start'));

      calls.remotePresent = false;
      await calls.participantsBecome([calls.client.deviceID!]);

      // The latched _peerArrived alone used to satisfy the election, so the
      // recording ran on into an empty call. Presence is live now.
      expect(call.peerReconnecting, isTrue);
      expect(trace.steps, contains('capture.stop'));
    });

    test(
      'the peer coming back resumes the call, once it is believed',
      () async {
        // The return is confirmed rather than taken at first sight -- see the
        // SFU-echo test below for the device failure that bought that rule.
        final (call, calls, _) = await connectedCall();

        calls.remotePresent = false;
        await calls.participantsBecome([calls.client.deviceID!]);
        expect(call.peerReconnecting, isTrue);
        final stops = trace.steps.where((s) => s == 'capture.stop').length;

        calls.remotePresent = true;
        await calls.participantsBecome([calls.client.deviceID!]);
        await call.confirmPeerReturnForTest();

        expect(call.peerReconnecting, isFalse);
        expect(call.stage, CallStage.connected);
        // Recording resumes for the resumed conversation.
        expect(
          trace.steps.where((s) => s == 'capture.start').length,
          greaterThan(stops > 0 ? 1 : 0),
        );
      },
    );

    test('time they spent vanished is not talking time', () async {
      final (call, calls, _) = await connectedCall();

      calls.remotePresent = false;
      await calls.participantsBecome([calls.client.deviceID!]);
      final paused = call.talkDuration;
      // The clock is paused: real time passes, the sum does not move.
      await Future<void>.delayed(const Duration(milliseconds: 120));
      expect(call.talkDuration, paused);

      calls.remotePresent = true;
      await calls.participantsBecome([calls.client.deviceID!]);
      await call.hangUp();
      // Both talking stretches counted, the 120ms hole between them not.
      expect(call.talkDuration, lessThan(const Duration(milliseconds: 120)));
    });

    test('the grace running out ends it as a call that happened', () async {
      final (call, calls, _) = await connectedCall();

      calls.remotePresent = false;
      await calls.participantsBecome([calls.client.deviceID!]);
      expect(call.peerReconnecting, isTrue);

      await call.peerGraceLapseForTest();

      expect(call.stage, CallStage.ended);
      expect(call.hadPeer, isTrue, reason: 'answered, not missed');
      expect(call.wasDeclined, isFalse);
      expect(trace.steps, contains('retract'));
      expect(call.peerEndedCall, isFalse, reason: 'a drop, not a hang-up');
    });

    test(
      "the SFU's echo of a departed peer does not cancel the grace",
      () async {
        // THE DEVICE BUG, pinned. The SFU holds a departed participant for its
        // own departure timeout and can re-report them; taking that for a
        // return cancelled the grace, and since nothing changed afterwards the
        // call hung open for good -- microphone live, membership heartbeating,
        // nobody there. A return must survive peerReturnConfirmed.
        final (call, calls, _) = await connectedCall();

        calls.remotePresent = false;
        await calls.participantsBecome([calls.client.deviceID!]);
        expect(call.peerReconnecting, isTrue);

        // The echo: present again, immediately.
        calls.remotePresent = true;
        await calls.participantsBecome([calls.client.deviceID!]);
        expect(
          call.peerReconnecting,
          isTrue,
          reason:
              'an unconfirmed sighting must not cancel the only bounded '
              'thing in this machine',
        );
        expect(
          trace.steps.where((s) => s == 'capture.start').length,
          1,
          reason: 'and it must not restart the microphone either',
        );

        // The echo dies again, as a real departure does.
        calls.remotePresent = false;
        await calls.participantsBecome([calls.client.deviceID!]);
        expect(call.peerReconnecting, isTrue, reason: 'the grace runs on');

        await call.peerGraceLapseForTest();
        expect(
          call.stage,
          CallStage.ended,
          reason: 'bounded, whatever the SFU said',
        );
      },
    );

    test(
      'a peer who really returns resumes once their presence holds',
      () async {
        final (call, calls, _) = await connectedCall();

        calls.remotePresent = false;
        await calls.participantsBecome([calls.client.deviceID!]);
        expect(call.peerReconnecting, isTrue);

        calls.remotePresent = true;
        await calls.participantsBecome([calls.client.deviceID!]);
        expect(call.peerReconnecting, isTrue, reason: 'not yet believed');

        // Still there when we look again, past the confirmation window.
        await call.confirmPeerReturnForTest();

        expect(call.peerReconnecting, isFalse);
        expect(call.stage, CallStage.connected);
        expect(
          trace.steps.where((s) => s == 'capture.start').length,
          greaterThan(1),
          reason: 'recording resumes for the resumed conversation',
        );
      },
    );

    test(
      'a peer the room says has LEFT is gone, whatever the SFU lists',
      () async {
        // The device failure. LiveKit keeps a departed participant for its
        // departure timeout and re-lists them when OUR connection reconnects;
        // on the phone the list then never dropped them again, and the call
        // stayed open for good with a live microphone. The room's retraction
        // is the authority the SFU cannot override -- and because a
        // retraction IS the other person ending the call, it ends here at
        // once rather than promising a reconnection nobody will make.
        final (call, calls, _) = await connectedCall();

        // A tick while they are genuinely here: their membership is SEEN, so
        // its later absence means something (the transition rule -- room
        // state lags a join, and "not synced yet" must never read as "left").
        await call.tickReelectionForTest();

        calls.peerMembershipPresent = false;
        await call.tickReelectionForTest();

        expect(call.stage, CallStage.ended);
        expect(
          call.peerReconnecting,
          isFalse,
          reason: 'no window is held open for a call they ended',
        );
        expect(call.hadPeer, isTrue);
      },
    );

    test('hanging up during the grace ends it immediately', () async {
      final (call, calls, _) = await connectedCall();

      calls.remotePresent = false;
      await calls.participantsBecome([calls.client.deviceID!]);
      expect(call.peerReconnecting, isTrue);

      await call.hangUp();

      expect(call.stage, CallStage.ended);
      expect(call.peerReconnecting, isFalse, reason: 'the wait died with it');
    });

    test('a peer who has not answered yet does not end it', () async {
      // Their absence only means the call is over if they were ever there.
      final (call, calls, _, _) = await build();
      calls.devicesInCall = [calls.client.deviceID!];
      calls.remotePresent = false;
      await call.start(roomStub(calls.client), video: false);

      await calls.participantsBecome([calls.client.deviceID!]);

      expect(call.stage, CallStage.connected, reason: 'still ringing out');
      expect(call.peerReconnecting, isFalse, reason: 'grace is post-answer');
    });

    test('a peer who crashes without a leave event gets the same grace', () async {
      // A membership lapses on a timer, not an event, so a crashed peer fires no
      // participant change. The periodic re-check is what notices they are gone;
      // a crash IS the case most worth a grace, since their app may relaunch.
      final (call, calls, _) = await connectedCall();

      // The peer's membership expires; NO participant event fires.
      calls.remotePresent = false;
      await call.tickReelectionForTest();

      expect(
        call.peerReconnecting,
        isTrue,
        reason: 'the check armed the grace',
      );
      await call.peerGraceLapseForTest();
      expect(call.stage, CallStage.ended);
    });

    test('our own connection gone for good still ends it at once', () async {
      // The grace is for THEIR absence over OUR healthy connection. With our
      // own session dead and not recovering there is nothing to wait in.
      final (call, calls, _) = await connectedCall();

      calls.roster!.connected = false;
      calls.roster!.recovering = false;
      calls.remotePresent = false;
      await calls.participantsBecome([calls.client.deviceID!]);

      expect(call.stage, CallStage.ended);
      expect(call.peerReconnecting, isFalse);
    });
  });

  group('the background-survival service', () {
    Future<(ActiveCall, FakeCalls, FakeForeground, FakeMedia)> withForeground({
      bool startReturns = true,
    }) async {
      final calls = FakeCalls(await bareClient(), trace);
      final media = FakeMedia(trace, hasTrack: true);
      final fgs = FakeForeground(trace, startReturns: startReturns);
      final roster = FakeRoster(
        room: media.room,
        myUserId: calls.client.userID ?? '',
        trace: trace,
      );
      media.fakeRoster = roster;
      calls.roster = roster;
      final call = ActiveCall(
        calls: calls,
        media: media,
        capture: FakeCapture(trace),
        foreground: fgs,
      );
      return (call, calls, fgs, media);
    }

    // The leak this pins shut: the start is fired unawaited, so a hangup can
    // land while the platform is still answering. Teardown read the claim as
    // false, skipped the stop, and the ongoing-call service outlived the call.
    test('a start that lands after teardown stops itself', () async {
      final (call, calls, fgs, _) = await withForeground();
      calls.devicesInCall = [calls.client.deviceID!];
      calls.remotePresent = true;
      fgs.holdStart = Completer<void>();

      await call.start(roomStub(calls.client), video: false);
      await call.hangUp();
      expect(
        trace.steps,
        isNot(contains(startsWith('fgs.stop'))),
        reason: 'nothing has claimed the service yet',
      );

      fgs.holdStart!.complete();
      await pumpEventQueue();
      expect(
        trace.steps,
        contains(startsWith('fgs.stop')),
        reason: 'the late start must take itself down',
      );
    });

    // `startForegroundService` answers before Android runs the service's own
    // start command, so a success there means "asked for", not "running". A
    // refused promotion stops the service, and the call used to go into the
    // background believing it was protected by something already gone.
    // The instruction has to name the call that issued it. The hop from Dart
    // to the platform is a queue: a camera update or a stop sent by a call
    // that has ended can arrive after the NEXT call has started, and an
    // unstamped one was then applied to that call -- stripping the camera
    // type from a live video call, or stopping a service it had just been
    // told it owned.
    test('every instruction carries the claim its start was given', () async {
      final (call, calls, fgs, _) = await withForeground();
      calls.devicesInCall = [calls.client.deviceID!];
      calls.remotePresent = true;
      await call.start(roomStub(calls.client), video: false);
      final issued = fgs.lastGeneration;
      expect(issued, isNot(0), reason: 'the platform accepted the service');

      await call.setForegroundCamera(true);
      await call.hangUp();

      expect(trace.steps, contains('fgs.camera(true, gen: $issued)'));
      expect(trace.steps, contains('fgs.stop(gen: $issued)'));
    });

    test('a refused promotion gives the claim back', () async {
      final (call, calls, fgs, _) = await withForeground();
      calls.devicesInCall = [calls.client.deviceID!];
      calls.remotePresent = true;
      await call.start(roomStub(calls.client), video: false);
      expect(trace.steps, contains('fgs.start(video: false)'));

      // The platform reports, after the fact, that it never came up -- and
      // says no again when asked. Nothing is running, so teardown has nothing
      // to stop, and stopping anyway could take down a service another call
      // legitimately owns.
      fgs.startReturns = false;
      call.foregroundRefused();
      await pumpEventQueue();
      await call.hangUp();

      expect(trace.steps, isNot(contains(startsWith('fgs.stop'))));
    });

    test('a refusal whose retry succeeds is stopped like any other', () async {
      final (call, calls, fgs, _) = await withForeground();
      calls.devicesInCall = [calls.client.deviceID!];
      calls.remotePresent = true;
      await call.start(roomStub(calls.client), video: false);

      // The retry comes up. The claim is real again, so teardown owes the
      // platform a stop -- and it must carry the generation the RETRY was
      // given, not the one the refused attempt held.
      call.foregroundRefused();
      await pumpEventQueue();
      final retried = fgs.lastGeneration;
      await call.hangUp();

      expect(trace.steps, contains('fgs.stop(gen: $retried)'));
    });

    test('a refusal mid-call asks again, once', () async {
      // The platform answers start() before it runs the service, so a refusal
      // can land at any second of the call -- including long after the one
      // checkpoint that used to be the only retry. A call refused at second
      // thirty went into a pocket believing it was protected.
      final (call, calls, fgs, _) = await withForeground();
      calls.devicesInCall = [calls.client.deviceID!];
      calls.remotePresent = true;
      await call.start(roomStub(calls.client), video: false);
      final startsAfterJoin = trace.steps
          .where((s) => s.startsWith('fgs.start'))
          .length;

      call.foregroundRefused();
      await pumpEventQueue();
      expect(
        trace.steps.where((s) => s.startsWith('fgs.start')).length,
        startsAfterJoin + 1,
        reason: 'the refusal was not answered with another attempt',
      );

      // And only once: a refusal from the background will not have changed
      // its mind a millisecond later, and a loop is a battery drain.
      call.foregroundRefused();
      await pumpEventQueue();
      expect(
        trace.steps.where((s) => s.startsWith('fgs.start')).length,
        startsAfterJoin + 1,
      );
      await call.hangUp();
    });

    test('starts before anything is awaited, and stops in teardown', () async {
      final (call, calls, _, _) = await withForeground();
      calls.devicesInCall = [calls.client.deviceID!];
      calls.remotePresent = true;
      await call.start(roomStub(calls.client), video: false);

      final startAt = trace.steps.indexOf('fgs.start(video: false)');
      final joinAt = trace.steps.indexOf('join');
      expect(startAt, isNot(-1));
      expect(
        startAt,
        lessThan(joinAt),
        reason:
            'the earliest guaranteed-foreground moment is before the '
            'first network await, or Android may already consider us '
            'background',
      );

      await call.hangUp();
      expect(trace.steps, contains(startsWith('fgs.stop')));
    });

    test('a failed call still stops the service', () async {
      final (call, calls, _, _) = await withForeground();
      calls.devicesInCall = [calls.client.deviceID!];
      calls.joinError = StateError('no focus');
      await call.start(roomStub(calls.client), video: false);
      expect(call.stage, CallStage.failed);
      expect(
        trace.steps,
        contains(startsWith('fgs.stop')),
        reason: 'every teardown path converges in _unwind',
      );
    });

    /// Every attempt the platform has been asked for, in the order it was
    /// asked -- the entry start and any retry read the same way.
    int startsAsked() =>
        trace.steps.where((s) => s == 'fgs.start(video: false)').length;

    test('a refused start is retried once the microphone is live', () async {
      // The service cannot run before the microphone permission exists; the
      // microphone publishing IS the proof the dialog was answered.
      final (call, calls, fgs, _) = await withForeground(startReturns: false);
      calls.devicesInCall = [calls.client.deviceID!];
      calls.remotePresent = true;
      await call.start(roomStub(calls.client), video: false);
      expect(
        startsAsked(),
        2,
        reason: 'the entry attempt plus the retry the grant paid for',
      );
      await call.hangUp();
    });

    // The item this closes: the first call's service gets one legal window,
    // and it was being spent on the steps BETWEEN the grant and the end of
    // connect -- the camera, its own permission dialog, another round trip.
    // The learner answering the microphone prompt has often left the app by
    // then, and Android refuses a start from the background.
    test('connect finishing is not what pays for the retry', () async {
      final (call, calls, _, media) = await withForeground(startReturns: false);
      calls.devicesInCall = [calls.client.deviceID!];
      calls.remotePresent = true;
      // A connect that comes up without ever reaching the microphone
      // announcement. Everything else about the call is unchanged, and it
      // still returns perfectly well.
      media.announcesMicrophone = false;

      await call.start(roomStub(calls.client), video: false);

      expect(
        startsAsked(),
        1,
        reason: 'only the grant may spend the retry, never connect returning',
      );
      await call.hangUp();
    });

    test(
      'a grant landing while the first start is still out is not lost',
      () async {
        // The entry start is fired unawaited before the join, so the platform can
        // still be answering it when the microphone comes up. Read through that
        // window the flag says nothing is owed -- of a start that is about to
        // come back refused -- and the call would keep its retry forever.
        final (call, calls, fgs, _) = await withForeground(startReturns: false);
        calls.devicesInCall = [calls.client.deviceID!];
        calls.remotePresent = true;
        fgs.holdStart = Completer<void>();

        await call.start(roomStub(calls.client), video: false);
        expect(startsAsked(), 1, reason: 'the platform has not answered yet');

        fgs.holdStart!.complete();
        await pumpEventQueue();

        expect(
          startsAsked(),
          2,
          reason: 'the refusal arrived after the grant, and still owes a retry',
        );
        await call.hangUp();
      },
    );

    test('a refusal landing on a retry already in flight adds nothing', () async {
      // The refusal callback describes the ENTRY start, and it can arrive while
      // the grant's own retry is still in the platform's hands. Both would then
      // be answering the same debt, and the call would have two starts out at
      // once for one permission that was granted once.
      final (call, calls, fgs, media) = await withForeground(
        startReturns: false,
      );
      calls.devicesInCall = [calls.client.deviceID!];
      calls.remotePresent = true;
      final connecting = Completer<void>();
      media.beforeConnect = connecting.future;

      final starting = call.start(roomStub(calls.client), video: false);
      await pumpEventQueue();
      expect(startsAsked(), 1, reason: 'the entry attempt, already refused');

      // The grant lands and its retry is left with the platform, unanswered.
      fgs.holdStart = Completer<void>();
      connecting.complete();
      await starting;
      expect(startsAsked(), 2, reason: 'the grant paid for the retry');

      call.foregroundRefused();
      await pumpEventQueue();
      fgs.holdStart!.complete();
      await pumpEventQueue();

      expect(
        startsAsked(),
        2,
        reason: 'the debt was already being paid when the refusal arrived',
      );
      await call.hangUp();
    });

    test('a call that is ending is not worth a retry', () async {
      // The grant lands inside connect, and a hangup lands there routinely. A
      // service started for a call already coming down is one nothing is left
      // to stop -- the late-start reconcile would take it back off the platform
      // again, and troubling the platform at all is the thing to skip.
      final (call, calls, _, media) = await withForeground(startReturns: false);
      calls.devicesInCall = [calls.client.deviceID!];
      calls.remotePresent = true;
      final connecting = Completer<void>();
      media.beforeConnect = connecting.future;

      final starting = call.start(roomStub(calls.client), video: false);
      await pumpEventQueue();
      await call.hangUp();
      connecting.complete();
      await starting;
      await pumpEventQueue();

      expect(
        startsAsked(),
        1,
        reason: 'the grant arrived for a call that no longer wanted it',
      );
      expect(
        trace.steps,
        isNot(contains(startsWith('fgs.stop'))),
        reason: 'and nothing was started for teardown to take back',
      );
    });

    // #410: the first call's one legal window. The grant is answered in a
    // system dialog, and a learner who leaves the app from it -- or in the
    // moments after it -- has the retry refused from the background. Coming
    // back to the app is the next moment a start is legal again, and the call
    // is still unprotected; it has to ask then, not never.
    test('returning to the app pays a debt the grant could not', () async {
      final (call, calls, fgs, _) = await withForeground(startReturns: false);
      calls.devicesInCall = [calls.client.deviceID!];
      calls.remotePresent = true;
      await call.start(roomStub(calls.client), video: false);
      expect(startsAsked(), 2, reason: 'the entry attempt plus the grant');

      // Back on screen, now with the platform willing.
      fgs.startReturns = true;
      call.appResumed();
      await pumpEventQueue();
      expect(startsAsked(), 3, reason: 'the return to the app asked again');

      final claimed = fgs.lastGeneration;
      expect(claimed, isNot(0));
      await call.hangUp();
      expect(
        trace.steps,
        contains('fgs.stop(gen: $claimed)'),
        reason: 'the service the return started is the call\'s to stop',
      );
    });

    test('a start refused by a throw is still owed', () async {
      // Android 12+ refuses a background start by THROWING out of
      // startForegroundService, not by answering zero. The grant's retry had
      // already spent the debt before asking, so a throw used to leave the call
      // owing nothing -- unprotected for the rest of the call, however often
      // the learner came back to the app.
      final (call, calls, fgs, media) = await withForeground(
        startReturns: false,
      );
      calls.devicesInCall = [calls.client.deviceID!];
      calls.remotePresent = true;
      final connecting = Completer<void>();
      media.beforeConnect = connecting.future;

      final starting = call.start(roomStub(calls.client), video: false);
      await pumpEventQueue();
      expect(startsAsked(), 1, reason: 'the entry attempt, refused');

      // The learner left during the dialog; the grant's retry throws.
      fgs.startThrows = PlatformException(
        code: 'error',
        message: 'ForegroundServiceStartNotAllowedException',
      );
      connecting.complete();
      await starting;
      await pumpEventQueue();
      expect(startsAsked(), 2, reason: 'the grant still asked');

      fgs.startThrows = null;
      fgs.startReturns = true;
      call.appResumed();
      await pumpEventQueue();
      expect(
        startsAsked(),
        3,
        reason: 'a thrown refusal is a refusal, and the debt stands',
      );
      await call.hangUp();
      expect(trace.steps, contains('fgs.stop(gen: ${fgs.lastGeneration})'));
    });

    test('returning to the app asks nothing of a protected call', () async {
      final (call, calls, _, _) = await withForeground();
      calls.devicesInCall = [calls.client.deviceID!];
      calls.remotePresent = true;
      await call.start(roomStub(calls.client), video: false);
      expect(startsAsked(), 1);

      call.appResumed();
      call.appResumed();
      await pumpEventQueue();
      expect(startsAsked(), 1, reason: 'nothing was owed');
      await call.hangUp();
    });

    test('returning to the app after hanging up asks nothing', () async {
      final (call, calls, _, _) = await withForeground(startReturns: false);
      calls.devicesInCall = [calls.client.deviceID!];
      calls.remotePresent = true;
      await call.start(roomStub(calls.client), video: false);
      final before = startsAsked();
      await call.hangUp();

      call.appResumed();
      await pumpEventQueue();
      expect(
        startsAsked(),
        before,
        reason: 'a service for a call that is over has nobody to stop it',
      );
    });

    test(
      'returning to the app before the call asked anything is quiet',
      () async {
        // A call the account will refuse never touched the service and owes it
        // nothing; a resume must not invent a first attempt for it.
        final (call, calls, _, _) = await withForeground();
        calls.busy = true;
        calls.joinError = const AlreadyInACall();
        calls.devicesInCall = [calls.client.deviceID!];
        await call.start(roomStub(calls.client), video: false);
        call.appResumed();
        await pumpEventQueue();
        expect(trace.steps.where((s) => s.startsWith('fgs.start')), isEmpty);
        call.dispose();
        await pumpEventQueue();
      },
    );

    test('a start the account will refuse never touches the service', () async {
      // The service is the LIVE call's; a second start is about to be
      // refused with AlreadyInACall, and firing the service first would
      // overwrite the standing call's notification with this one's name.
      final (call, calls, _, _) = await withForeground();
      calls.busy = true;
      calls.joinError = const AlreadyInACall();
      calls.devicesInCall = [calls.client.deviceID!];
      await call.start(roomStub(calls.client), video: false);
      expect(call.stage, CallStage.failed);
      expect(trace.steps.where((s) => s.startsWith('fgs.start')), isEmpty);

      // And its teardown must not stop the LIVE call's service either: it
      // never claimed the service, so it has no claim to end.
      call.dispose();
      await pumpEventQueue();
      expect(trace.steps, isNot(contains(startsWith('fgs.stop'))));
    });

    test('a call started with video escalates the service type', () async {
      final (call, calls, _, _) = await withForeground();
      calls.devicesInCall = [calls.client.deviceID!];
      calls.remotePresent = true;
      await call.start(roomStub(calls.client), video: true);
      expect(
        trace.steps,
        contains(startsWith('fgs.camera(true')),
        reason: 'site (a): the camera opened inside connect',
      );
      await call.hangUp();
    });
  });

  group('returning to a call after a reload', () {
    test('a rejoin never rings and never announces a new call', () async {
      final (call, calls, _, _) = await build();
      calls.devicesInCall = [calls.client.deviceID!];
      // The peer is still on the call the reload interrupted.
      calls.remotePresent = true;

      await call.start(
        roomStub(calls.client),
        video: false,
        rejoinAnchor: r'$original-membership',
      );

      expect(call.stage, CallStage.connected);
      expect(trace.steps, isNot(contains('ring')), reason: 'never rings');
      // It DOES announce. Announcing is how the returning process enters the
      // RTC session, which owns the membership refresh and the delayed leave;
      // without it the dead process's delayed leave still fires and the other
      // side hangs up on a call that is live. What makes it a rejoin rather
      // than a new call is that it does not ring and did not place anything.
      expect(trace.steps, contains('announce'));
      expect(call.placedCall, isFalse);
      // The call keeps the IDENTITY it already had -- the membership written
      // when it was first joined -- while the membership that is live is the
      // fresh one, because that is the one whose refresh and delayed leave
      // the returning process owns. Conflating the two either splits one call
      // into two records or leaves nobody renewing the membership.
      expect(call.callAnchorId, r'$original-membership');
      expect(call.membershipEventId, r'$membership');
      expect(call.rejoinedCall, isTrue);
    });

    test('an empty room at rejoin does not read as placing a call', () async {
      // The peer may have dropped in the same window. An empty roster used to
      // be the definition of "placing" — a rejoin ringing the peer for their
      // own call's past is the failure this pins against.
      final (call, calls, _, _) = await build();
      calls.devicesInCall = [calls.client.deviceID!];
      calls.remotePresent = false;

      await call.start(
        roomStub(calls.client),
        video: false,
        rejoinAnchor: r'$original-membership',
      );

      expect(call.placedCall, isFalse);
      expect(
        trace.steps,
        isNot(contains('ring')),
        reason: 'the empty roster must not turn a rejoin into a new call',
      );
    });

    // The crashed-device case. Our membership was not retracted by us -- the
    // SERVER did it, when the delayed leave it was holding ran out -- so the
    // anchor the breadcrumb points at is gone. Rejoining on it published
    // nothing, and the other side, which reads an empty list as a departure,
    // sat out its grace and hung up on somebody who was right there.
    test('a rejoin whose membership the server already retracted announces '
        'itself again', () async {
      final (call, calls, _, _) = await build();
      calls.devicesInCall = [calls.client.deviceID!];
      calls.remotePresent = true;
      calls.anchorStillCurrent = false;

      await call.start(
        roomStub(calls.client),
        video: false,
        rejoinAnchor: r'$original-membership',
        rejoinSince: DateTime.now().subtract(const Duration(minutes: 2)),
      );

      expect(trace.steps, contains('announce'));
      expect(trace.steps, isNot(contains('ring')), reason: 'still a rejoin');
      expect(
        call.callStartedAt!.isBefore(
          DateTime.now().subtract(const Duration(seconds: 90)),
        ),
        isTrue,
        reason: 'the clock still continues the call it returned to',
      );
    });

    test('a peer who never comes back means a quiet leave', () async {
      final (call, calls, _, _) = await build();
      calls.devicesInCall = [calls.client.deviceID!];
      calls.remotePresent = false;

      await call.start(
        roomStub(calls.client),
        video: false,
        rejoinAnchor: r'$original-membership',
      );
      expect(call.stage, CallStage.connected, reason: 'joined, waiting');

      // The bounded wait lapses with the roster still empty.
      await call.waitForPeerTimeoutForTest();

      expect(call.stage, CallStage.ended);
      expect(call.hadPeer, isFalse, reason: 'nobody was ever on this rejoin');
      expect(trace.steps, contains('retract'), reason: 'left cleanly');
    });

    test('the peer arriving during the wait resumes the call', () async {
      final (call, calls, _, _) = await build();
      calls.devicesInCall = [calls.client.deviceID!];
      calls.remotePresent = false;

      await call.start(
        roomStub(calls.client),
        video: false,
        rejoinAnchor: r'$original-membership',
      );

      calls.remotePresent = true;
      await calls.participantsBecome([calls.client.deviceID!]);

      expect(call.hadPeer, isTrue);
      expect(call.stage, CallStage.connected);
      expect(trace.steps, contains('capture.start'), reason: 'recording again');
    });
  });

  group('when the other person declines', () {
    test('the caller stops ringing and is told why', () async {
      // Ringing at someone who has already said no is what every other calling
      // app avoids, and leaving the caller to wonder is the other half of it.
      final (call, calls, _, _) = await build();
      calls.devicesInCall = [calls.client.deviceID!];
      calls.remotePresent = false;
      await call.start(roomStub(calls.client), video: false);
      expect(call.stage, CallStage.connected);

      await calls.peerDeclines();
      // A decline waits a moment to see whether somebody answers on another of
      // their devices. Nobody does here, so it stands.
      await call.declineTimeoutForTest();

      expect(call.stage, CallStage.declined);
      expect(call.wasDeclined, isTrue);
      expect(trace.steps, contains('retract'));
    });

    test('loses to somebody answering on their other device', () async {
      // A phone and a laptop both ring. Turning it down on one while answering
      // on the other sends a decline that can reach us before the answer does —
      // the decline is a timeline event, the answer is a join the SFU has to
      // report. Acted on at once, it hung up a call that had just been
      // answered and wrote it down as turned down.
      final (call, calls, _, _) = await build();
      calls.devicesInCall = [calls.client.deviceID!];
      await call.start(roomStub(calls.client), video: false);

      await calls.peerDeclines();
      // They answer inside the window the decline is waiting out.
      calls.remotePresent = true;
      await pumpEventQueue();
      await call.declineTimeoutForTest();

      expect(call.wasDeclined, isFalse);
      expect(call.stage, isNot(CallStage.declined));
      expect(call.hadPeer, isTrue);
    });

    test('landing as the call gives up is still a decline', () async {
      // The wait a decline serves can be overtaken by the call ending on its
      // own. Only the WAIT is abandoned then, not the fact: written as nobody
      // answering, it says the learner was ignored when they were turned down.
      final (call, calls, _, _) = await build();
      calls.devicesInCall = [calls.client.deviceID!];
      await call.start(roomStub(calls.client), video: false);

      await calls.peerDeclines();
      // Nobody answers, and the call gives up while the decline is still
      // waiting to see whether anyone would.
      await call.waitForPeerTimeoutForTest();

      expect(call.wasDeclined, isTrue);
      expect(call.stage, CallStage.declined);
    });

    test('a decline after they answered is ignored', () async {
      // They are in the call. A stray decline event must not end a conversation
      // that is actually happening.
      final (call, calls, _, _) = await build();
      calls.devicesInCall = [calls.client.deviceID!];
      calls.remotePresent = true;
      await call.start(roomStub(calls.client), video: false);

      await calls.peerDeclines();

      expect(call.stage, CallStage.connected);
      expect(call.wasDeclined, isFalse);
    });
  });

  group('when nobody is on the other end', () {
    test('the call gives up rather than waiting forever', () async {
      // Covers a callee who never answers and a caller who gave up moments
      // before this device joined. Either leaves a learner in an open call,
      // with an open microphone, and nobody there.
      final (call, calls, _, _) = await build();
      calls.devicesInCall = [calls.client.deviceID!];
      calls.remotePresent = false;
      await call.start(roomStub(calls.client), video: false);

      expect(call.stage, CallStage.connected, reason: 'still ringing out');
      await call.waitForPeerTimeoutForTest();

      expect(call.stage, CallStage.ended);
      expect(trace.steps, contains('retract'));
    });

    test('an unanswered call is not treated as a conversation', () async {
      // Reaching the SFU is not a call. Writing one would put a conversation in
      // the timeline that never happened and credit talking to nobody.
      final (call, calls, _, _) = await build();
      calls.devicesInCall = [calls.client.deviceID!];
      calls.remotePresent = false;
      await call.start(roomStub(calls.client), video: false);

      expect(call.stage, CallStage.connected);
      expect(call.hadPeer, isFalse, reason: 'nobody answered');
    });

    test('answering makes it a conversation, and says so', () async {
      final (call, calls, _, _) = await build();
      calls.devicesInCall = [calls.client.deviceID!];
      calls.remotePresent = false;
      await call.start(roomStub(calls.client), video: false);

      var notified = 0;
      call.addListener(() => notified++);

      calls.remotePresent = true;
      await calls.participantsBecome([calls.client.deviceID!]);

      expect(call.hadPeer, isTrue);
      expect(
        notified,
        greaterThan(0),
        reason: 'the stage does not change, so the screen must be told',
      );
    });

    test('answering in time stops the giving up', () async {
      final (call, calls, _, _) = await build();
      calls.devicesInCall = [calls.client.deviceID!];
      calls.remotePresent = false;
      await call.start(roomStub(calls.client), video: false);

      calls.remotePresent = true;
      await calls.participantsBecome([calls.client.deviceID!]);
      await call.waitForPeerTimeoutForTest();

      expect(call.stage, CallStage.connected, reason: 'they answered');
    });
  });
}
