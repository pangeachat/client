import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';

import 'package:matrix/matrix.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

import 'package:fluffychat/features/activity_sessions/activity_call_finisher.dart';
import 'package:fluffychat/features/activity_sessions/activity_room_extension.dart';
import 'package:fluffychat/features/bot/utils/bot_name.dart';
import 'package:fluffychat/features/bot_call/bot_call_controller.dart';
import 'package:fluffychat/features/bot_call/bot_call_recording.dart';
import 'package:fluffychat/features/bot_call/bot_call_repo.dart';
import 'package:fluffychat/features/bot_call/live_voice_engine.dart';
import 'package:fluffychat/features/bot_call/openai_realtime_webrtc_engine.dart';
import 'package:fluffychat/features/dosage/dosage_audio_category.dart';
import 'package:fluffychat/features/dosage/dosage_audio_signals.dart';
import 'package:fluffychat/features/languages/p_language_store.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/routes/chat/calls/call_audio_opus.dart';
import 'package:fluffychat/routes/chat/calls/call_half_in_flight.dart';
import 'package:fluffychat/routes/chat/calls/call_panel.dart';
import 'package:fluffychat/routes/chat/calls/call_service.dart';
import 'package:fluffychat/routes/chat/calls/shell_call.dart';
import 'package:fluffychat/routes/chat/recording_view_model.dart';

import 'package:pangea_call_capture/pangea_call_capture.dart'
    show CallForegroundControl;

/// The one live call with Pangea Bot, joining the engine, the controller,
/// the recording and the finisher's record of kind `bot` (Phase 3 design,
/// section 4). The session screen shows it while [active] is for its room.
class BotCallSession extends ChangeNotifier implements ShellCall {
  /// The bot call running now, if any. One at a time.
  static final ValueNotifier<BotCallSession?> active = ValueNotifier(null);

  /// The bot call [roomId]'s session screen presents: its panel covers that
  /// screen while this is non-null.
  static BotCallSession? presentedIn(String roomId) {
    final session = active.value;
    return session != null && session.sessionRoomId == roomId ? session : null;
  }

  final String sessionRoomId;
  final ActivityCallFinisher _finisher;
  final LiveVoiceEngine _engine;
  final BotCallRecording _recording;
  late final BotCallController controller;

  String? _recordId;
  bool _everConnected = false;

  /// Hung up before it connected: a cancel, not a failure to report.
  bool _cancelled = false;
  DateTime? connectedAt;
  @override
  bool muted = false;

  /// The activity's language by name, for a hint; its code when the name is
  /// not known.
  static String _languageName(Room room) {
    final code = room.activityPlan?.req.targetLanguage;
    if (code == null) return 'the language the learner is practising';
    return PLanguageStore.byLangCode(code)?.displayName ?? code;
  }

  /// "Say that again, slower" (see [BotCallController.repeatLastLine]).
  bool get canRepeat => controller.canRepeat;
  void repeatLastLine() => controller.repeatLastLine();

  /// A sentence the learner could say next (see
  /// [BotCallController.requestHint]). The control asks for one, or puts away
  /// the one showing.
  bool get canToggleHint => hint.value != null || controller.canHint;
  void toggleHint() =>
      hint.value != null ? controller.hideHint() : controller.requestHint();
  ValueListenable<String?> get hint => controller.hint;

  /// Whether the bot's words show under its face. Kept for this call only.
  static const captionsOnByDefault = true;
  bool captions = captionsOnByDefault;

  /// The bot's voice and the learner's microphone, 0 to 1, for the face. The
  /// avatar reads them every frame; they never notify this session, so the
  /// panel does not rebuild for them. Its timer is refreshed by the
  /// controller's once-a-second tick, which reaches the panel via [_onChange].
  final ValueNotifier<double> botLevel = ValueNotifier(0);
  final ValueNotifier<double> micLevel = ValueNotifier(0);
  Timer? _levels;

  BotCallSession._(
    this.sessionRoomId,
    this._finisher, {
    LiveVoiceEngine? engine,
    CallForegroundControl? foreground,
    this.labels,
    this.serviceBound = serviceKeptFor,
    CallAudioEncoder? encodeAudio,
    BotCallRecording? recording,
    RequestBotCall? grant,
  }) : _engine = engine ?? OpenAiRealtimeWebRtcEngine(),
       _recording = recording ?? BotCallRecording(encodeAudio: encodeAudio),
       _grant = grant,
       _foreground =
           foreground ??
           (!kIsWeb && Platform.isAndroid
               ? const CallForegroundControl()
               : null),
       room =
           _finisher.client.getRoomById(sessionRoomId) ??
           Room(id: sessionRoomId, client: _finisher.client) {
    controller = BotCallController(
      engine: _engine,
      requestCall: _requestCall,
      onItem: (item) {
        final id = _recordId;
        if (id != null) unawaited(_finisher.botCallItem(id, item));
      },
      onEnded: (end) => unawaited(_ended(end)),
      // Turns and lines stamped on the recording's clock, so each lands at
      // its place in the recording.
      nowMs: _recording.nowMs,
      // A hint is written in the activity's language, at the learner's
      // level.
      hintLanguage: _languageName(room),
      learnerLevel: BotCallRepo.learnerCefr()?.string,
      // What the call used, for the cost table; a test grant posts nothing.
      postUsage: _grant == null ? BotCallRepo.postUsage : null,
    )..addListener(_onChange);
  }

