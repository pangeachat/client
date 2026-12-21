import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart' show SchedulerPhase;

import 'package:collection/collection.dart';
import 'package:matrix/matrix.dart' as matrix;
import 'package:pangea_call_capture/pangea_call_capture.dart';

import 'package:fluffychat/features/navigation/workspace_nav.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/routes/chat/calls/call_breadcrumb.dart';
import 'package:fluffychat/routes/chat/calls/call_notification.dart';
import 'package:fluffychat/routes/chat/calls/call_quick_replies.dart';
import 'package:fluffychat/routes/chat/calls/call_service.dart';
import 'package:fluffychat/routes/chat/calls/call_session.dart' as call_ui;
import 'package:fluffychat/routes/chat/calls/ios_call_screen.dart';
import 'package:fluffychat/routes/chat/calls/ring_player.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:fluffychat/widgets/avatar.dart';
import 'package:fluffychat/widgets/fluffy_chat_app.dart';
import 'package:fluffychat/widgets/matrix.dart';

/// Announces a call arriving for this account, wherever the learner happens to
/// be in the app.
///
/// Wraps the app rather than living on the chat screen: a call is worth
/// interrupting whatever someone is doing, and a learner reading a different
/// conversation would otherwise never know they were being called.
// The matrix import above is deliberately one line and carries no `show`
// clause. `dart format` wraps a longer form across three lines, and
// `import_sorter` -- which CI runs with --exit-if-changed -- cannot parse a
// wrapped import, nor a comment sitting inside the import block: it exits 1
// having printed nothing at all, which is a miserable thing to debug. Every
// use here is qualified through the alias, so the clause bought nothing.
class IncomingCallBanner extends StatefulWidget {
  /// Nullable because the router supplies it, and it is null before the first
  /// route resolves.
  final Widget? child;

  /// Tests hand in a player with a fake sound; the app builds the real one.
  final RingPlayer? ringPlayerOverride;

  /// Tests hand in a stand-in for the iOS call screen, which is then heard on
  /// any platform; the app uses the real one, on iOS only.
  final IosCallScreen? callScreenOverride;

  const IncomingCallBanner({
    required this.child,
    this.ringPlayerOverride,
    this.callScreenOverride,
    super.key,
  });

  /// Drops remembered declines that can no longer change an outcome.
  ///
  /// The bound is [CallNotification.maxLifetime] rather than a number chosen
  /// here: past it `shouldRing` rejects the notification as expired anyway, so
  /// the entry can only take up room. Static and pure so the expiry rule can
  /// be tested without a clock to inject.
  @visibleForTesting
  static void pruneDeclines(Map<String, DateTime> seen, DateTime now) =>
      seen.removeWhere(
        (_, at) => now.difference(at) > CallNotification.maxLifetime,
      );

  @override
  State<IncomingCallBanner> createState() => _IncomingCallBannerState();
}

/// One account's ring subscriptions, and the service they were made on.
///
/// Held together because they are cancelled together, and because the service
/// kept here is the ONE that may act on a ring this account delivered. Reading
/// it from here rather than resolving it later by name is what keeps a call to
/// one account from being answered, declined or watched as another.
class _AccountRings {
  final CallService service;
  final StreamSubscription<IncomingCallNotification> rings;
  final StreamSubscription<matrix.Event> declines;

  _AccountRings({
    required this.service,
    required this.rings,
    required this.declines,
  });

  Future<void> cancel() async {
    await rings.cancel();
    await declines.cancel();
  }
}