  /// Starts a call with the bot for [sessionRoomId]. Throws [BotCallRefused]
  /// on a refusal and anything else when the call could not start; a call
  /// granted and then lost ends as a drop on its own.
  /// A session over [engine], not started, for tests of the shell.
  @visibleForTesting
  factory BotCallSession.forTest(
    String sessionRoomId,
    ActivityCallFinisher finisher,
    LiveVoiceEngine engine, {
    CallForegroundControl? foreground,
    Duration serviceBound = serviceKeptFor,
    BotCallRecording? recording,
    RequestBotCall? grant,
  }) => BotCallSession._(
    sessionRoomId,
    finisher,
    engine: engine,
    foreground: foreground,
    serviceBound: serviceBound,
    recording: recording,
    grant: grant,
  );

  /// Stands in for choreo's grant in tests.
  final RequestBotCall? _grant;

  /// Android's ongoing-call service and notification, as a friend call's:
  /// what keeps the call alive in the background, with Hang up and Mute.
  /// Null on every other platform.
  final CallForegroundControl? _foreground;

  /// The notification's two texts from the app's translations (the mute
  /// button and the channel name), as a friend call passes them.
  final ({String mute, String channel})? labels;

  int _foregroundGeneration = 0;
  int? _actionEpoch;

  /// Refuses another call while one with Pangea Bot is live: one call at a
  /// time, the friend call's own rule ([AlreadyInACall]).
  static void refuseWhileLive() {
    if (active.value != null) throw const AlreadyInACall();
  }

  /// Ends a live bot call because its account or the app's root is going
  /// away: a drop (nothing finished, the call owed back), which releases the
  /// microphone, the connection, the Android service and its actions. Only
  /// the call owned by [finisher] (its account) when given.
  static Future<void> endForTeardown({ActivityCallFinisher? finisher}) async {
    final live = active.value;
    if (live == null) return;
    if (finisher != null && !identical(live._finisher, finisher)) return;
    active.value = null;
    await live.controller.close(BotCallEnd.drop);
  }

  static Future<void> start(
    ActivityCallFinisher finisher,
    String sessionRoomId, {
    ({String mute, String channel})? labels,
  }) async {
    if (active.value != null) return;
    // The call takes the microphone, as a call with a person does.
    RecordingViewModelState.endForCall();
    final session = BotCallSession._(
      sessionRoomId,
      finisher,
      labels: labels,
      // Its recording uploads as Ogg Opus, as every call's does.
      encodeAudio: encodeCallAudioOpus,
    );
    active.value = session;
    try {
      await session.controller.start();
    } catch (_) {
      if (identical(active.value, session)) active.value = null;
      if (session._cancelled) return;
      rethrow;
    }
  }

  Future<BotCallGrant> _requestCall(String offerSdp, String? refund) async {
    final grant =
        await (_grant?.call(offerSdp, refund) ??
            BotCallRepo.start(
              sessionRoomId: sessionRoomId,
              offerSdp: offerSdp,
              refundLedgerId: refund,
            ));
    try {
      _recordId = await _finisher.beginBotCall(
        sessionRoomId: sessionRoomId,
        callId: grant.callId,
      );
      if (_recordId == null) {
        throw StateError('No account to keep the bot call for');
      }
    } catch (_) {
      // Granted but never run: owed back with the next request. The refund
      // this request carried was spent by the grant.
      BotCallRefund.hold(grant.ledgerId);
      rethrow;
    }
    return grant;
  }

  void _onChange() {
    if (controller.connected && !_everConnected) {
      _everConnected = true;
      connectedAt = DateTime.now();
      _levels = Timer.periodic(const Duration(milliseconds: 100), (_) {
        unawaited(_poll());
      });
      unawaited(_startForeground());
    }
    notifyListeners();
  }

  /// The face's level, and the tracks to record as they arrive.
  Future<void> _poll() async {
    final mic = _engine.micTrack;
    if (mic != null) unawaited(_recording.recordLearner(mic));
    final bot = _engine.botTrack;
    if (bot != null) unawaited(_recording.recordBot(bot));
    final levels = await Future.wait([_engine.botLevel(), _engine.micLevel()]);
    if (_levels == null) return;
    micLevel.value = muted ? 0 : levels[1] ?? 0;
    botLevel.value = levels[0] ?? 0;
  }

  @override
  void toggleMute() {
    muted = !muted;
    _engine.setMuted(muted);
    notifyListeners();
  }

  void toggleCaptions() {
    captions = !captions;
    notifyListeners();
  }

  @override
  Future<void> hangUp() {
    if (!_everConnected) _cancelled = true;
    return controller.close(BotCallEnd.hangUp);
  }

  // ---------------------------------------------------- the app's call shell

  /// The session room, held from the start so the tile keeps working (and
  /// can hang up) even if the room leaves the client mid-call.
  @override
  final Room room;

  @override
  String get homeRoomId => sessionRoomId;

  User get _bot =>
      room.unsafeGetUserFromMemoryOrFallback(BotName.byEnvironment);

  @override
  String get name => _bot.calcDisplayname();

  @override
  Uri? get avatarUrl => _bot.avatarUrl;

  @override
  String get userId => BotName.byEnvironment;

  /// The timer: time talked, and in the last minute the time left.
  @override
  String statusLine(L10n l10n) {
    if (connectedAt == null) return l10n.callConnecting;
    if (!controller.connected) return l10n.callReconnecting;
    if (controller.sayHello) return l10n.botCallSayHello;
    return clockLine(l10n)!;
  }

  /// The call's clock, or what is left of it through its last minute. Null
  /// while [statusLine] has something to say in words instead.
  String? clockLine(L10n l10n) {
    final since = connectedAt;
    if (since == null || !controller.connected || controller.sayHello) {
      return null;
    }
    final left = controller.remaining;
    if (left <= const Duration(minutes: 1)) {
      return l10n.callTimeLeft(formatCallDuration(left));
    }
    return formatCallDuration(DateTime.now().difference(since));
  }

  @override
  bool get canToggleMute => controller.connected;

  bool _over = false;

  @override
  bool get isOver => _over;

  @override
  bool get showingSummary => false;

  @override
  bool get fullscreen => false;

  int _presenters = 0;

  @override
  bool get hasPresenter => _presenters > 0;

  /// The session screen's panel is showing this call: the floating tile
  /// stands down while it is.
  void attachPresenter() {
    _presenters++;
    _notifyAfterFrame();
  }

  void detachPresenter() {
    if (_presenters == 0) return;
    _presenters--;
    _notifyAfterFrame();
  }

  /// Presenters come and go while frames are built; the tile hears of it
  /// after the frame, never in the middle of one.
  void _notifyAfterFrame() {
    SchedulerBinding.instance
      ..addPostFrameCallback((_) => notifyListeners())
      // A frame is due either way, so the change is not left waiting for one.
      ..ensureVisualUpdate();
  }

  /// Minimized to the tile under the activity's goals, so the learner sees
  /// the activity while they talk.
  bool get minimized => _minimized;
  bool _minimized = false;

  void minimize() {
    if (_minimized || _over) return;
    _minimized = true;
    notifyListeners();
  }

  /// Back to the full panel.
  @override
  void expand() {
    if (!_minimized) return;
    _minimized = false;
    notifyListeners();
  }

  @override
  void showFullscreen() {}

  /// Starts the ongoing-call service once the call is up (the microphone is
  /// granted by then), with the notification's Hang up and Mute.
  Future<void> _startForeground() async {
    final foreground = _foreground;
    if (foreground == null) return;
    _actionEpoch = foreground.onAction((action) {
      if (_over) return;
      switch (action) {
        case 'hangup':
          unawaited(hangUp());
        case 'mute':
          toggleMute();
      }
    });
    try {
      final generation = await foreground.start(
        peer: name,
        video: false,
        muteLabel: labels?.mute ?? '',
        channelName: labels?.channel ?? '',
      );
      if (generation == 0) {
        Logs().w('The ongoing-call service did not start for a bot call');
        await _stopForeground();
        return;
      }
      _foregroundGeneration = generation;
      // Let go while the platform was answering: stopped now. Not merely
      // ended: the service is kept until the ended call is saved.
      if (_serviceReleased) await _stopForeground();
    } catch (e, s) {
      ErrorHandler.logError(e: e, s: s, data: {});
      // No service to route actions for: the claim is let go.
      await _stopForeground();
    }
  }

  /// Set once the ended call's work is done and the service is let go.
  bool _serviceReleased = false;