class _IncomingCallBannerState extends State<IncomingCallBanner>
    with WidgetsBindingObserver {
  /// The one hand that touches the ring sound. Injected in tests.
  late final RingPlayer _ringPlayer = widget.ringPlayerOverride ?? RingPlayer();

  /// Ring subscriptions for EVERY logged-in account, keyed by the [Client]
  /// OBJECT.
  ///
  /// Keyed by object rather than by name deliberately. `Client` declares no
  /// `operator ==`, so this is an identity map: an account that signs out and
  /// one that signs back in are simply different keys, and no name can be
  /// reused, shadowed, or fall back to whichever account happens to be active.
  /// A name-keyed map is what made a call to a second account answerable as
  /// the first.
  final Map<matrix.Client, _AccountRings> _accounts = {};

  /// Every startup ring-replay the app runs, in one chain.
  ///
  /// `ringsMissed()` loads a timeline per direct chat, and reconciles can
  /// overlap — two accounts logging in a frame apart give two passes. Chaining
  /// every scan onto one future means at most one is ever in flight, so the
  /// cost stays at one account's worth of reads however many accounts arrive
  /// at once.
  Future<void> _replays = Future.value();

  StreamSubscription<matrix.StrippedStateEvent>? _callerGone;
  CallService? _service;
  Timer? _stillRinging;
  IncomingCallNotification? _ringing;

  /// A call this device was on before a reload, offered back to the learner.
  ///
  /// Held on [MatrixState] rather than here: this State can be re-created
  /// around the app (locale, lock, theme rebuilds), and widget-local offer
  /// state died invisible in a detached instance while another rendered.
  ValueNotifier<RejoinOffer?>? _rejoinStore;

  RejoinOffer? get _rejoin => _rejoinStore?.value;
  set _rejoin(RejoinOffer? value) => _rejoinStore?.value = value;

  /// Watched so a call starting ANYWHERE clears the rejoin offer: the join
  /// claim is one-per-account, so whatever started owns it now.
  ValueNotifier<Object?>? _activeCall;

  String? _listeningTo;

  /// The ONLY assignment to [_ringing], so the ring sound can never disagree
  /// with the prompt on screen: the loop starts when a ring shows, restarts
  /// when a redial replaces it, and stops on EVERY way a prompt goes --
  /// dismissal, decline, answer, lifetime, caller-gone, account switch, and
  /// a rejoin offer taking the same room. A test greps this file for direct
  /// assignments; this setter must stay the only one.
  void _showRing(IncomingCallNotification? ring) {
    final previous = _ringing;
    _ringing = ring;
    if (ring != null) {
      // The iOS call screen rings for a ring it shows. Two rings for one call
      // is what this avoids.
      if (!_onCallScreen.containsKey(ring.event.eventId)) {
        _ringPlayer.play(ring.event.eventId, asset: 'sounds/phone.ogg');
      }
      _takeOverRing(ring);
      // A redial replaces the ring it redials, on the call screen too.
      if (previous != null && previous.event.eventId != ring.event.eventId) {
        _leaveCallScreen(previous);
      }
    } else if (previous != null) {
      _ringPlayer.stop(previous.event.eventId);
      _leaveCallScreen(previous);
    }
  }

  /// Rings the iOS call screen is showing, by ring event id, with the call
  /// screen's id for each.
  ///
  /// On iOS the call screen is the ring, open app or not, so this prompt
  /// stands aside for these: no card and no sound. It goes on deciding and
  /// watching them exactly as it does any other ring, and ends the call screen
  /// when it puts one away.
  final Map<String, String> _onCallScreen = {};

  /// The account each ring on the call screen is for, kept syncing until the
  /// ring is off it: with the app in the background, sync is how this hears
  /// the caller hang up.
  final Map<String, matrix.Client> _ringAccounts = {};

  void _keepSyncingFor(CallScreenRing ring, matrix.Client account) {
    _ringAccounts[ring.eventId] = account;
    (_ringSync = Matrix.of(context)).keepSyncingForRing(account, ringing: true);
  }

  /// Kept, because a ring can come off the call screen during [dispose].
  MatrixState? _ringSync;

  String? _takeOffCallScreen(String eventId) {
    final account = _ringAccounts.remove(eventId);
    if (account != null) {
      _ringSync?.keepSyncingForRing(
        account,
        ringing: _ringAccounts.containsValue(account),
      );
    }
    return _onCallScreen.remove(eventId);
  }

  /// The call screen's id for a ring answered there, held until the call it
  /// became ends, and the call screen with it.
  String? _answeredOnCallScreen;

  /// The call a call-screen answer became, watched for failing: a failed call
  /// stays up in the app until it is dismissed, but on a locked phone nobody
  /// sees it, and the call screen would go on showing a call that is not
  /// happening.
  call_ui.CallSession? _callScreenCall;

  void _watchCallScreenCall(call_ui.CallSession? call) {
    _callScreenCall?.removeListener(_onCallScreenCallChanged);
    _callScreenCall = call;
    call?.addListener(_onCallScreenCallChanged);
  }

  void _onCallScreenCallChanged() {
    final answered = _answeredOnCallScreen;
    final call = _callScreenCall;
    if (call == null || !call.isFailed || answered == null) return;
    _answeredOnCallScreen = null;
    _watchCallScreenCall(null);
    _endCallScreen(answered, CallScreenEndReason.failed);
    unawaited(_tellIfMicrophoneOff(call));
  }

  /// A call that failed because the microphone is off: the learner is told
  /// how to turn it on. Nothing is sent to the caller: their ring runs out and
  /// becomes a missed call.
  Future<void> _tellIfMicrophoneOff(call_ui.CallSession call) async {
    final eventId = call.notificationEventId;
    if (eventId == null) return;
    try {
      if (await _callScreen.microphoneAllowed()) return;
      await _tellMicrophoneOff(
        account: call.room.client.clientName,
        roomId: call.room.id,
        eventId: eventId,
      );
    } catch (e, s) {
      ErrorHandler.logError(e: e, s: s, data: {});
    }
  }

  Future<void> _tellMicrophoneOff({
    required String account,
    required String roomId,
    required String eventId,
  }) async {
    if (!mounted) return;
    await _callScreen.tellMicrophoneOff(
      L10n.of(context),
      account: account,
      roomId: roomId,
      eventId: eventId,
    );
  }

  /// Rings the call screen refused to answer because iOS had never asked for
  /// the microphone, while the ring was still being read. Like
  /// [_chosenOnCallScreen], kept only for rings in [_readingOnCallScreen].
  final Set<String> _refusedOnCallScreen = {};

  /// The learner answered on the call screen, but iOS has never asked for the
  /// microphone and could not ask with the app out of sight, so the call
  /// screen refused the answer and ended (see `AppDelegate.swift`). The
  /// notification asks once the app is open, and the ring stays up in the app
  /// so they can still answer it there. Nothing is sent to the caller.
  void _onAnswerWithoutMicrophone(CallScreenRing screenRing) {
    unawaited(
      _tellMicrophoneOff(
        account: screenRing.account,
        roomId: screenRing.roomId,
        eventId: screenRing.eventId,
      ).catchError((Object e, StackTrace s) {
        ErrorHandler.logError(e: e, s: s, data: {});
      }),
    );
    // Decided from the read, not the card: sync can put the ring up in the
    // app before the call screen's own read is done.
    if (_readingOnCallScreen.contains(screenRing.eventId)) {
      // [_onCallScreenRing] hands it over once the read is done.
      _refusedOnCallScreen.add(screenRing.eventId);
      return;
    }
    // Otherwise up in the app already, or gone with nothing left to answer.
    if (_onCallScreen.containsKey(screenRing.eventId)) {
      _handRingToApp(screenRing.eventId);
    }
  }

  /// Shows a ring the call screen no longer shows on the in-app prompt.
  void _handRingToApp(String eventId) {
    _takeOffCallScreen(eventId);
    if (mounted) setState(() {});
  }

  /// What the learner chose on the call screen for a ring this prompt was
  /// still reading -- the call screen goes up from the push alone, so a quick
  /// tap can beat the read. True is answer, false is decline.
  final Map<String, bool> _chosenOnCallScreen = {};

  /// Rings [_onCallScreenRing] is reading, by ring event id. A choice is kept
  /// only for these: no one else would act on it.
  final Set<String> _readingOnCallScreen = {};

  final List<StreamSubscription<Object>> _callScreenSubs = [];

  /// Ends the call screen for [ring] as this prompt puts the ring away: its
  /// lifetime ran out, the caller gave up, another device took it, or a redial
  /// replaced it. Not when it was answered there -- that call goes on.
  void _leaveCallScreen(IncomingCallNotification ring) {
    final uuid = _takeOffCallScreen(ring.event.eventId);
    if (uuid == null || uuid == _answeredOnCallScreen) return;
    _endCallScreen(uuid, CallScreenEndReason.remoteEnded);
  }

  IosCallScreen get _callScreen =>
      widget.callScreenOverride ?? IosCallScreen.instance;

  void _endCallScreen(String uuid, CallScreenEndReason reason) {
    unawaited(
      _callScreen.end(uuid, reason).catchError((Object e, StackTrace s) {
        matrix.Logs().w('Could not end the call on the call screen', e, s);
      }),
    );
  }

  /// Starts hearing the iOS call screen. Called once accounts are subscribed,
  /// so a ring it hands over finds the account it is for.
  ///
  /// This prompt is the one to start it: the call screen hands over what it
  /// held from before anyone listened as soon as listening starts, and a
  /// stream with no listener drops it.
  bool _hearingCallScreen = false;

  void _listenToCallScreen() {
    if (_hearingCallScreen) return;
    if (widget.callScreenOverride == null && !PlatformInfos.isIOS) return;
    _hearingCallScreen = true;
    final screen = _callScreen;
    _callScreenSubs
      ..add(screen.rings.listen((ring) => unawaited(_onCallScreenRing(ring))))
      ..add(screen.answers.listen(_onCallScreenAnswer))
      ..add(screen.answersWithoutMicrophone.listen(_onAnswerWithoutMicrophone))
      ..add(screen.ends.listen(_onCallScreenEnd))
      ..add(screen.mutes.listen(_onCallScreenMute));
    unawaited(
      screen.listen().catchError((Object e, StackTrace s) {
        matrix.Logs().e('Could not start hearing the call screen', e, s);
      }),
    );
  }

  /// A ring the call screen put up from its push alone. It is read and
  /// decided exactly as a ring arriving any other way, and taken off the call
  /// screen when this prompt would not have rung for it.
  Future<void> _onCallScreenRing(CallScreenRing screenRing) async {
    if (!mounted) return;
    final clients = Matrix.of(context).widget.clients;
    final account =
        clients.firstWhereOrNull((c) => c.clientName == screenRing.account) ??
        clients.firstWhereOrNull(
          (c) => c.getRoomById(screenRing.roomId) != null,
        );
    // Before the read: a room this device has not synced yet can only arrive
    // through sync.
    if (account != null) _keepSyncingFor(screenRing, account);
    _readingOnCallScreen.add(screenRing.eventId);
    final ring = account == null ? null : await _readRing(account, screenRing);
    _readingOnCallScreen.remove(screenRing.eventId);
    if (!mounted) return;
    // Taken now, so a ring that cannot come up leaves no choice behind.
    final choice = _chosenOnCallScreen.remove(screenRing.eventId);
    final refused = _refusedOnCallScreen.remove(screenRing.eventId);
    final service = ring == null ? null : _serviceFor(ring.event.room);
    if (account == null || ring == null || service == null) {
      // The phone rang for a call nobody here can answer. Reported, because
      // from the outside it looks like a ring that stopped by itself.
      ErrorHandler.logError(
        e: StateError('The call screen rang for a call this app cannot find'),
        s: StackTrace.current,
        data: {
          'accountFound': account != null,
          'ringRead': ring != null,
          'accountTagged': screenRing.account.isNotEmpty,
        },
      );
      _takeOffCallScreen(screenRing.eventId);
      _endCallScreen(screenRing.uuid, CallScreenEndReason.failed);
      if (choice == true) _returnAudioSessionIfIdle();
      return;
    }
    _onCallScreen[screenRing.eventId] = screenRing.uuid;
    unawaited(
      _callScreen.setVideo(screenRing.uuid, ring.isVideo).catchError((
        Object e,
        StackTrace s,
      ) {
        matrix.Logs().w('Could not mark the call screen as video', e, s);
      }),
    );
    // The checks the live ring stream makes before a ring reaches [_offer]:
    // still live, a call, a direct chat. A call already live elsewhere is
    // [_offer]'s, so the caller is told the line is busy.
    //
    // NOT whether the caller has gone. The push woke a closed app, whose copy
    // of the room has not synced yet: it still holds the caller's LAST call,
    // ended, and read now that says "gone" about a call that is ringing. The
    // prompt's own watcher only counts a caller gone once it has seen them
    // there, which is the reading that survives stale state.
    final rings =
        ring.shouldRing(DateTime.now()) &&
        CallService.couldRingHere(ring.event.room);
    if (rings) {
      final showing = _ringing;
      if (showing != null && showing.event.eventId == ring.event.eventId) {
        // Already up from the room's own sync: the call screen takes it over.
        _ringPlayer.stop(ring.event.eventId);
        setState(() {});
      } else {
        _offer(ring, account);
      }
    }
    final up = _ringing?.event.eventId == ring.event.eventId;
    if (!up) {
      _takeOffCallScreen(screenRing.eventId);
      _endCallScreen(screenRing.uuid, CallScreenEndReason.unanswered);
      // Answered while it was read: the call screen took the audio engine
      // for a call that will not start, and in-app calls would be silent.
      if (choice == true) _returnAudioSessionIfIdle();
      return;
    }
    if (refused) {
      _handRingToApp(screenRing.eventId);
      return;
    }
    if (choice == true) _answerOnCallScreen(screenRing, ring);
    if (choice == false) _decline(ring);
  }

  /// The ring a call screen push names, from the account's own copy of the
  /// room when it has one and from the server otherwise.
  Future<IncomingCallNotification?> _readRing(
    matrix.Client account,
    CallScreenRing screenRing,
  ) async {
    try {
      await account.roomsLoading;
      var room = account.getRoomById(screenRing.roomId);
      if (room == null) {
        await account
            .waitForRoomInSync(screenRing.roomId)
            .timeout(const Duration(seconds: 10));
        room = account.getRoomById(screenRing.roomId);
      }
      final event = await room?.getEventById(screenRing.eventId);
      if (event == null) return null;
      return IncomingCallNotification(
        event: event,
        myUserId: account.userID ?? '',
        // A call live in this app is [_offer]'s to answer busy.
        alreadyJoined: false,
      );
    } catch (e, s) {
      matrix.Logs().w('Could not read the ring the call screen showed', e, s);
      return null;
    }
  }

  void _onCallScreenAnswer(CallScreenRing screenRing) {
    final ring = _ringing;
    if (ring == null || ring.event.eventId != screenRing.eventId) {
      if (_readingOnCallScreen.contains(screenRing.eventId)) {
        // [_onCallScreenRing] acts on the choice once the read finishes, and
        // ends the call screen if it cannot.
        _chosenOnCallScreen[screenRing.eventId] = true;
      } else {
        // The ring is gone, and its call screen was ended as it went: the
        // answer crossed that. It starts no call, so the audio session the
        // call screen took for it goes back.
        _returnAudioSessionIfIdle();
      }
      return;
    }
    _answerOnCallScreen(screenRing, ring);
  }

  void _answerOnCallScreen(
    CallScreenRing screenRing,
    IncomingCallNotification ring,
  ) {
    _answeredOnCallScreen = screenRing.uuid;
    // Before the call connects, so LiveKit never turns the session on itself.
    unawaited(
      _callScreen.takeAudioSession().catchError((Object e, StackTrace s) {
        ErrorHandler.logError(e: e, s: s, data: {});
      }),
    );
    final answering = _answer(
      ring,
      // Ended on the system call screen while the activity seat was being
      // taken: start no call.
      stillWanted: () => _answeredOnCallScreen == screenRing.uuid,
    );
    // #Pangea
    // A ring for an activity takes its seat before the call starts, so the
    // call screen is settled once that is done; an ordinary ring is answered
    // by now, exactly as before.
    if (ring.activityRoomId != null) {
      unawaited(
        answering.whenComplete(() {
          // Only while this answer still owns the call screen: one the
          // learner ended, or a later answer that replaced it, is left alone.
          if (_answeredOnCallScreen != screenRing.uuid) {
            // Ended while the seat was taken, and nothing else is answering
            // or live: the audio session taken for it goes back.
            _returnAudioSessionIfIdle();
            return;
          }
          _settleCallScreenAnswer(screenRing, ring);
        }),
      );
      return;
    }
    // Pangea#
    _settleCallScreenAnswer(screenRing, ring);
  }

  void _settleCallScreenAnswer(
    CallScreenRing screenRing,
    IncomingCallNotification ring,
  ) {
    if (!mounted) return;
    final live = Matrix.of(context).activeCall.value;
    if (live == null || live.notificationEventId != ring.event.eventId) {
      // The answer could not start a call: the account signed out, or a call
      // was live elsewhere and the caller was told the line is busy.
      _answeredOnCallScreen = null;
      _endCallScreen(screenRing.uuid, CallScreenEndReason.failed);
      _returnAudioSession();
      return;
    }
    _watchCallScreenCall(live);
    _onCallScreenCallChanged();
    // However the call ends. Not before its media is released: the app's own
    // management would then start on a call that is still running.
    unawaited(
      live.mediaReleased.then((_) {
        final watched = _callScreenCall;
        if (watched == null || identical(watched, live)) _returnAudioSession();
      }),
    );
  }

  void _returnAudioSession() => unawaited(
    _callScreen.returnAudioSession().catchError((Object e, StackTrace s) {
      ErrorHandler.logError(e: e, s: s, data: {});
    }),
  );

  /// Gives the audio session back for a call-screen answer that started no
  /// call, unless another answer or a live call is using it.
  void _returnAudioSessionIfIdle() {
    if (!mounted) return;
    final live = Matrix.of(context).activeCall.value;
    if (_answeredOnCallScreen == null && live == null) _returnAudioSession();
  }

  void _onCallScreenEnd(CallScreenEnd end) {
    if (end.answered) {
      // Hanging up the call the answer became.
      if (_answeredOnCallScreen == end.ring.uuid) {
        _answeredOnCallScreen = null;
        _watchCallScreenCall(null);
      } else if (_chosenOnCallScreen.containsKey(end.ring.eventId)) {
        // Answered and hung up while the ring was still being read: no call
        // starts, the caller is told no, and the audio session the answer
        // took goes back now.
        _chosenOnCallScreen[end.ring.eventId] = false;
        _returnAudioSessionIfIdle();
        return;
      }
      if (!mounted) return;
      final live = Matrix.of(context).activeCall.value;
      if (live != null && live.notificationEventId == end.ring.eventId) {
        live.endCall();
      }
      return;
    }
    _takeOffCallScreen(end.ring.eventId);
    final ring = _ringing;
    if (ring != null && ring.event.eventId == end.ring.eventId) {
      _decline(ring);
    } else if (_readingOnCallScreen.contains(end.ring.eventId)) {
      _chosenOnCallScreen[end.ring.eventId] = false;
    }
  }

  void _onCallScreenMute(bool muted) {
    if (!mounted) return;
    final live = Matrix.of(context).activeCall.value;
    if (live != null && live.muted != muted) unawaited(live.toggleMute());
  }

  /// Notification event ids the learner has turned down, per account, with
  /// when they were turned down.
  ///
  /// Keyed by the notification event, which is unique per call — so a decline
  /// holds for exactly the call it declined, and the next call from the same
  /// person (a different notification) rings normally.
  ///
  /// Per ACCOUNT, because this banner now hears every account and a decline
  /// on one says nothing about a ring on another. And timestamped, because
  /// this widget is mounted once for the app's whole life: a flat set would
  /// grow for as long as the learner stays signed in and never shrink.
  /// [_forget] drops anything older than a ring can live.
  final Map<matrix.Client, Map<String, DateTime>> _declined = {};

  /// Remembers a turned-down call, and forgets the ones that can no longer
  /// matter.
  ///
  /// The bound is [CallNotification.maxLifetime] rather than a number picked
  /// here: past it `shouldRing` rejects the notification as expired anyway, so
  /// a remembered decline can only take up room, never change an outcome.
  void _forget(matrix.Client account, String notificationEventId) {
    final seen = _declined[account] ??= {};
    seen[notificationEventId] = DateTime.now();
    IncomingCallBanner.pruneDeclines(seen, DateTime.now());
  }

  /// Pruned on READ as well as on write. Writes alone are not enough: an
  /// account that turns down a burst of calls and is then left alone never
  /// writes again, so its entries would sit there for the life of the app.
  /// Every read is an opportunity, and reads are the only event some accounts
  /// ever get.
  bool _wasDeclined(matrix.Client account, String notificationEventId) {
    final seen = _declined[account];
    if (seen == null) return false;
    IncomingCallBanner.pruneDeclines(seen, DateTime.now());
    return seen.containsKey(notificationEventId);
  }

  /// Stops the phone's own ring for [ring] once this prompt is on screen in
  /// its place: the notification that rang while the app was closed hands
  /// over to the prompt, and the learner should not hear two rings for one
  /// call. Only while the app is in front -- in the background the prompt is
  /// seen by nobody, and the phone's ring is the one that reaches them.
  void _takeOverRing(IncomingCallNotification? ring) {
    if (ring == null || !PlatformInfos.isAndroid) return;
    if (WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
      return;
    }
    unawaited(
      const IncomingCallRinger().stop(ring.event.eventId).catchError((
        Object e,
        StackTrace s,
      ) {
        matrix.Logs().w('Could not stop the phone ringing', e, s);
      }),
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _takeOverRing(_ringing);
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // Deferred: Matrix.of needs a mounted context, and the call service is
    // per-account and resolved from it.
    WidgetsBinding.instance.addPostFrameCallback((_) => _listen());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Kept because an account can be added or removed under this widget. It is
    // NOT the mechanism -- nothing about an account change triggers this
    // callback, since `Matrix.of` registers no dependency and MatrixState
    // hands back an identical child -- so [MatrixState.accounts] is what
    // actually drives a reconcile. This is a cheap second chance, and the
    // reconcile is idempotent.
    _listen();
  }

  /// Reconciles the ring subscriptions against the accounts that are logged in
  /// NOW, and re-resolves the active-account-scoped state.
  ///
  /// The one entry point. Called from a post-frame callback at mount, from
  /// [didChangeDependencies], and from [MatrixState.accounts] -- so it must be
  /// idempotent: a pass that finds nothing changed subscribes nothing and
  /// cancels nothing.
  void _listen() {
    if (!mounted) return;
    final matrixState = Matrix.of(context);

    // Every logged-in account, not the active one. A call arrives for
    // whichever account it was placed to, and the learner does not know -- or
    // care -- which of their accounts happens to be foregrounded when their
    // phone rings.
    final live = matrixState.widget.clients;

    for (final account in _accounts.keys.toList()) {
      if (live.contains(account)) continue;
      unawaited(_accounts.remove(account)!.cancel());
      // Everything that account left behind goes with it. A prompt for an
      // account that has signed out cannot be answered or declined by anyone,
      // and NOTHING watching its service may outlive it: the lifetime timer,
      // "has the caller given up" and "did another of my devices answer" are
      // all subscriptions on that service. They go through the ONE teardown
      // that knows about all of them rather than being cancelled by hand
      // here, which is how two of them were missed before.
      if (_ringing?.event.room.client == account) _dismiss();
      if (_rejoin?.room.client == account) _clearOffer();
      // Its decline memory has nothing left to suppress.
      _declined.remove(account);
    }

    for (final account in live) {
      if (_accounts.containsKey(account)) continue;
      // By the client OBJECT, never by its name. The name-keyed
      // `callServiceFor` falls back to the ACTIVE account when it cannot
      // resolve one, which here would subscribe a second account's rings to
      // the first account's service -- and a call to one account would then be
      // declined, answered and watched as the other.
      final service = matrixState.callServiceForClient(account);
      _accounts[account] = _AccountRings(
        service: service,
        rings: service.incomingRings.listen((ring) => _offer(ring, account)),
        // Answering on one phone has to stop the others ringing. The decline
        // this account sends carries the ring it refers to, so a device
        // showing that ring can put its own prompt away -- otherwise it goes
        // on offering to answer a call the caller is already tearing down.
        declines: service.ownDeclines().listen((event) {
          // Through the same gate as everything else. Cancelling a stream does
          // not unqueue what it has already handed over, so a decline for an
          // account that has just signed out can still land here -- and it
          // would then read that account's service and put its prompt away.
          if (!_serving(account)) return;
          final target = service.declineTarget(event);
          if (target == null) return;
          // Remembered as well as dismissed, so a ring still working its way
          // through the timeline cannot put the prompt back up.
          _forget(account, target);
          if (_ringing?.event.eventId == target &&
              _ringing?.event.room.client == account) {
            _dismiss();
          }
        }),
      );
      // A ring that landed before a reload is not on the live stream any more.
      // Without this, refreshing the page while the phone was ringing lost the
      // call outright, with no way left to answer it.
      //
      // Queued against the account's SUBSCRIPTION being created, so it runs
      // once per account for the life of the app: a reconcile prompted by
      // anything else finds this account already listening and does not scan
      // again.
      _queueReplay(service, account);
    }

    _followActiveAccount(matrixState);
    _listenToCallScreen();

    // The signal that an account arrived or left. Nothing else delivers it:
    // `Matrix.clients` is a plain list, and MatrixState hands back an
    // identical child so its setState never rebuilds this subtree.
    if (!identical(_accountsSignal, matrixState.accounts)) {
      _accountsSignal?.removeListener(_onAccountsChanged);
      _accountsSignal = matrixState.accounts..addListener(_onAccountsChanged);
    }
  }

  ValueNotifier<int>? _accountsSignal;

  /// Reconciles AFTER the frame, never inside it.
  ///
  /// Two of the three list mutations run from a login-state listener and one
  /// from a logout teardown, all of which can land mid-build; reconciling
  /// synchronously would be a setState during a build. [initState] already
  /// defers for the same reason.
  void _onAccountsChanged() {
    final binding = WidgetsBinding.instance;
    // Deferred ONLY when a build is actually in progress. An account can be
    // added or removed from inside a login-state listener or a logout
    // teardown, either of which can land mid-build, and reconciling there
    // would be a setState during a build.
    //
    // Deferring unconditionally is wrong, and quietly so:
    // `addPostFrameCallback` does not SCHEDULE a frame, it only queues work
    // for the next one. Over an idle screen -- which is most of the time a
    // banner is waiting for a call -- there may be no next frame for a long
    // while, so an account that had just logged in would not start ringing
    // until something unrelated happened to repaint. Reconciling
    // immediately whenever it is safe means the subscription exists the
    // moment the account does.
    if (binding.schedulerPhase == SchedulerPhase.persistentCallbacks) {
      binding.addPostFrameCallback((_) => _listen());
      return;
    }
    _listen();
  }

  /// The active-account-scoped half: the rejoin offer, and the notifier that
  /// clears it when a call starts anywhere.
  ///
  /// Deliberately still active-only. A "Return to your call" offer is one
  /// app-wide slot, and offers from several accounts would need an
  /// arbitration rule that ringing does not.
  void _followActiveAccount(MatrixState matrixState) {
    final account = matrixState.client.clientName;

    _activeCall?.removeListener(_onActiveCallChanged);
    _activeCall = matrixState.activeCall;
    _activeCall?.addListener(_onActiveCallChanged);
    _rejoinStore = matrixState.rejoinOffer;

    if (account == _listeningTo) return;
    _listeningTo = account;
    _service = matrixState.callService;
    // The offer belonged to the account we just left: returning through it
    // would rejoin the OLD account's call over the new account's connection.
    _clearOffer();
    unawaited(_offerRejoin(matrixState, account));
  }

  /// Puts every startup scan on one chain, so at most one is ever in flight.
  ///
  /// Each link swallows its own failure. A bare `.then` chain completes with
  /// the error when one link throws, and EVERY later `.then` is skipped -- one
  /// account's timeline failing to load would silently stop every account
  /// added after it from ever recovering its missed calls.
  void _queueReplay(CallService service, matrix.Client account) {
    _replays = _replays.then((_) => _replayMissed(service, account)).catchError(
      (Object e, StackTrace s) {
        matrix.Logs().w('A missed-call scan failed', e, s);
      },
    );
  }

  /// A call starting anywhere in the app takes the one join claim this account
  /// has, so a standing rejoin offer is for a call that can no longer be
  /// rejoined first — it goes.
  void _onActiveCallChanged() {
    final call = _activeCall?.value;
    if (call == null) {
      // The call a call-screen answer became has ended: so does the call
      // screen.
      final answered = _answeredOnCallScreen;
      _answeredOnCallScreen = null;
      _watchCallScreenCall(null);
      if (answered != null) {
        _endCallScreen(answered, CallScreenEndReason.remoteEnded);
      }
      return;
    }
    if (_rejoin != null) _clearOffer();
    if (call is! call_ui.CallSession) return;
    // The ring that call is answering. It can be answered somewhere other
    // than this prompt -- on the notification that rang while the app was
    // closed -- and a prompt left up would offer to answer a call already
    // being joined.
    final ringing = _ringing;
    if (ringing != null &&
        call.notificationEventId == ringing.event.eventId &&
        identical(call.room.client, ringing.event.room.client)) {
      _dismiss();
    }
  }

  /// Offers a return to the call a reload interrupted.
  ///
  /// The membership is only the OFFER: whether the call still exists is
  /// decided by the join itself, which waits briefly for the peer and leaves
  /// quietly if the room is empty. Never auto-joined — a microphone opens on a
  /// tap or not at all.
  Future<void> _offerRejoin(MatrixState matrixState, String account) async {
    final service = matrixState.callService;
    matrix.Logs().i('Rejoin offer scan starting');
    // An active session suppresses the offer outright: the learner is already
    // in whatever call matters most.
    if (service.isBusy) {
      matrix.Logs().i('Rejoin offer scan: account already busy');
      return;
    }
    final List<RejoinOffer> offers;
    try {
      offers = await service.rejoinOffers();
    } catch (e, s) {
      matrix.Logs().w('Could not look for a call to return to', e, s);
      return;
    }
    matrix.Logs().i(
      'Rejoin offer scan: ${offers.length} offer(s); '
      'mounted=$mounted stillThisAccount=${_listeningTo == account}',
    );
    if (!mounted || _listeningTo != account) return;
    // Re-checked: the scan awaited network, and a call may have started since.
    if (service.isBusy || offers.isEmpty) return;
    final offer = offers.first;
    final showing = _ringing;
    if (showing != null && showing.event.room.id == offer.room.id) {
      // The same-room rule again, from the other side: a ring that names the
      // caller's CURRENT membership is a live call and keeps the screen; the
      // offer for that room is dead and is not shown. Only a STALE ring --
      // the replay of this account's own call's past -- gives way.
      if (_ringIsLive(showing, offer)) return;
      // The full dismissal, not only the prompt: the ring being replaced has
      // its lifetime timer and caller-presence watch armed, and leaving them
      // running leaked the subscription until the next ring came along.
      _stillRinging?.cancel();
      _stillRinging = null;
      _callerGone?.cancel();
      _callerGone = null;
      _showOffer(offer, replacingRing: true);
      return;
    }
    matrix.Logs().i('Rejoin offer shown for ${offer.room.id}');
    _showOffer(offer);
  }

  /// The ONE way a return offer goes up.
  ///
  /// Every offer is a promise that there is something to return to, and the
  /// watcher is what keeps the promise honest. One path -- the one that
  /// replaces a stale ring for the same room -- assigned the offer directly
  /// and armed nothing, so that banner could outlive the call it pointed at
  /// for ever. Assigning `_rejoin` anywhere but here is the bug; there is no
  /// second way to raise one.
  void _showOffer(RejoinOffer offer, {bool replacingRing = false}) {
    setState(() {
      _rejoin = offer;
      if (replacingRing) _showRing(null);
    });
    _watchOffer(offer);
  }

  /// The ONE way it comes down, watcher and all.
  void _clearOffer() {
    _offerWatch?.cancel();
    _offerWatch = null;
    if (_rejoin == null) return;
    _rejoin = null;
    if (mounted) setState(() {});
  }

  /// Watches a standing offer and withdraws it once the call is over.
  ///
  /// The offer is a promise that there is something to return to. Nothing was
  /// re-checking it, so the banner sat there long after both sides had hung
  /// up -- an invitation into an empty room. Level triggered: the room's own
  /// state answers it, and the crumb goes with the offer so a later reload
  /// cannot raise the same dead call again.
  Timer? _offerWatch;

  void _watchOffer(RejoinOffer offer) {
    _offerWatch?.cancel();
    // Checked once NOW, not only on the first tick five seconds from here. An
    // offer raised from a breadcrumb at startup is a guess about a call that
    // may already be over, and for those five seconds Return was a live
    // button into an empty room.
    _withdrawIfOver(offer);
    if (_rejoin == null) return;
    _offerWatch = Timer.periodic(const Duration(seconds: 5), (_) {
      if (!mounted || _rejoin == null) {
        _offerWatch?.cancel();
        _offerWatch = null;
        return;
      }
      _withdrawIfOver(offer);
    });
  }

  /// Takes the offer down if nobody is holding the call any more.
  ///
  /// Level triggered: the room's own state answers it, and the crumb goes
  /// with the offer so a later reload cannot raise the same dead call again.
  void _withdrawIfOver(RejoinOffer offer) {
    final service = _service;
    if (service == null) return;
    // Only on the answer that says the call is OVER. "No call state to read
    // yet" is the state of the world for the first moments after a reload --
    // which is precisely when this offer is raised -- and withdrawing on it
    // took down the offer, and the breadcrumb behind it, for a call that was
    // alive and waiting.
    // The floor comes from OUR membership's server timestamp, never from the
    // breadcrumb: the crumb is this device's own clock, and the memberships
    // being filtered are the server's. A device two minutes fast would set a
    // floor two minutes into the future of everything in the room, skip the
    // peer's still-live membership as "before this call", and clear a Return
    // offer while the other person was sitting in the call waiting. With no
    // server-domain anchor there is no floor at all -- the cost is that a
    // stale membership from an earlier call can keep a dead offer up a little
    // longer, which the next tick retires, and the join itself leaves quietly
    // if the room turns out to be empty. Erring towards keeping an offer is
    // the cheap mistake; erring towards destroying a live one is not.
    if (service.callHoldByAnother(
          offer.room,
          offer.membershipEventId,
          notBefore: CallService.callFloorFrom(
            service.membershipWrittenAt(offer.room, offer.membershipEventId),
          ),
        ) !=
        CallHold.over) {
      return;
    }
    matrix.Logs().i('The call to return to is over; withdrawing the offer');
    unawaited(CallBreadcrumb.clear(offer.room.client.clientName));
    _clearOffer();
  }

  /// Declining the way back: the call ENDS.
  ///
  /// Dismissing used to only hide the banner, leaving our membership standing
  /// -- so the other person sat watching their reconnecting window run out
  /// for someone who had already decided not to return. Saying no is an
  /// answer, and it travels.
  void _endFromOffer(RejoinOffer offer) {
    final service = _service;
    unawaited(CallBreadcrumb.clear(offer.room.client.clientName));
    _clearOffer();
    if (service == null) return;
    unawaited(
      service.abandonCall(offer.room, offer.membershipEventId).catchError((
        Object e,
        StackTrace s,
      ) {
        matrix.Logs().w('Could not end the call from the return offer', e, s);
        return false;
      }),
    );
  }

  void _acceptRejoin(RejoinOffer offer) {
    // The breadcrumb is NOT cleared here. It is the only durable record that
    // this device was in a call, and rejoining can fail -- a token request, a
    // focus lookup or the SFU connect can all miss. Clearing it first threw
    // away the retry path before knowing whether it was needed, and the
    // failed-call screen only offers Close, so the learner was left with a
    // peer still waiting in a call they could no longer reach. The rejoined
    // call owns it from here: it re-drops the crumb once it is up, and erases
    // it on a clean teardown.
    _clearOffer();
    if (!mounted) return;
    try {
      Matrix.of(context).startCall(
        offer.room,
        // The call comes back as what it WAS. Returning always as audio left
        // a video call with the camera off and the other person's picture
        // gone for good.
        video: offer.video,
        rejoinMembershipEventId: offer.membershipEventId,
        rejoinSince: offer.since,
      );
    } on AlreadyInACall {
      // A call started somewhere else while this offer was on screen. The one
      // in progress wins and has already been brought forward; there is
      // nobody to tell, because a return is not a ring.
      matrix.Logs().i('Cannot return: this account is already on a call');
      return;
    }
    final router = FluffyChatApp.router;
    final uri = router.routeInformationProvider.value.uri;
    router.go(WorkspaceNav.openRoomById(uri, offer.room.id));
  }

  /// Puts back a ring that arrived while this device was not listening.
  ///
  /// Runs behind the live subscription deliberately: a ring that is still
  /// arriving normally should come through that, and [_offer] keeps whichever
  /// arrives first rather than letting the replay overwrite it.
  /// Checked BEFORE the scan as well as after it. This is queued behind every
  /// other account's scan, so it may not begin for some time, and by then its
  /// account can have signed out -- `ringsMissed()` would then load timelines
  /// and room state through a client that is being torn down. The subscription
  /// map is the record of which accounts this banner is still serving.
  Future<void> _replayMissed(CallService service, matrix.Client account) async {
    if (!_serving(account)) return;
    final List<IncomingCallNotification> missed;
    try {
      missed = await service.ringsMissed();
    } catch (e, s) {
      matrix.Logs().w('Could not look for calls missed while away', e, s);
      return;
    }
    if (!_serving(account)) return;
    for (final ring in missed) {
      _offer(ring, account);
    }
  }

  /// The one gate every ring goes through, live or replayed.
  ///
  /// Both sources have to apply the same rules — a replayed ring that skipped
  /// the redial rule, or the account check, would put up a prompt the live path
  /// would have refused.
  /// Whether [ring] offers a call that still exists AND is not the very call
  /// [against] would return to.
  ///
  /// Two tests, both needed. The membership test alone is not enough: while
  /// the peer holds their place for our return, their membership -- and so
  /// the ORIGINAL ring of the call we were in -- still reads current, and it
  /// would beat the offer to rejoin itself. The breadcrumb knows when this
  /// device was in the call; a ring sent before that moment is that call's
  /// own past (it rang, we answered, we died), and only one sent after is a
  /// genuine new call.
  bool _ringIsLive(IncomingCallNotification ring, RejoinOffer? against) {
    // Compared in ONE clock domain, through `orderedAt`; the breadcrumb's
    // `since` is this device's own clock. Comparing them directly made the answer depend on how far
    // this device's clock had drifted -- ten seconds slow was enough to read
    // the call's OWN original ring as newer than the call, so the offer to
    // return to it was thrown away. Our membership event's `origin_server_ts`
    // says the same thing as the crumb in the ring's domain, and the crumb is
    // the fallback for an offer whose event has aged out of state.
    // Server time or nothing. The crumb's own timestamp is this device's
    // clock, and ordering it against a server-stamped ring compares two
    // different clocks -- a device two minutes fast then read a genuinely new
    // ring as older than the call it was interrupting, so the new call never
    // rang and a dead offer stayed up. When our membership has aged out of
    // state there is no server-domain anchor to order against, and there is
    // also nothing left to protect: an offer whose own membership is gone
    // cannot outrank a live ring, so the ring wins.
    final since = against == null
        ? null
        : _service?.membershipWrittenAt(
            against.room,
            against.membershipEventId,
          );
    if (against != null && since == null) return true;
    // ORDERED by the server's stamp, not the sender's. `sentAt` prefers the
    // caller's own clock while it is within the skew allowance, which is
    // right for deciding when a ring EXPIRES -- the lifetime is the sender's
    // promise -- and wrong for putting a ring in sequence against a
    // membership the server stamped. A caller ten seconds slow could
    // otherwise have a genuinely new ring read as older than the call it was
    // interrupting, leaving a dead Return offer up and the new call silent.
    if (since != null && !ring.orderedAt.isAfter(since)) {
      return false;
    }
    final named = ring.membershipEventId;
    if (named == null) return false;
    return _service?.membershipEventIsCurrent(
          ring.event.room,
          ring.event.senderId,
          named,
        ) ??
        false;
  }

  /// Whether [a] and [b] are the same conversation.
  ///
  /// A room id is server-global and two logged-in accounts can both be members
  /// of one room, so an id alone stopped identifying a call the moment this
  /// banner began hearing more than one account. Comparing ids only, account
  /// B's ring for a room would read as a REDIAL of account A's ring for the
  /// same room, replace the prompt, and be answered as the wrong account.
  ///
  /// This is the pair [MatrixState.startCall] tests when it decides to throw
  /// [AlreadyInACall]; the banner has to agree with the thing it calls.
  static bool _sameConversation(matrix.Room a, matrix.Room b) =>
      identical(a.client, b.client) && a.id == b.id;

  /// The service for the account a ring arrived on, or null when that account
  /// is no longer signed in.
  ///
  /// The subscription map answers this by identity -- the service returned is
  /// the exact one whose stream produced the ring. The liveness re-check is
  /// not redundant: the reconcile runs from a post-frame callback, so between
  /// a logout and that pass the record is still here for an account that has
  /// already gone, and a late stream event, a watcher or a tap would act as an
  /// account that has signed out.
  CallService? _serviceFor(matrix.Room room) {
    if (!_serving(room.client)) return null;
    return _accounts[room.client]?.service;
  }

  /// Whether this banner is still serving [account] -- the whole liveness rule,
  /// in one place.
  ///
  /// Both halves are load-bearing and neither implies the other. The
  /// subscription map is the record of which accounts this banner took on, and
  /// `Matrix.clients` is the record of which are still signed in; the map is
  /// reconciled from a post-frame callback, so between a logout and that pass
  /// it still holds an account that has already gone.
  ///
  /// Stated ONCE because it was previously restated at each call site and the
  /// restatements disagreed: the missed-call replay checked only the map, and
  /// the own-declines watcher checked only `mounted`, so both could act as an
  /// account that had signed out. Every ring-scoped path -- offering,
  /// answering, declining, dismissing, replaying, watching -- goes through
  /// here or through [_serviceFor], which is this plus the service lookup.
  ///
  /// Three halves, not two. `Matrix.clients` still contains an account for the
  /// whole of its logout: the removal happens AFTER the teardown it waits on,
  /// and that teardown disposes services and awaits network work. A ring, a
  /// replay, a decline or a tap queued in that window would otherwise pass a
  /// list-only check and act through a service already being disposed, so the
  /// account's own unwind flag is asked too.
  bool _serving(matrix.Client account) {
    if (!mounted || !_accounts.containsKey(account)) return false;
    final matrixState = Matrix.of(context);
    return matrixState.widget.clients.contains(account) &&
        !matrixState.isSigningOut(account);
  }

  /// Turns a call down as BUSY, so the caller hears an engaged tone instead
  /// of ringing into nothing until it times out as a missed call.
  void _declineBusy(IncomingCallNotification ring) {
    final service = _serviceFor(ring.event.room);
    if (service == null) return;
    unawaited(() async {
      try {
        await service.decline(
          ring.event.room,
          notificationEventId: ring.event.eventId,
          reason: CallService.declineBusy,
        );
      } catch (e, s) {
        matrix.Logs().w('Could not turn down a call we cannot take', e, s);
      }
    }());
  }

  void _offer(IncomingCallNotification ring, matrix.Client account) {
    // Checked BEFORE any state is touched. Cancelling a subscription does not
    // unqueue what it has already handed over, so a ring for an account that
    // has just signed out could still land here — and besides being answered
    // as the wrong account, it must not clear another account's offer, start
    // a ring sound, or setState after dispose.
    //
    // Through [_serviceFor], which is the ONE liveness gate every ring-scoped
    // action shares: the account is still subscribed AND still in `clients`.
    // The map alone is not enough — the reconcile runs a frame late, so
    // between a logout and that pass the record is still present for an
    // account that has already gone.
    if (!mounted) return;
    if (_serviceFor(ring.event.room) == null) return;
    if (!identical(ring.event.room.client, account)) return;
    // A call is already live somewhere in this app. Ringing here offers an
    // Answer that cannot happen: taking it throws AlreadyInACall and declines
    // busy at that point, so the learner is shown a call they can only
    // refuse -- and if they ignore the prompt instead, the caller rings out
    // and writes a missed call rather than being told the line is engaged.
    // The same-account case never gets this far (the service reads its own
    // busy state and declines from inside `incomingRings`); this is the one on
    // ANOTHER account.
    final live = Matrix.of(context).activeCall.value;
    if (live != null && !_sameConversation(live.room, ring.event.room)) {
      matrix.Logs().i('A ring arrived while a call is live elsewhere; busy');
      _declineBusy(ring);
      return;
    }
    // Same room as a standing rejoin offer: one rule, by evidence. A ring
    // naming the caller's CURRENT membership is a live call happening NOW --
    // it wins, and the offer goes (the caller has moved on, so the call the
    // offer would return to is over). A ring naming an older membership is
    // this account's own call's past, and the offer wins.
    final standing = _rejoin;
    if (standing != null && _sameConversation(standing.room, ring.event.room)) {
      if (!_ringIsLive(ring, _rejoin)) return;
      // The trace goes with the offer: a genuine newer call for this room
      // means the old one is finished, and a crumb left standing would
      // resurrect its dead Return offer on a reload inside the age bound.
      unawaited(CallBreadcrumb.clear(ring.event.room.client.clientName));
      _clearOffer();
    }
    // Never one already turned down.
    if (_wasDeclined(account, ring.event.eventId)) return;
    final showing = _ringing;
    if (showing != null) {
      if (showing.event.eventId == ring.event.eventId) return;
      // One conversation at a time: a call from somebody else does not take
      // the prompt away from the one the learner is looking at. A REDIAL
      // does. The caller hung up and tried again, and a card still pointing
      // at the first ring answers a call that is already over — and declines
      // it to a caller who is no longer listening for that one.
      //
      // The second caller's ring is dropped rather than queued. Holding it
      // would mean a prompt appearing for a call that may have been given up
      // on while the learner dealt with the first, which reads as a phantom
      // call; the cost is that a second caller during a call goes unanswered,
      // as they would on a phone.
      //
      // By CONVERSATION, not by room id: a second account can be a member of
      // the very room the prompt on screen belongs to, and reading its ring as
      // a redial would replace the prompt with one for a different account --
      // answered, and declined, as the wrong identity.
      if (!_sameConversation(showing.event.room, ring.event.room)) return;
      // A redial replaces the ring it redials -- but only FORWARDS. The
      // startup replay hands rings over newest-first, so without this the
      // older one arrived second and overwrote the live redial, and the
      // learner then answered a call that was already over: the wrong
      // notification id, pointed at a membership nobody is holding.
      if (ring.orderedAt.isBefore(showing.orderedAt)) return;
    }
    setState(() => _showRing(ring));
    _watchForGiveUp(ring);
  }

  /// Dismisses the prompt when the ring lifetime lapses.
  ///
  /// The notification carries how long it rings; after that the call is taken as
  /// unanswered and the prompt goes. Read from the notification, so nothing here
  /// touches the call machinery for a call this device has not joined.
  void _watchForGiveUp(IncomingCallNotification ring) {
    _stillRinging?.cancel();
    final remaining = ring.expiresAt.difference(DateTime.now());
    _stillRinging = Timer(remaining.isNegative ? Duration.zero : remaining, () {
      if (mounted && _ringing?.event.eventId == ring.event.eventId) _dismiss();
    });
    _watchCaller(ring);
    _watchSiblings(ring);
  }

  /// Stops this device ringing the moment ANOTHER of our devices answers.
  ///
  /// Answering sends no decline -- it is not a refusal -- so nothing used to
  /// tell the other phone, and it went on offering a call that had already
  /// been picked up until its ring timed out. Our own membership appearing
  /// for that call from a different device is the evidence, and it needs no
  /// new message.
  StreamSubscription<void>? _siblingAnswered;

  void _watchSiblings(IncomingCallNotification ring) {
    _siblingAnswered?.cancel();
    final service = _serviceFor(ring.event.room);
    if (service == null) return;
    final room = ring.event.room;
    // Ordered against membership timestamps, which are the server's, so this
    // has to be the server's too.
    final sentAt = ring.orderedAt;
    // Checked NOW as well as on every change. The reasoning for not checking
    // immediately held only for a LIVE ring, where nothing written after it
    // can exist yet -- but a ring recovered from the timeline at startup can
    // be minutes old, and the other device may have answered it long before
    // this one came back. Without the immediate look, no new event ever
    // fires and the replayed prompt goes on offering to answer a call that
    // was answered elsewhere. The check is harmless on a live ring: it looks
    // for a membership written AFTER the ring, and there is none.
    if (service.answeredOnAnotherDevice(room, sentAt)) {
      matrix.Logs().i('Already answered on another device; not ringing here');
      _dismiss();
      return;
    }
    _siblingAnswered = service.ownPresenceChanges(room).listen((_) {
      if (!mounted || _ringing?.event.eventId != ring.event.eventId) return;
      if (!service.answeredOnAnotherDevice(room, sentAt)) return;
      matrix.Logs().i('Answered on another device; this one stops ringing');
      _dismiss();
    });
  }

  /// Stops the prompt the moment the caller gives up.
  ///
  /// Cancelling an unanswered call sends nothing that says so — the caller just
  /// retracts its membership — so this watches for that membership going away.
  /// Without it the prompt kept ringing for the rest of the lifetime, and
  /// answering it joined a call the caller had already walked out of.
  ///
  /// Strictly TRANSITION-based: the membership must have been SEEN present
  /// before its absence counts. State may not have synced yet when a ring
  /// arrives, and treating "not there yet" as "gone" would silence real calls —
  /// the failure that matters most here. Never seeing it present simply leaves
  /// the lifetime timer in charge, which is the behaviour this had before.
  ///
  /// And only a hang-up written AFTER the ring counts. An app the push woke
  /// catches up on the caller's earlier calls, and the end of their last one,
  /// arriving now, is not this one ending.
  void _watchCaller(IncomingCallNotification ring) {
    _callerGone?.cancel();
    final service = _serviceFor(ring.event.room);
    if (service == null) return;
    final room = ring.event.room;
    final callerId = ring.event.senderId;
    final callerDevice = ring.senderDeviceId;
    var wasPresent = service.callerStillInCall(
      room,
      callerId,
      deviceId: callerDevice,
    );
    _callerGone = service.callerStateUpdates(room, callerId).listen((state) {
      if (!mounted || _ringing?.event.eventId != ring.event.eventId) return;
      final present = service.callerStillInCall(
        room,
        callerId,
        deviceId: callerDevice,
      );
      if (present) {
        wasPresent = true;
        return;
      }
      if (state is matrix.Event &&
          state.originServerTs.isBefore(ring.event.originServerTs)) {
        return;
      }
      if (wasPresent) _dismiss();
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _ringAccounts.keys.toList().forEach(_takeOffCallScreen);
    for (final sub in _callScreenSubs) {
      unawaited(sub.cancel());
    }
    for (final account in _accounts.values) {
      unawaited(account.cancel());
    }
    _accounts.clear();
    _accountsSignal?.removeListener(_onAccountsChanged);
    _callerGone?.cancel();
    _stillRinging?.cancel();
    _activeCall?.removeListener(_onActiveCallChanged);
    _callScreenCall?.removeListener(_onCallScreenCallChanged);
    _offerWatch?.cancel();
    _siblingAnswered?.cancel();
    // Release the ring player's native AudioPlayer (dispose stops it first),
    // so an incoming-ring banner leaves none behind. Same leak class as the
    // caller-side tones in call_session.
    unawaited(_ringPlayer.dispose());
    super.dispose();
  }

  /// Puts the prompt away and cancels everything that was watching the ring
  /// it belonged to. The single teardown -- an account switch uses it too, so
  /// a new watcher can never be added while an old one is still listening to
  /// the account the learner just left.
  void _dismiss() {
    _stillRinging?.cancel();
    _stillRinging = null;
    _callerGone?.cancel();
    _callerGone = null;
    _siblingAnswered?.cancel();
    _siblingAnswered = null;
    if (mounted && _ringing != null) setState(() => _showRing(null));
  }

  /// Turns the call down and tells the caller, so their phone stops ringing.
  void _decline(IncomingCallNotification ring) {
    final room = ring.event.room;
    _forget(room.client, ring.event.eventId);
    final service = _serviceFor(room);
    if (service == null) {
      // The account signed out between the prompt going up and this tap.
      // There is nobody to decline as, and nobody to tell.
      _dismiss();
      return;
    }
    unawaited(
      service.decline(room, notificationEventId: ring.event.eventId)
      // The prompt is already gone and nothing is waiting on this, so an
      // ordinary network failure would surface as an unhandled async error
      // rather than as the caller simply ringing out.
      .catchError((Object e, StackTrace s) {
        matrix.Logs().w('Could not tell the caller we declined', e, s);
      }),
    );
    _dismiss();
  }

  /// Turns the call down and says why, in the conversation itself.
  ///
  /// If the learner answered on another phone a moment earlier, the caller's
  /// side re-reads who is present and does not end the call — but this message
  /// still goes to the room, so a "can't talk right now" can land in a
  /// conversation that is happening. Knowing the call had been answered would
  /// mean trusting a membership for liveness, and a device that crashed leaves
  /// one that reads live for about twelve minutes; wired to a prompt, that
  /// silences real calls. An odd line in the chat is the cheaper mistake.
  ///
  /// The decline still goes out first: the caller's phone should stop ringing
  /// whether or not the message sends, and the message is the courtesy on top
  /// rather than the mechanism.
  void _declineWith(IncomingCallNotification ring, String message) {
    final room = ring.event.room;
    _decline(ring);
    unawaited(
      room.sendTextEvent(message).catchError((Object e, StackTrace s) {
        // The call is already declined and the prompt already gone. A message
        // that will not send must not resurrect either.
        matrix.Logs().w('Could not send the quick reply', e, s);
        return null;
      }),
    );
  }

  /// Completes once the answer is settled: at once for an ordinary ring, and
  /// after the seat is taken for a ring that names an activity session
  /// ([MatrixState.answerRing]).
  Future<void> _answer(
    IncomingCallNotification ring, {
    bool Function()? stillWanted,
  }) {
    _dismiss();
    if (!mounted) return Future.value();
    // The account this ring reached must still be one this banner serves.
    if (_serviceFor(ring.event.room) == null) {
      matrix.Logs().w('Cannot answer: that account is no longer signed in');
      return Future.value();
    }
    final matrixState = Matrix.of(context);
    final id = ring.event.eventId;
    if (stillWanted != null) matrixState.activityAnswerWanted[id] = stillWanted;
    matrixState.answerRing(ring);
    matrixState.activityAnswerWanted.remove(id);
    return matrixState.activityAnswers[id] ?? Future.value();
  }

  @override
  Widget build(BuildContext context) {
    final ringing = _ringing;
    final onCallScreen =
        ringing != null && _onCallScreen.containsKey(ringing.event.eventId);
    return ValueListenableBuilder<RejoinOffer?>(
      valueListenable: _rejoinStore ?? ValueNotifier<RejoinOffer?>(null),
      builder: (context, rejoin, _) =>
          _buildStack(context, ringing, rejoin, cardHidden: onCallScreen),
    );
  }

  Widget _buildStack(
    BuildContext context,
    IncomingCallNotification? ringing,
    RejoinOffer? rejoin, {
    required bool cardHidden,
  }) {
    return Stack(
      children: [
        widget.child ?? const SizedBox.shrink(),
        // A live ring outranks the offer to return: someone is calling NOW.
        // The offer keeps its state and comes back if the ring resolves.
        if (ringing == null && rejoin != null)
          Positioned(
            top: MediaQuery.of(context).padding.top + 12,
            left: 12,
            right: 12,
            child: Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 440),
                child: _ReturnCard(
                  key: ValueKey(rejoin.membershipEventId),
                  offer: rejoin,
                  onReturn: () => _acceptRejoin(rejoin),
                  onEnd: () => _endFromOffer(rejoin),
                ),
              ),
            ),
          ),
        if (ringing != null && !cardHidden)
          Positioned(
            top: MediaQuery.of(context).padding.top + 12,
            left: 12,
            right: 12,
            child: Align(
              alignment: Alignment.topCenter,
              // A call card is not a page banner. Constrained and centred so it
              // reads as a card on a tablet or a desktop window instead of a
              // strip pinned across the whole width.
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 440),
                child: _CallCard(
                  key: ValueKey(ringing.event.eventId),
                  ring: ringing,
                  onAnswer: () => _answer(ringing),
                  onDecline: () => _decline(ringing),
                  onQuickReply: (message) => _declineWith(ringing, message),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// The card itself: who is calling, and what can be done about it.
class _CallCard extends StatefulWidget {
  final IncomingCallNotification ring;
  final VoidCallback onAnswer;
  final VoidCallback onDecline;
  final void Function(String message) onQuickReply;

  const _CallCard({
    required this.ring,
    required this.onAnswer,
    required this.onDecline,
    required this.onQuickReply,
    super.key,
  });

  @override
  State<_CallCard> createState() => _CallCardState();
}

class _CallCardState extends State<_CallCard>
    with SingleTickerProviderStateMixin {
  /// Whether the preset replies have taken over the card's action row.
  ///
  /// Shown in place rather than as a sheet on top: the card is already an
  /// overlay, and stacking a second one over it puts the learner two dismissals
  /// away from a ringing phone.
  bool _choosingReply = false;

  late final AnimationController _entrance = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 260),
  )..forward();

  @override
  void dispose() {
    _entrance.dispose();
    super.dispose();
  }

  matrix.Room get _room => widget.ring.event.room;

  /// The caller, not the room. In a direct message the two usually agree, but a
  /// room named after something else would otherwise show the wrong name on the
  /// one screen where who is calling is the entire question.
  matrix.User get _caller =>
      _room.unsafeGetUserFromMemoryOrFallback(widget.ring.event.senderId);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = L10n.of(context);
    final caller = _caller;

    final curve = CurvedAnimation(
      parent: _entrance,
      curve: Curves.easeOutCubic,
    );

    return SlideTransition(
      position: Tween(
        begin: const Offset(0, -0.25),
        end: Offset.zero,
      ).animate(curve),
      child: FadeTransition(
        opacity: curve,
        // A plain decorated box, NOT a Material with elevation and a clip. On
        // the CanvasKit web renderer a clipped, elevated Material repaints its
        // whole clip region as an opaque grey rectangle the instant any child
        // inside it changes — which a hover does — and that grey box swallowed
        // the answer and decline buttons. The rounded corners and the shadow
        // come from the decoration instead, which has no clip layer to go grey,
        // and the buttons carry their own Material for their ink.
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: theme.colorScheme.surfaceContainerHigh,
            borderRadius: BorderRadius.circular(20),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.4),
                blurRadius: 24,
                offset: const Offset(0, 8),
              ),
            ],
          ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _identity(theme, l10n, caller),
                const SizedBox(height: 14),
                // Swapped directly, NOT through AnimatedSize. Its clip repaints
                // as an opaque grey box on Flutter web on any hover or repaint —
                // the "grey thing" that covered the card the moment the pointer
                // touched it. The card resizing in one frame when the quick
                // replies open is unremarkable next to a phone that is ringing.
                if (_choosingReply)
                  CallQuickReplyList(
                    onPick: widget.onQuickReply,
                    onBack: () => setState(() => _choosingReply = false),
                  )
                else
                  _actions(theme, l10n),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// The title of the activity this ring names, when it names one this
  /// account can see (joined or invited).
  String? get _activityTitle {
    final id = widget.ring.activityRoomId;
    if (id == null) return null;
    final name = widget.ring.event.room.client.getRoomById(id)?.name;
    return name == null || name.isEmpty ? null : name;
  }

  Widget _identity(ThemeData theme, L10n l10n, matrix.User caller) => Row(
    children: [
      Avatar(
        mxContent: caller.avatarUrl,
        name: caller.calcDisplayname(),
        size: 52,
        showPresence: false,
      ),
      const SizedBox(width: 14),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              caller.calcDisplayname(),
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            const SizedBox(height: 1),
            // The full Matrix id, so two people with the same display name are
            // still distinguishable at the moment of answering.
            Text(
              caller.id,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            const SizedBox(height: 5),
            // #Pangea
            // A call played for an activity says which one.
            if (_activityTitle case final title?) ...[
              Text(
                l10n.activityCallIncoming(title),
                style: theme.textTheme.bodySmall,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(height: 3),
            ],
            // Pangea#
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  widget.ring.isVideo ? Icons.videocam : Icons.call,
                  size: 15,
                  color: theme.colorScheme.primary,
                ),
                const SizedBox(width: 5),
                Text(
                  widget.ring.isVideo
                      ? l10n.callIncomingVideo
                      : l10n.callIncomingVoice,
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: theme.colorScheme.primary,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    ],
  );

  Widget _actions(ThemeData theme, L10n l10n) => Row(
    children: [
      Expanded(
        child: TextButton.icon(
          onPressed: () => setState(() => _choosingReply = true),
          icon: const Icon(Icons.chat_bubble_outline, size: 18),
          label: Text(l10n.callQuickReply, overflow: TextOverflow.ellipsis),
          style: TextButton.styleFrom(
            foregroundColor: theme.colorScheme.onSurfaceVariant,
            padding: const EdgeInsets.symmetric(vertical: 12),
          ),
        ),
      ),
      const SizedBox(width: 8),
      _CircleAction(
        icon: Icons.call_end,
        tooltip: l10n.callDecline,
        background: theme.colorScheme.error,
        foreground: theme.colorScheme.onError,
        onPressed: widget.onDecline,
      ),
      const SizedBox(width: 10),
      _CircleAction(
        icon: widget.ring.isVideo ? Icons.videocam : Icons.call,
        tooltip: l10n.callAnswer,
        // Answer is the affirmative action and green is what every calling
        // product uses for it; the scheme's primary is not reliably distinct
        // from the decline colour across this app's themes.
        background: const Color(0xFF2E7D32),
        foreground: Colors.white,
        onPressed: widget.onAnswer,
      ),
    ],
  );
}

/// A round call action, sized to be an easy target on a phone.
class _CircleAction extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final Color background;
  final Color foreground;
  final VoidCallback onPressed;

  const _CircleAction({
    required this.icon,
    required this.tooltip,
    required this.background,
    required this.foreground,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) => Semantics(
    // No Tooltip. On the CanvasKit web renderer a Tooltip's overlay is the other
    // widget that paints a grey rectangle over the card on hover, and a round
    // answer or decline button does not need a hover hint — the icon says it,
    // and the label a screen reader needs is carried here.
    button: true,
    label: tooltip,
    child: Material(
      color: background,
      shape: const CircleBorder(),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onPressed,
        child: SizedBox(
          width: 48,
          height: 48,
          child: Icon(icon, color: foreground, size: 22),
        ),
      ),
    ),
  );
}

/// The offer to return to a call a reload interrupted.
///
/// Deliberately quieter than the ring card: nothing is ringing. It states the
/// fact and offers the way back; the tap is what finds out whether the call is
/// still there, and a call that is not is left as quietly as it was offered.
class _ReturnCard extends StatelessWidget {
  final RejoinOffer offer;
  final VoidCallback onReturn;
  final VoidCallback onEnd;

  const _ReturnCard({
    required this.offer,
    required this.onReturn,
    required this.onEnd,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    matrix.Logs().i('ReturnCard building for ${offer.room.id}');
    final theme = Theme.of(context);
    final l10n = L10n.of(context);
    final peerId = offer.room.directChatMatrixID;
    final peer = peerId == null
        ? null
        : offer.room.unsafeGetUserFromMemoryOrFallback(peerId);
    final name =
        peer?.calcDisplayname() ?? offer.room.getLocalizedDisplayname();

    // The same decorated box as the ring card, for the same web-renderer
    // reason: a clipped, elevated Material repaints grey on hover there.
    return DecoratedBox(
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.4),
            blurRadius: 24,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
        child: Row(
          children: [
            Avatar(
              mxContent: peer?.avatarUrl,
              name: name,
              size: 44,
              showPresence: false,
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    name,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  Text(
                    l10n.callReturnOffer,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            // Both controls are built the way the round call actions above
            // are, and for the two reasons this file already states. NEVER a
            // Tooltip: this banner is mounted above the router's Navigator,
            // so nothing here has an Overlay ancestor, and the throw takes
            // the whole banner down -- including the ring card beside it. And
            // never a Material that carries elevation or a clip: on the
            // CanvasKit web renderer such a Material repaints its region as
            // an opaque grey rectangle the moment a child changes, which a
            // HOVER does, and the grey box swallows the card. FilledButton
            // and IconButton each bring one, which is exactly what appeared
            // over this banner on hover.
            // Red, and it MEANS it: the other person is waiting out their
            // reconnecting window, and this tells them the answer.
            _FlatAction(
              icon: Icons.call_end,
              label: l10n.callHangUp,
              onPressed: onEnd,
              background: const Color(0xFFD32F2F),
              foreground: Colors.white,
            ),
            const SizedBox(width: 8),
            _FlatAction(
              icon: Icons.call,
              label: l10n.callReturn,
              onPressed: onReturn,
              background: theme.colorScheme.primary,
              foreground: theme.colorScheme.onPrimary,
              showLabel: true,
            ),
          ],
        ),
      ),
    );
  }
}

/// A banner control with no elevation and no clip.
///
/// The rule this file keeps relearning: on the CanvasKit web renderer a
/// Material that carries elevation or a clip repaints its whole region as an
/// opaque grey rectangle whenever a child changes -- and a hover is a child
/// changing. Material's own buttons (FilledButton, IconButton) each bring
/// one, so the banner builds its controls from a flat Material and an InkWell
/// instead, exactly as the round answer and decline actions do. The label a
/// screen reader needs rides on Semantics, never a Tooltip: there is no
/// Overlay above the router for one to live in.
class _FlatAction extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onPressed;
  final Color background;
  final Color foreground;
  final bool showLabel;

  const _FlatAction({
    required this.icon,
    required this.label,
    required this.onPressed,
    required this.background,
    required this.foreground,
    this.showLabel = false,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      button: true,
      label: label,
      child: Material(
        // No elevation, no clipBehavior: both are the grey box.
        color: background,
        shape: const StadiumBorder(),
        child: InkWell(
          customBorder: const StadiumBorder(),
          onTap: onPressed,
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: showLabel ? 16 : 10,
              vertical: 10,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 18, color: foreground),
                if (showLabel) ...[
                  const SizedBox(width: 8),
                  Text(
                    label,
                    style: theme.textTheme.labelLarge?.copyWith(
                      color: foreground,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