  Future<void> _stopForeground() async {
    final foreground = _foreground;
    final epoch = _actionEpoch;
    _actionEpoch = null;
    if (foreground == null) return;
    if (epoch != null) foreground.clearActionHandler(epoch);
    final generation = _foregroundGeneration;
    _foregroundGeneration = 0;
    if (generation == 0) return;
    try {
      await foreground.stop(generation: generation);
    } catch (e, s) {
      ErrorHandler.logError(e: e, s: s, data: {});
    }
  }

  /// The longest the ongoing-call service is kept for an ended call's save:
  /// the finisher's own budget for posting a call's recording, the longest
  /// wait a pass has. Past it the save goes on without the service, as it
  /// did before the service was kept for it.
  static const serviceKeptFor = kCallAudioUploadSessionBudget;

  /// [serviceKeptFor], shorter only in tests.
  final Duration serviceBound;

  Future<void> _ended(BotCallEnd end) async {
    _over = true;
    _levels?.cancel();
    _levels = null;
    // The call's minutes, under the session as its turns are, through the
    // same report a friend call's use, at the end and waiting on nothing.
    final talkStartedAt = connectedAt;
    if (talkStartedAt != null) {
      final client = _finisher.client;
      // And what the learner heard of the bot, as call listening under the
      // same session. Recorded first, so the flush the call time starts
      // carries it. Nothing when the bot never spoke.
      DosageAudioSignals.recordPlayback(
        category: DosageListeningCategory.callRecording,
        roomId: sessionRoomId,
        elapsed: controller.botSpokenTime,
        userId: client.userID,
        accessToken: client.accessToken,
      );
      DosageAudioSignals.recordCall(
        roomId: sessionRoomId,
        callKey: controller.callId,
        deviceId: client.deviceID,
        talkStartedAt: talkStartedAt,
        connected: DateTime.now().difference(talkStartedAt),
        userId: client.userID,
        accessToken: client.accessToken,
      );
    }
    if (identical(active.value, this)) active.value = null;
    // The ongoing-call service is what keeps the app running in the
    // background, where a call often ends (the time limit, Hang up from the
    // notification, a drop). It is let go only after the finisher's pass
    // over this call (the recording copied, the card written, the finish
    // request sent) or after [serviceBound], whichever is first. Released
    // any earlier, Android freezes the app within seconds and nothing is
    // saved until the learner opens it again.
    final endedAt = Stopwatch()..start();
    try {
      await _save(end, endedAt).timeout(
        serviceBound,
        onTimeout: () => ErrorHandler.logError(
          e: StateError(
            'A bot call was still being saved when its ongoing-call '
            'service was let go',
          ),
          data: {'sessionRoomId': sessionRoomId},
          level: SentryLevel.warning,
        ),
      );
    } finally {
      _serviceReleased = true;
      await _stopForeground();
      Logs().w(
        'Bot call in $sessionRoomId: service released '
        '${endedAt.elapsedMilliseconds} ms after the end',
      );
    }
    controller.removeListener(_onChange);
    controller.dispose();
  }

  /// Stops the recording and hands the ended call to the finisher, then waits
  /// for its pass. Never throws: it can outlive the wait in [_ended].
  Future<void> _save(BotCallEnd end, Stopwatch endedAt) async {
    // Stage lines, ids and numbers only: where the time after a call goes.
    void stage(String what) => Logs().w(
      'Bot call in $sessionRoomId: $what at '
      '${endedAt.elapsedMilliseconds} ms after the end',
    );
    try {
      final id = _recordId;
      // The finisher hears of the end first, so the session looks
      // finishing (saving, no call, no "I'm done!") from the moment the
      // call ends, not once the recorder has stopped. It holds the
      // recording's copy until the recorder hands the file over.
      if (id != null) {
        // Not awaited: the recorder stops now, alongside, so the recording
        // is not held open by the finisher's pass.
        unawaited(
          _finisher
              .botCallEnded(id, end)
              .then(
                (_) => stage('finisher told'),
                onError: (Object e, StackTrace s) =>
                    ErrorHandler.logError(e: e, s: s, data: {}),
              ),
        );
      }
      BotCallRecordingResult? result;
      final stopping = Stopwatch()..start();
      try {
        result = await _recording.stop();
        stage(
          'recording stopped (${result?.wav.length ?? 0} bytes, '
          '${stopping.elapsedMilliseconds} ms)',
        );
      } catch (e, s) {
        ErrorHandler.logError(e: e, s: s, data: {});
      }
      if (id != null) {
        try {
          _finisher.botRecordingDone(
            id,
            result,
            neverConnected: !_everConnected,
          );
        } catch (e, s) {
          ErrorHandler.logError(e: e, s: s, data: {});
        }
      }
      await _finisher.run();
      stage('pass done');
    } catch (e, s) {
      ErrorHandler.logError(e: e, s: s, data: {});
    }
  }
}
