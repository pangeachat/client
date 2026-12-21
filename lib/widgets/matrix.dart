import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'package:app_links/app_links.dart';
import 'package:collection/collection.dart';
import 'package:desktop_notifications/desktop_notifications.dart';
import 'package:image_picker/image_picker.dart';
import 'package:just_audio/just_audio.dart';
import 'package:matrix/encryption.dart';
import 'package:matrix/matrix.dart';
import 'package:pangea_call_capture/pangea_call_capture.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:provider/provider.dart';
import 'package:sentry_flutter/sentry_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:universal_html/html.dart' as html;
import 'package:url_launcher/url_launcher_string.dart';

import 'package:fluffychat/config/app_config.dart';
import 'package:fluffychat/features/activity_sessions/activity_auto_save_service.dart';
import 'package:fluffychat/features/activity_sessions/activity_call_finisher.dart';
import 'package:fluffychat/features/activity_sessions/activity_call_seats.dart';
import 'package:fluffychat/features/activity_sessions/activity_roles_state_repair.dart';
import 'package:fluffychat/features/activity_sessions/play_level.dart';
import 'package:fluffychat/features/activity_sessions/play_with_bot_intent.dart';
import 'package:fluffychat/features/analytics_data/analytics_data_service.dart';
import 'package:fluffychat/features/bot_call/bot_call_session.dart';
import 'package:fluffychat/features/connection_status/connection_status_controller.dart';
import 'package:fluffychat/features/dosage/dosage_audio_buffer.dart';
import 'package:fluffychat/features/dosage/dosage_engagement_tracker.dart';
import 'package:fluffychat/features/languages/language_constants.dart';
import 'package:fluffychat/features/languages/locale_provider.dart';
import 'package:fluffychat/features/navigation/route_facts.dart';
import 'package:fluffychat/features/navigation/route_paths.dart';
import 'package:fluffychat/features/navigation/workspace_nav.dart';
import 'package:fluffychat/features/notifications/nse_session.dart';
import 'package:fluffychat/features/overlay/any_state_holder.dart';
import 'package:fluffychat/features/quests/mission_xp_cache.dart';
import 'package:fluffychat/features/shared_signin/shared_signin_web.dart';
import 'package:fluffychat/features/tutorials/tutorial_overlay_controller.dart';
import 'package:fluffychat/features/user/user_controller.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/config/dev_login.dart';
import 'package:fluffychat/pangea/common/config/environment.dart';
import 'package:fluffychat/pangea/common/controllers/pangea_controller.dart';
import 'package:fluffychat/pangea/common/network/pangea_http_exception.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/pangea/common/utils/p_vguard.dart';
import 'package:fluffychat/pangea/common/utils/suspension_gate.dart';
import 'package:fluffychat/pangea/morphs/grammar_constructs_provider.dart';
import 'package:fluffychat/routes/chat/calls/active_call.dart' show CallStage;
import 'package:fluffychat/routes/chat/calls/call_audio_pending_store.dart';
import 'package:fluffychat/routes/chat/calls/call_notification.dart';
import 'package:fluffychat/routes/chat/calls/call_record.dart';
import 'package:fluffychat/routes/chat/calls/call_ringing_ask.dart';
import 'package:fluffychat/routes/chat/calls/call_service.dart';
import 'package:fluffychat/routes/chat/calls/call_session.dart' as call_ui;
import 'package:fluffychat/routes/chat/calls/ios_call_screen.dart';
import 'package:fluffychat/routes/chat/calls/recording_transcription.dart';
import 'package:fluffychat/routes/chat/calls/transcript_repo.dart';
import 'package:fluffychat/routes/chat/calls/whole_call_transcriber.dart';
import 'package:fluffychat/routes/chat/events/utils/pending_reports.dart';
import 'package:fluffychat/routes/chat/recording_view_model.dart';
import 'package:fluffychat/utils/client_manager.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:fluffychat/utils/push_helper.dart';
import 'package:fluffychat/utils/reconnecting_http_client.dart';
import 'package:fluffychat/utils/uia_request_manager.dart';
import 'package:fluffychat/widgets/adaptive_dialogs/screen_size_warning_dialog.dart';
import 'package:fluffychat/widgets/adaptive_dialogs/show_ok_cancel_alert_dialog.dart';
import 'package:fluffychat/widgets/announcing_snackbar.dart';
import 'package:fluffychat/widgets/fluffy_chat_app.dart';
import '../config/setting_keys.dart';
import '../routes/settings/settings_device/key_verification_dialog.dart';
import '../utils/account_bundles.dart';
import '../utils/background_push.dart';
import 'local_notifications_extension.dart';

import 'package:fluffychat/routes/chat/calls/call_leave_guard_stub.dart'
    if (dart.library.js_interop) 'package:fluffychat/routes/chat/calls/call_leave_guard_web.dart';

// #Pangea
// Pangea#

// import 'package:flutter_secure_storage/flutter_secure_storage.dart';

class Matrix extends StatefulWidget {
  final Widget? child;

  final List<Client> clients;

  final Map<String, String>? queryParameters;

  final SharedPreferences store;

  const Matrix({
    this.child,
    required this.clients,
    required this.store,
    this.queryParameters,
    super.key,
  });

  @override
  MatrixState createState() => MatrixState();

  /// Returns the (nearest) Client instance of your application.
  static MatrixState of(BuildContext context) =>
      Provider.of<MatrixState>(context, listen: false);
}

class MatrixState extends State<Matrix> with WidgetsBindingObserver {
  int _activeClient = -1;
  String? activeBundle;
  // #Pangea
  static late PangeaController pangeaController;

  /// Whether [pangeaController] has been assigned yet.
  ///
  /// It is assigned in [initState], after `initMatrix()`, but widgets build —
  /// and repos are reached from `build()` — before that runs. Reading the
  /// field first throws `LateInitializationError`, which escapes any caller
  /// that is not already inside a try/catch.
  ///
  /// Dart exposes no initialization check for a `late` field, so the read is
  /// the test. Caught untyped on purpose: the error the runtime throws is
  /// `LateError` from `dart:_internal`, which application code cannot name.
  static bool get isPangeaControllerInitialized {
    try {
      pangeaController;
      return true;
    } catch (_) {
      return false;
    }
  }

  static PangeaAnyState pAnyState = PangeaAnyState();

  /// App-scoped, beside [pAnyState] because a tutorial's spotlight is an entry
  /// in that registry: one controller so that two sequences can never contend
  /// for the single blocking overlay, and so a sequence can outlive the screen
  /// it started on. See tutorials.instructions.md.
  static TutorialOverlayController tutorialOverlayController =
      TutorialOverlayController();

  /// Not `late`: [dispose] cancels it unconditionally, so an [initState] that
  /// never reached its assignment would crash teardown with a
  /// LateInitializationError that buries whatever actually failed.
  StreamSubscription? _uriListener;

  final Map<String, AnalyticsDataService> _analyticsServices = {};
  final Map<String, ActivityAutoSaveService> _activityAutoSaveServices = {};
  final Map<String, ActivityCallFinisher> _activityCallFinishers = {};
  final Map<String, ActivityRolesStateRepair> _activityRolesStateRepairs = {};
  final Map<String, PendingReportReplay> _pendingReportReplays = {};
  final Map<String, CallService> _callServices = {};

  /// Accounts whose services are being torn down, mapped to the in-flight
  /// disposal. Concurrent teardowns coalesce onto ONE disposal (no double-
  /// dispose), and [analyticsDataService] refuses to resurrect a service while
  /// its account is closing — the entries stay in their maps until disposal
  /// finishes, so a queued rebuild reads the closing service rather than
  /// creating a fresh one that would outlive the account and leak.
  final Map<String, Future<void>> _disposingServices = {};

  /// Client names currently unwinding from a `loggedOut` event: from the
  /// moment the state change is observed until the client has been removed
  /// from [Matrix.clients] and its subscriptions cancelled ([_registerSubs]'s
  /// `loggedOut` branch below). That teardown awaits unrelated async work
  /// (e.g. the analytics update in `handleLoginStateChange`) before it even
  /// starts, so `client.isLogged() == false` alone does not prove the client
  /// is safe to hand back to a new login — [getLoginClient] must never reuse
  /// one still in this set, or the new login silently loses its
  /// `onLoginStateChanged` listener and the login dialog never closes
  /// (#8514).
  final Set<String> _clientsTearingDown = {};
  // Pangea#
  SharedPreferences get store => widget.store;

  XFile? loginAvatar;
  String? loginUsername;
  bool? loginRegistrationSupported;

  BackgroundPush? backgroundPush;
  // #Pangea
  ValueNotifier<int> notifPermissionNotifier = ValueNotifier(0);
  // Pangea#

  // #Pangea
  /// The account [client] last resolved, retained so the getter keeps its
  /// non-null contract while [Matrix.clients] holds none.
  ///
  /// Single-account logout empties that list (the `loggedOut` branch of
  /// [_registerSubs]) and routes straight to `/home`, so every widget building
  /// that route — auth guards, presence builders, the lifecycle observer —
  /// reads [client] against an empty list. Handing back the account that just
  /// logged out is truthful rather than silent: `isLogged()` is false, so
  /// callers gate to the login screen exactly as they would for any signed-out
  /// account, instead of the getter throwing `Bad state: No element` (#8368).
  ///
  /// Only ever a last resort — a live account in [Matrix.clients] always wins,
  /// so the next login is never shadowed by the account it replaced.
  Client? _lastResolvedClient;
  // Pangea#

  Client get client {
    if (_activeClient < 0 || _activeClient >= widget.clients.length) {
      // #Pangea
      final fallback = currentBundle?.firstOrNull ?? _lastResolvedClient;
      if (fallback == null) {
        // Unreachable via ClientManager.getClients, which always yields at
        // least one client. Named loudly so it can never read as the empty
        // bundle above.
        throw StateError('MatrixState.client read before any client existed');
      }
      fallback.homeserver = AppConfig.defaultHomeserverUri;
      return _lastResolvedClient = fallback;
      // Pangea#
    }

    // #Pangea
    final activeClient = widget.clients[_activeClient];
    activeClient.homeserver = AppConfig.defaultHomeserverUri;
    return _lastResolvedClient = activeClient;
    // Pangea#
  }

  // #Pangea
  AnalyticsDataService get analyticsDataService {
    final name = client.clientName;
    // A service being torn down stays in its map until disposal finishes (see
    // [disposeAccountServices]), so an access mid-teardown returns the SAME
    // closing service — never a fresh one that would boot a DB, wait forever for
    // a login that isn't coming, and outlive the account. Only create when the
    // account is genuinely present and NOT closing.
    final existing = _analyticsServices[name];
    if (existing != null) return existing;
    Logs().w(
      'Tried to access AnalyticsDataService for client $name, but it does not exist.',
    );
    final created = AnalyticsDataService(client);
    _analyticsServices[name] = created;
    return created;
  }

  /// The EXISTING analytics service for a SPECIFIC account (or null), without the
  /// active-client getter's create-on-miss. Callers that captured one account up
  /// front (e.g. the logout path) use this so they save/flush that account's
  /// analytics even if the active client switched mid-flow — never the wrong
  /// account's, and never resurrecting a service for a closing one.
  AnalyticsDataService? analyticsServiceFor(String clientName) =>
      _analyticsServices[clientName];

  /// The active account's EXISTING analytics service, or null before it is
  /// created — never the create-on-miss of [analyticsDataService], whose
  /// constructor starts the service's init.
  AnalyticsDataService? get analyticsServiceIfExists =>
      _analyticsServices[client.clientName];

  /// This account's calling service.
  ///
  /// One per account and never rebuilt while the account lives: the SDK's [VoIP]
  /// is per-client and identifies our membership by instance, so a second one
  /// would lose track of a call the first is still in. The service itself is
  /// inert until something asks it to call — it holds no media and constructs
  /// no [VoIP] on creation.
  CallService get callService => callServiceFor(client.clientName);

  /// The calling service for a SPECIFIC account, created on first use.
  ///
  /// Unlike [analyticsDataService] this needs no closing-account guard:
  /// [disposeAccountServices] removes the entry, and a service created after
  /// that point owns nothing that could outlive the account.
  CallService callServiceFor(String clientName) =>
      _callServices[clientName] ??= _newCallService(
        // The same last-resort the [client] getter keeps: a single-account
        // logout empties `clients` while widgets are still building against
        // it, and a service that throws `Bad state: No element` from a
        // rebuild takes the whole route down. An account on its way out
        // resolves to itself; every live account still wins on name.
        widget.clients.firstWhere(
          (c) => c.clientName == clientName,
          orElse: () => client,
        ),
      );

  CallService _newCallService(Client client) => CallService(
    client,
    recordingTranscriptEnabled: Environment.callRecordingTranscript,
  )..fillPeerHalves = _fillPeerHalves;

  void _fillPeerHalves(Room room, String callKey) {
    if (!Environment.callRecordingTranscript) return;
    Future<void> fill() async {
      // The transcriber gates on this too; checked first here so a learner it
      // would not run for costs no lookup.
      if (!_isSubscribed()) return;
      // Only the room and the key are known here, so whether the call was
      // played as an activity is read off its ring: such a call is held to
      // the L2, as its own halves were.
      final activity = await callPlayedAsActivity(
        fetch: relationsFetcherFor(room.client),
        roomId: room.id,
        callKey: callKey,
      );
      await WholeCallTranscriber.forCall(
        room: room,
        transcribe: callAudioTranscriberFor(room.client),
        isSubscribed: _isSubscribed,
        peerLanguages: _peerCallLanguages,
        allowSpeakerL1: !activity,
      ).transcribeAtCallEnd(callKey);
    }

    unawaited(
      fill().catchError((Object e, StackTrace s) {
        Logs().w('Could not fill in a call transcript', e, s);
        // The peer halves of this call stay untranscribed. Nothing else
        // reports it: the activity check throws rather than guess, and the
        // relations read has no reporter.
        CallTranscriptFillFailed.report(e, s, callKey: callKey);
      }),
    );
  }

  bool _isSubscribed() =>
      pangeaController.subscriptionController.showSubscriptionGatedContent;

  Future<({String? l1, String? l2})> _peerCallLanguages(String userId) async {
    final profile = await pangeaController.userController
        .getPublicAnalyticsProfile(userId);
    return (l1: profile.baseLanguage, l2: profile.targetLanguage);
  }

  // #Pangea
  /// The calling service for a SPECIFIC client OBJECT.
  ///
  /// [callServiceFor] resolves by name and, on a miss, falls back to the
  /// ACTIVE account. That is right for what it was written for — a rebuild
  /// during a single-account logout, where throwing would take the route down
  /// — and wrong for anything scoped to one call, where guessing means acting
  /// as somebody else's account. A call to a second account being declined,
  /// answered or watched as the first is the bug this exists to make
  /// impossible.
  ///
  /// So the account is named by identity, and a cached service is handed back
  /// only if it is really this client's. Names cannot collide between two LIVE
  /// accounts — `ClientManager` stamps each login with a millisecond timestamp
  /// — so a mismatch can only be a leftover from an account that has gone, and
  /// the live client's own service replaces it rather than the caller being
  /// refused for ever. [disposeAccountServices] evicts only the entry it
  /// actually disposed, so that replacement cannot be undone by a teardown
  /// finishing afterwards.
  CallService callServiceForClient(Client client) {
    final existing = _callServices[client.clientName];
    if (existing != null && identical(existing.client, client)) return existing;
    return _callServices[client.clientName] = _newCallService(client);
  }
  // Pangea#

  /// The one call this app is in, if any. Panels and tiles listen here; the
  /// session itself owns the call's lifecycle, so navigation never touches it.
  ///
  /// Held here, above the router, rather than by a page: a page that owned the
  /// call hung it up when the page was disposed, which made leaving the chat
  /// during a call impossible (voice-video-calls.instructions.md, "The call").
  final ValueNotifier<call_ui.CallSession?> activeCall = ValueNotifier(null);

  /// The standing offer to return to a call a reload interrupted.
  ///
  /// App-level state like [activeCall], NOT banner-widget state: the banner
  /// can be re-instantiated around it (theme, locale, lock-screen rebuilds),
  /// and an offer held in one instance's setState died invisible while
  /// another instance rendered. One notifier, read by whichever is live.
  final ValueNotifier<RejoinOffer?> rejoinOffer = ValueNotifier(null);

  /// Bumped whenever the account context changes: an account added by a login,
  /// removed by a logout, or a different one made active.
  ///
  /// [Matrix.clients] is a plain list with no change signal of its own, and
  /// [build] hands the SAME child widget back on every rebuild, so a `setState`
  /// here does not rebuild the subtree — nothing below could learn that an
  /// account had arrived or left. That is invisible for most widgets, which
  /// read the active account on their next build anyway, and fatal for the
  /// incoming-call banner: it holds a subscription per account, and an account
  /// whose ring stream is never subscribed is an account that never rings.
  ///
  /// Covers two different things on purpose. The three mutations of
  /// [Matrix.clients] change WHICH ACCOUNTS RING; [setActiveClient] changes
  /// only which account the rejoin offer belongs to. Listeners reconcile both
  /// and are written to be idempotent, so an active-only change costs a pass
  /// that finds every subscription already in place.
  final ValueNotifier<int> accounts = ValueNotifier(0);

  /// Says the account context changed. Never assigns a meaningful value — the
  /// count is a tick, and listeners re-read [Matrix.clients] themselves.
  void _accountsChanged() => accounts.value++;

  /// Places or answers a call in [room], or brings the existing one back up.
  ///
  /// One call at a time is already the service's rule ([AlreadyInACall]); this
  /// keeps the UI consistent with it: a second ask while a call is up expands
  /// the call rather than failing, and a failed call still on screen is
  /// dismissed to make way for the new one.
  void startCall(
    Room room, {
    required bool video,
    String? notificationEventId,
    String? rejoinMembershipEventId,
    DateTime? rejoinSince,
    String? callerMembershipEventId,

    /// The lifetime of the ring being answered (see
    /// [call_ui.CallSession.start]).
    Duration? answeredRingLifetime,

    /// Whether the call covers the whole app from its first frame, rather than
    /// waiting to be presented inside its own chat. Only a call answered on an
    /// account that is not the active one asks for this: its room belongs to
    /// another account, so there is no chat pane it could be shown in. See
    /// [call_ui.CallSession.fullscreen].
    bool fullscreen = false,

    /// The activity session this call is played for, or null for an ordinary
    /// call. Tags the ring and the call card, and has the activity's finisher
    /// follow the call (activities-by-call plan, section 6).
    String? activityRoomId,
  }) {
    // #Pangea
    // A live call with Pangea Bot is the one call: nothing places or answers
    // another into it, as with a friend call elsewhere.
    BotCallSession.refuseWhileLive();
    // Pangea#
    final existing = activeCall.value;
    if (existing != null) {
      if (existing.isFailed) {
        existing.dismissFailed();
      } else if (existing.isOver) {
        // Between the outcome latch and the deferred handover there is a
        // one-microtask window in which a FINISHED session is still held here.
        // It renders nothing, so expanding it would swallow the new call with
        // no error anywhere. It is stepped over -- but NOT disposed: this
        // branch can run from inside the old call's own notification, and its
        // pending release microtask is the one place its disposal is safe.
        activeCall.value = null;
      } else if (existing.room.client != room.client ||
          existing.room.id != room.id) {
        // A live call somewhere ELSE -- another account, or another room on
        // this one. Expanding it and returning answered nothing and declined
        // nothing: the prompt had already been dismissed, so the caller rang
        // out and wrote a missed call while this learner sat looking at an
        // unrelated call. One call at a time is right; silently swallowing
        // the second one is not, and the callers differ on what to do about
        // it -- answering declines as busy, pressing Call just brings the
        // live call forward -- so this says what happened and lets them
        // decide.
        Logs().w(
          'Refusing a call in ${room.id}: already on one in ${existing.room.id}',
        );
        existing.expand();
        throw const AlreadyInACall();
      } else {
        existing.expand();
        return;
      }
    }
    // The services this call will use, resolved from the call's OWN account
    // rather than from whichever account happens to be active later.
    final accountName = room.client.clientName;
    final callAccount = analyticsServiceFor(accountName);
    // The SAME rule for the languages this call is transcribed against, and
    // for the same reason. A call has no language of its own: it has two
    // halves, each recorded from one device's own microphone and published
    // under one account, and the pair belongs to whichever account publishes
    // the half. Read through `pangeaController.userController` these came from
    // whichever account was FOREGROUNDED when the call started -- and the
    // target language picks the provider chain server-side, so the wrong one
    // does not return an approximation, it returns nothing
    // (pangeachat/.github#410).
    final languages = UserController.languageCodesFor(room.client);
    activeCall.value = call_ui.CallSession.start(
      room: room,
      video: video,
      notificationEventId: notificationEventId,
      rejoinAnchor: rejoinMembershipEventId,
      rejoinSince: rejoinSince,
      callerMembershipEventId: callerMembershipEventId,
      answeredRingLifetime: answeredRingLifetime,
      // By the room's client OBJECT, not its name: the name-keyed getter
      // falls back to the ACTIVE account, and this is the call's own service
      // for its whole life. Resolving it the same way the incoming-call
      // banner does also guarantees they hold the SAME instance -- the SDK's
      // VoIP is per instance, and two would lose track of each other's call.
      callService: callServiceForClient(room.client),
      // Passed into the constructor, NOT toggled afterwards: the assignment
      // to `activeCall` below is what makes GlobalCallTile build, so a session
      // that becomes fullscreen after it would show one frame of the
      // control-less mini tile first.
      fullscreen: fullscreen,
      activityRoomId: activityRoomId,
      // The two strings Android renders for the ongoing call. They can only
      // come from here: the plugin has no translations, and the session has
      // no context.
      platformLabels: (
        mute: L10n.of(context).callMute,
        channel: L10n.of(context).callOngoingChannel,
      ),
      transcribe: callAudioTranscriberFor(room.client),
      userL1: languages.l1 ?? LanguageKeys.unknownLanguage,
      userL2: languages.l2 ?? LanguageKeys.unknownLanguage,
      // The whole-call transcriber's controller seams (#8792), supplied here
      // because this is where the controllers live. Both are read at run time,
      // never cached: `isSubscribed` is the invoker's LIVE entitlement, and the
      // peer languages come from the peer's public analytics profile.
      isSubscribed: _isSubscribed,
      peerLanguages: _peerCallLanguages,
      // Bound to the account that OWNS this call, captured now. Both of
      // these used to be read through the active-account getters at the
      // moment the recording finished, which is minutes later and after the
      // learner may have switched accounts -- so one learner's spoken words
      // could be credited to another's analytics. The call's own room names
      // its account; nothing about that changes while the call runs.
      analytics: (eventId, uses, language) async {
        // Null once that account has been disposed -- logged out mid-call, or
        // torn down while the transcription was still landing. Its analytics
        // have nowhere to go, and the ACTIVE account's service is the one
        // place they must not go.
        final service = callAccount ?? analyticsServiceFor(accountName);
        if (service == null) {
          Logs().w(
            'No analytics service left for $accountName; call speech '
            'from that account is not being credited anywhere',
          );
          return;
        }
        try {
          await service.updateService.addAnalytics(eventId, uses, language);
        } on AnalyticsNotStoredException catch (e) {
          // Said in the call's own terms, so the record knows this one is
          // safe to try again and every other failure is not.
          throw CallAnalyticsNotStored(e.cause);
        }
      },
      onReleased: (session) {
        if (activeCall.value == session) activeCall.value = null;
        session.dispose();
      },
    );
    final session = activeCall.value;
    if (activityRoomId != null && session != null) {
      final finisher = ActivityCallFinisher.forClient(room.client);
      if (finisher == null) {
        ErrorHandler.logError(
          e: StateError('No activity call finisher for a tagged call'),
          data: {},
        );
      } else {
        unawaited(
          finisher.watchCall(
            sessionRoomId: activityRoomId,
            dmRoomId: room.id,
            state: () => ActivityCallState(
              callKey: session.callKey,
              answered: session.hadPeer,
              over:
                  session.isOver ||
                  session.stage == CallStage.ended ||
                  session.stage == CallStage.failed ||
                  session.stage == CallStage.declined,
              finishReason: session.finishReason,
            ),
            listen: (onChange) {
              session.addListener(onChange);
              return () => session.removeListener(onChange);
            },
          ),
        );
      }
    }
  }
  // Pangea#

  /// Answers [ring]: joins its call and, on the account the learner is in,
  /// opens its chat.
  ///
  /// The one way a ring is answered, from the in-app banner and from the
  /// notification that rang while the app was closed, so the two cannot come
  /// to treat the same call differently.
  ///
  /// Deliberately NOT gated on the caller still being visible in Matrix room
  /// state. That read lags a join by seconds, so it was routinely empty at the
  /// moment someone tapped answer -- and answering did nothing at all. The SFU
  /// is the rendezvous point: join it, and let presence decide from there
  /// whether anyone is actually on the other end.
  ///
  /// A ring for an activity session played by call takes a seat in it first
  /// and opens the activity, not the DM ([answerActivityRing]). That answer
  /// is asynchronous: it is held in [activityAnswers] under the ring's event
  /// id until it settles, and asks [activityAnswerWanted] for that id, when
  /// set, whether it is still wanted once the seat is taken. An ordinary ring
  /// is answered before this returns, exactly as before.
  void answerRing(IncomingCallNotification ring) {
    final room = ring.event.room;
    // The account this ring reached must still be signed in. Between the
    // ring and the tap it can have logged out, and starting a call then would
    // run it through whichever account is foregrounded now.
    if (!widget.clients.contains(room.client) || isSigningOut(room.client)) {
      Logs().w('Cannot answer: that account is no longer signed in');
      return;
    }
    // #Pangea
    final activityRoomId = ring.activityRoomId;
    if (activityRoomId != null) {
      final id = ring.event.eventId;
      // One answer per ring: a second tap while the seat is being taken
      // waits on the first rather than racing it for the seat.
      if (activityAnswers.containsKey(id)) return;
      final answering = _answerActivityRing(
        ring,
        activityRoomId,
        stillWanted: activityAnswerWanted.remove(id),
      );
      activityAnswers[id] = answering;
      unawaited(
        answering.whenComplete(() {
          if (identical(activityAnswers[id], answering)) {
            activityAnswers.remove(id);
          }
        }),
      );
      return;
    }
    _answerOrdinaryRing(ring);
  }

  /// Activity answers still settling, by ring event id (see [answerRing]).
  final Map<String, Future<void>> activityAnswers = {};

  /// Whether an activity answer is still wanted once its seat is taken, by
  /// ring event id, set by the caller of [answerRing] before it calls.
  final Map<String, bool Function()> activityAnswerWanted = {};

  /// [answerRing] for a ring that names an activity session.
  Future<void> _answerActivityRing(
    IncomingCallNotification ring,
    String activityRoomId, {
    bool Function()? stillWanted,
  }) {
    final room = ring.event.room;
    final client = room.client;
    void tell(String Function(L10n l10n) text) {
      final context =
          FluffyChatApp.router.routerDelegate.navigatorKey.currentContext ??
          this.context;
      ScaffoldMessenger.of(
        context,
      ).showSnackBarAnnounced(SnackBar(content: Text(text(L10n.of(context)))));
    }

    return answerActivityRing(
      // The same rule [startCall] applies: one call at a time, so a live call
      // elsewhere turns this one down as busy, before any seat is taken.
      busy: () {
        if (BotCallSession.active.value != null) return true;
        final live = activeCall.value;
        return live != null &&
            !live.isFailed &&
            !live.isOver &&
            (live.room.client != client || live.room.id != room.id);
      },
      turnDownBusy: () => callServiceForClient(client).decline(
        room,
        notificationEventId: ring.event.eventId,
        reason: CallService.declineBusy,
      ),
      takeSeat: (wanted) =>
          takeActivitySeat(client, activityRoomId, stillWanted: wanted),
      // The account must still be signed in once the seat is settled, and the
      // learner must not have ended the system call screen meanwhile.
      stillWanted: () =>
          widget.clients.contains(client) &&
          !isSigningOut(client) &&
          (stillWanted?.call() ?? true),
      answer: () {
        try {
          startCall(
            room,
            video: ring.isVideo,
            notificationEventId: ring.event.eventId,
            callerMembershipEventId: ring.membershipEventId,
            answeredRingLifetime: ring.lifetime,
            // Inside the activity's screen, which is where the learner is
            // taken. A call on another account has no screen of its own to
            // be shown in, so it covers the app, as an ordinary one does.
            fullscreen: !identical(client, this.client),
            activityRoomId: activityRoomId,
          );
          return true;
        } on AlreadyInACall {
          Logs().w('Answering while already on a call elsewhere');
          unawaited(
            callServiceForClient(client).decline(
              room,
              notificationEventId: ring.event.eventId,
              reason: CallService.declineBusy,
            ),
          );
          return false;
        }
      },
      openSession: () {
        // A learner without Pro is told their speech will not be scored
        // (owner decision D5); the call goes on.
        if (!_isSubscribed()) tell((l10n) => l10n.activityCallNotScoredTitle);
        // Only on the active account, as an ordinary answer goes to its DM.
        if (!identical(client, this.client)) return;
        final router = FluffyChatApp.router;
        final uri = router.routeInformationProvider.value.uri;
        router.go(WorkspaceNav.openRoomById(uri, activityRoomId));
      },
      turnDown: () => callServiceForClient(
        client,
      ).decline(room, notificationEventId: ring.event.eventId),
      tellFull: () => tell((l10n) => l10n.activityCallFull),
      tellFailed: () => tell((l10n) => l10n.activityCallJoinFailed),
    );
  }

  /// [answerRing] for an ordinary ring: unchanged from before activities
  /// could be played by call.
  void _answerOrdinaryRing(IncomingCallNotification ring) {
    final room = ring.event.room;
    // Pangea#
    // A call for ANOTHER account has no chat pane it could be shown in:
    // `ChatPage` resolves its room through the ACTIVE client, so navigating
    // there would land on RoomUnavailablePanel with a connected call playing
    // behind it. It is presented as an app-level overlay instead -- fullscreen
    // from its first frame, because the alternative overlay is CallMiniTile,
    // which has neither hangup nor mute.
    final onActiveAccount = identical(room.client, client);
    try {
      startCall(
        room,
        video: ring.isVideo,
        // Anchors this side's speaking analytics: the answering device does
        // not write the call to the timeline, the caller does.
        notificationEventId: ring.event.eventId,
        // The caller's own membership, named by their ring: the call's SHARED
        // identity, which every card for this call is stamped with.
        callerMembershipEventId: ring.membershipEventId,
        answeredRingLifetime: ring.lifetime,
        fullscreen: !onActiveAccount,
      );
    } on AlreadyInACall {
      // A call is live somewhere else -- another account, or another room on
      // this one. The answer cannot happen, so TELL the caller rather than
      // leaving them ringing into nothing until they time out and write a
      // missed call.
      Logs().w('Answering while already on a call elsewhere');
      unawaited(
        callServiceForClient(room.client).decline(
          room,
          notificationEventId: ring.event.eventId,
          reason: CallService.declineBusy,
        ),
      );
      return;
    }
    // The call lives in its own chat's pane, so answering also goes there.
    //
    // ONLY for the active account. Answering a call on another account leaves
    // the learner exactly where they were, with the call over the top: their
    // room list, their open chat and a half-typed message are all untouched.
    // They asked to talk to somebody, not to be moved to another account --
    // and with no in-app account switcher, moving them would strand them.
    if (!onActiveAccount) return;
    final router = FluffyChatApp.router;
    final uri = router.routeInformationProvider.value.uri;
    router.go(WorkspaceNav.openRoomById(uri, room.id));
  }

  bool _askingForCallRinging = false;

  /// Asks, on Android, for what a call needs to ring this phone while the app
  /// is closed: notifications first, since the ring is one, and full screen
  /// only once they are on. Only with an account signed in, and never over a
  /// call: the call is what the learner is there for, and the question can
  /// wait for the next time they open the app. Called once the pusher is in
  /// place, and again at startup and on each return to the app.
  Future<void> askForCallRingingOnce() async {
    if (!PlatformInfos.isAndroid || _askingForCallRinging) return;
    if (activeCall.value != null || !widget.clients.any((c) => c.isLogged())) {
      return;
    }
    // Allowing the microphone returns to the app with a recording running.
    if (RecordingViewModelState.isRecordingAnywhere) return;
    _askingForCallRinging = true;
    const ringer = IncomingCallRinger();
    try {
      final notificationsOn = await notificationsEnabled;
      final ask = CallRingingAsk.next(
        notificationsOn: notificationsOn,
        askedForNotifications: AppSettings.callNotificationsAsked.value,
        missedRingForNotifications:
            !notificationsOn && await ringer.notificationsWanted(),
        fullScreenWanted: notificationsOn && await ringer.fullScreenWanted(),
      );
      if (ask == CallRingingAsk.none) return;
      final dialogContext =
          FluffyChatApp.router.routerDelegate.navigatorKey.currentContext;
      if (!mounted || dialogContext == null) return;
      // Recorded before the question, so a second resume cannot ask it twice.
      switch (ask) {
        case CallRingingAsk.fullScreen:
          await ringer.fullScreenAsked();
        case CallRingingAsk.notificationsAfterMissedRing:
          await ringer.notificationsAsked();
          await AppSettings.callNotificationsAsked.setItem(true);
        case CallRingingAsk.notifications:
          await AppSettings.callNotificationsAsked.setItem(true);
        case CallRingingAsk.none:
          return;
      }
      if (!dialogContext.mounted) return;
      final l10n = L10n.of(dialogContext);
      final result = await showOkCancelAlertDialog(
        context: dialogContext,
        title: ask == CallRingingAsk.fullScreen
            ? l10n.callFullScreenTitle
            : l10n.callNotificationsTitle,
        message: switch (ask) {
          CallRingingAsk.fullScreen => l10n.callFullScreenMessage,
          CallRingingAsk.notificationsAfterMissedRing =>
            l10n.callNotificationsMissedMessage,
          _ => l10n.callNotificationsMessage,
        },
        okLabel: l10n.allow,
        cancelLabel: l10n.cancel,
      );
      if (result != OkCancelResult.ok) return;
      if (ask == CallRingingAsk.fullScreen) {
        await ringer.openFullScreenSettings();
      } else {
        await requestNotificationPermission();
      }
    } catch (e, s) {
      ErrorHandler.logError(e: e, s: s, data: {});
    } finally {
      _askingForCallRinging = false;
    }
  }

  bool _askingForMicrophone = false;

  /// Asks once, on iOS, for the microphone before a call can ring to this
  /// phone: the first call is often answered from the lock screen, the wrong
  /// moment to ask, and a microphone that will not open is no call. Only with
  /// the app in front, never over a call, and only if iOS has never asked.
  /// Called once the VoIP pusher is in place, and again on each return to the
  /// app in case it was not in front then.
  Future<void> askForMicrophoneOnce() async {
    if (!PlatformInfos.isIOS || _askingForMicrophone) return;
    if (AppSettings.callMicrophoneAsked.value || activeCall.value != null) {
      return;
    }
    // Calls can ring here: PushKit has given this phone a VoIP token, and an
    // account is signed in to register it.
    if (IosCallScreen.instance.voipToken.value == null ||
        !widget.clients.any((c) => c.isLogged()) ||
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
      return;
    }
    _askingForMicrophone = true;
    try {
      // On iOS "denied" is the status before iOS has ever asked. Once the
      // learner has answered, it is granted or permanently denied.
      if (!(await Permission.microphone.status).isDenied) return;
      final dialogContext =
          FluffyChatApp.router.routerDelegate.navigatorKey.currentContext;
      if (!mounted || dialogContext == null || !dialogContext.mounted) return;
      // Recorded before the question, so it is asked once even if the learner
      // puts it off.
      await AppSettings.callMicrophoneAsked.setItem(true);
      if (!dialogContext.mounted) return;
      final l10n = L10n.of(dialogContext);
      final result = await showOkCancelAlertDialog(
        context: dialogContext,
        title: l10n.callMicrophoneTitle,
        message: l10n.callMicrophoneMessage,
        okLabel: l10n.continueText,
        cancelLabel: l10n.cancel,
      );
      if (result == OkCancelResult.ok) await Permission.microphone.request();
    } catch (e, s) {
      ErrorHandler.logError(e: e, s: s, data: {});
    } finally {
      _askingForMicrophone = false;
    }
  }

  /// Answers a ring the learner answered on the notification that rang while
  /// the app was closed, handed over as the payload it was rung with.
  Future<void> _answerFromNotification(String payload) async {
    final push = FluffyChatPushPayload.fromString(payload);
    final roomId = push.roomId;
    final eventId = push.eventId;
    // By EXACT account name, as a notification tap is: answering as another
    // account that happens to share the room would be answering as somebody
    // else.
    final account = widget.clients.firstWhereOrNull(
      (c) => c.clientName == push.clientName,
    );
    if (account == null || roomId == null || eventId == null) {
      ErrorHandler.logError(
        e: StateError('An answered ring names no account or call this app has'),
        s: StackTrace.current,
        data: {'hasAccount': account != null, 'hasRoom': roomId != null},
      );
      return;
    }
    try {
      await account.roomsLoading;
      final room = account.getRoomById(roomId);
      final event = await room?.getEventById(eventId);
      if (room == null || event == null) {
        ErrorHandler.logError(
          e: StateError('Could not find the call an answered ring was for'),
          s: StackTrace.current,
          data: {'roomFound': room != null},
        );
        return;
      }
      if (!mounted) return;
      answerRing(
        IncomingCallNotification(
          event: event,
          myUserId: account.userID ?? '',
          alreadyJoined: false,
        ),
      );
    } catch (e, s) {
      ErrorHandler.logError(e: e, s: s, data: {});
    }
  }

  bool get isMultiAccount => widget.clients.length > 1;

  int getClientIndexByMatrixId(String matrixId) =>
      widget.clients.indexWhere((client) => client.userID == matrixId);

  late String currentClientSecret;
  RequestTokenResponse? currentThreepidCreds;
  // #Pangea
  String? currentRegistrationEmail;
  String? currentRegisrationUsername;
  int currentSendAttempt = 0;
  // Pangea#

  void setActiveClient(Client? cl) {
    final i = widget.clients.indexWhere((c) => c == cl);
    if (i != -1) {
      _activeClient = i;
      // #Pangea
      // Nothing below this widget rebuilds on an active-account change (see
      // [accounts]), so anything holding per-account state has to be told.
      _accountsChanged();
      // The Mission XP cache holds one account's XP and records; it rewires
      // to this one, or drops the old read until this one's analytics start.
      MissionXpCache.instance.ensureWired();
      // Pangea#
    } else {
      Logs().w('Tried to set an unknown client ${cl!.userID} as active');
    }
  }

  List<Client?>? get currentBundle {
    if (!hasComplexBundles) {
      return List.from(widget.clients);
    }
    final bundles = accountBundles;
    if (bundles.containsKey(activeBundle)) {
      return bundles[activeBundle];
    }
    return bundles.values.first;
  }

  Map<String?, List<Client?>> get accountBundles {
    final resBundles = <String?, List<_AccountBundleWithClient>>{};
    for (var i = 0; i < widget.clients.length; i++) {
      final bundles = widget.clients[i].accountBundles;
      for (final bundle in bundles) {
        if (bundle.name == null) {
          continue;
        }
        resBundles[bundle.name] ??= [];
        resBundles[bundle.name]!.add(
          _AccountBundleWithClient(client: widget.clients[i], bundle: bundle),
        );
      }
    }
    for (final b in resBundles.values) {
      b.sort(
        (a, b) => a.bundle!.priority == null
            ? 1
            : b.bundle!.priority == null
            ? -1
            : a.bundle!.priority!.compareTo(b.bundle!.priority!),
      );
    }
    return resBundles.map(
      (k, v) => MapEntry(k, v.map((vv) => vv.client).toList()),
    );
  }

  bool get hasComplexBundles => accountBundles.values.any((v) => v.length > 1);

  Client? _loginClientCandidate;

  /// The creation of [_loginClientCandidate] while it runs, shared by every
  /// page that asks meanwhile. Two pages once had a client made each: the
  /// sign-up ran on one, and the app showed the other, which nobody was signed
  /// in to (#10169).
  Future<Client>? _creatingLoginClient;

  AudioPlayer? audioPlayer;
  final ValueNotifier<String?> voiceMessageEventId = ValueNotifier(null);

  /// Whether [getLoginClient] would hand back the current [client] instead
  /// of creating a fresh login candidate. Exposed for tests; see
  /// [_clientsTearingDown].
  @visibleForTesting
  bool get canReuseClientForLogin =>
      widget.clients.isNotEmpty &&
      !client.isLogged() &&
      !_clientsTearingDown.contains(client.clientName);

  /// Whether [account] is unwinding a logout.
  ///
  /// Set the moment `loggedOut` arrives and cleared only once the whole unwind
  /// is done -- which is BEFORE the account leaves [widget.clients], because
  /// that removal waits for the teardown to finish. Anything that must not act
  /// for a departing account has to ask this as well as the client list: in
  /// between, the list still contains it.
  bool isSigningOut(Client account) =>
      _clientsTearingDown.contains(account.clientName);

  /// Test-only: marks [clientName] as unwinding a `loggedOut` event, exactly
  /// as the listener installed by [_registerSubs] does before its async
  /// teardown — lets tests exercise the [getLoginClient] race guard without
  /// a live `loggedOut` stream event (#8514).
  @visibleForTesting
  void markClientTearingDownForTest(String clientName) =>
      _clientsTearingDown.add(clientName);

  /// Makes a client for [getLoginClient]. Tests replace it with an in-memory
  /// one: the app's own writes an encrypted database to disk.
  @protected
  @visibleForTesting
  Future<Client> createLoginClient() => ClientManager.createClient(
    '${AppSettings.applicationName.value}-${DateTime.now().millisecondsSinceEpoch}',
    store,
  );

  Future<Client> _createLoginCandidate() async {
    final candidate = await createLoginClient();
    candidate.onLoginStateChanged.stream
        .where((l) => l == LoginState.loggedIn)
        .first
        .then((_) => _onLoginCandidateSignedIn(candidate));
    return _loginClientCandidate = candidate;
  }

  Future<void> _onLoginCandidateSignedIn(Client candidate) async {
    // #Pangea
    // The `client` getter (and anything handleLoginStateChange
    // reads through it, e.g. PangeaController._onLogin) must
    // resolve to THIS candidate before handleLoginStateChange
    // runs — added to Matrix.clients and made active first.
    // Otherwise, on a fresh single-account login, Matrix.clients
    // is still empty at this point and `client` falls back to
    // the previous (already logged-out, torn-down) account, so
    // _onLogin's network calls hang against a dead client and
    // the login dialog never closes (#8514).
    // The bump below is said HERE rather than left to
    // setActiveClient: the list changing and the ACTIVE account
    // changing are two different facts, and only the first decides
    // which accounts ring. A later edit that stopped making a new
    // login active would otherwise stop it ever ringing.
    if (!widget.clients.contains(candidate)) {
      widget.clients.add(candidate);
      _accountsChanged();
    }
    // The listener that tells the teacher dashboard about a
    // sign-in is registered below, after this one: a sign-in on a
    // fresh client (the old one still tearing down) reports here.
    SharedSignIn.onSessionChange(widget.clients, signedIn: true);
    setActiveClient(candidate);
    // A failure here, in the account's set-up, is reported and must not skip
    // the steps below: without them the account is not kept for the next
    // start, its sign-out is not handled, and the app does not move on.
    try {
      await MatrixState.pangeaController.handleLoginStateChange(
        LoginState.loggedIn,
        candidate.userID,
        context,
      );
    } catch (e, s) {
      ErrorHandler.logError(e: e, s: s, data: {});
    }
    // Pangea#
    ClientManager.addClientNameToStore(candidate.clientName, store);
    _registerSubs(candidate.clientName);
    // #Pangea
    // Update BackgroundPush with the new client so push
    // notifications work after logout/login without a restart.
    backgroundPush?.client = candidate;
    backgroundPush?.setupPush();
    // Pangea#
    _loginClientCandidate = null;
    // #Pangea
    // FluffyChatApp.router.go('/backup');
    final finished = await pangeaController.userController.finishedOnboarding;
    if (!finished) {
      // A new user's onboarding joins with any join code in the
      // destination cached across the login bounce and clears it
      // at completion (user_type_onboarding_step.dart); any other
      // destination waits for onboarding to end on `/`.
      FluffyChatApp.router.go('/registration');
    } else {
      // The destination cached across the login bounce is
      // consumed by the world route's auth guard on this landing
      // (PAuthGaurd.consumeCachedDestination) — the one
      // consumption point shared with logins that never pass
      // through this listener (a restored session, a new account
      // leaving onboarding).
      FluffyChatApp.router.go(PRoutes.world);
    }
    // Pangea#
  }

  Future<Client> getLoginClient() async {
    if (canReuseClientForLogin) {
      return client;
    }
    final candidate =
        _loginClientCandidate ??
        await (_creatingLoginClient ??= _createLoginCandidate().whenComplete(
          () => _creatingLoginClient = null,
        ));
    // #Pangea
    candidate.homeserver = AppConfig.defaultHomeserverUri;

    // This listener is not set for the new login client until the user is logged in,
    // but if the user tries to sign up without this listener set, the signup UIA request
    // will hang. So set the listener here.
    onUiaRequest[candidate.clientName] ??= candidate.onUiaRequest.stream.listen(
      uiaRequestHandler,
    );
    // Pangea#
    // #Pangea
    if (widget.clients.isEmpty) {
      widget.clients.add(candidate);
      _accountsChanged();
    }
    // Pangea#
    return candidate;
  }

  Client? getClientByName(String name) =>
      widget.clients.firstWhereOrNull((c) => c.clientName == name);

  final onRoomKeyRequestSub = <String, StreamSubscription>{};
  final onKeyVerificationRequestSub = <String, StreamSubscription>{};
  final onNotification = <String, StreamSubscription>{};
  final onLoginStateChanged = <String, StreamSubscription<LoginState>>{};
  final onUiaRequest = <String, StreamSubscription<UiaRequest>>{};
  final onSyncStatusSub = <String, StreamSubscription<SyncStatusUpdate>>{};

  String? _cachedPassword;
  Timer? _cachedPasswordClearTimer;

  String? get cachedPassword => _cachedPassword;

  set cachedPassword(String? p) {
    Logs().d('Password cached');
    _cachedPasswordClearTimer?.cancel();
    _cachedPassword = p;
    _cachedPasswordClearTimer = Timer(const Duration(minutes: 10), () {
      _cachedPassword = null;
      Logs().d('Cached Password cleared');
    });
  }

  /// The chat open on screen, which gets no notification for its own messages.
  /// The workspace URL carries it as a `room:` panel token, not a path
  /// segment (#9666).
  String? get activeRoomId => activeRoomIdFromPanels(
    FluffyChatApp.router.routeInformationProvider.value.uri,
  );

  final linuxNotifications = PlatformInfos.isLinux
      ? NotificationsClient()
      : null;
  final Map<String, int> linuxNotificationIds = {};

  @override
  void initState() {
    super.initState();
    // Ahead of this state's own observer, so the connections drop before the
    // sync restarts on return to the foreground.
    SuspensionGate.instance.open.addListener(
      ReconnectingHttpClient.dropAllConnections,
    );
    WidgetsBinding.instance.addObserver(this);
    activeCall.addListener(_guardLeaving);
    callAudioWaitingToSend.addListener(_guardLeaving);
    _guardLeaving();
    initMatrix();
    // #Pangea
    Sentry.configureScope(
      (scope) =>
          scope.setUser(SentryUser(id: client.userID, name: client.userID)),
    );
    pangeaController = PangeaController(matrixState: this);
    pangeaController.initControllers(client.userID);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      setAppLanguage();
      _setLanguageListener();
      _checkScreenSize();
      // Debug-only: `?devlogin=1` signs the local build into the test account,
      // bypassing the canvas login form. No-op without the param. See
      // dev_login.dart / matrix-auth.instructions.md.
      maybeDevLogin(this);
      // Shared sign-in with the teacher dashboard (admin-dash#235).
      SharedSignIn.start(this);
    });
    _uriListener = AppLinks().uriLinkStream.listen(_processIncomingUris);
    // Pangea#
  }

  // #Pangea
  final ScreenSizeWarning _screenSizeWarning = ScreenSizeWarning();
  Timer? _screenSizeTimer;

  @override
  void didChangeMetrics() {
    // Debounced: a resize (or an on-screen keyboard opening/closing) fires a
    // burst of metrics changes, and only the size it settles on is meaningful.
    _screenSizeTimer?.cancel();
    _screenSizeTimer = Timer(kScreenSizeSettleDelay, _checkScreenSize);
    super.didChangeMetrics();
  }

  void _checkScreenSize() {
    if (!kIsWeb || !mounted) return;

    // The navigator may not be mounted yet on the initial frame — retry next
    // frame, but only while the window is short enough to warrant a warning.
    final navigatorContext =
        FluffyChatApp.router.routerDelegate.navigatorKey.currentContext;
    if (navigatorContext == null && screenIsTooShort(context)) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _checkScreenSize());
      return;
    }

    _screenSizeWarning.onWindowMetrics(
      height: windowHeight(context),
      growableHeight: windowGrowableHeight(),
      navigatorContext: navigatorContext,
    );
  }

  StreamSubscription? _languageListener;
  StreamSubscription? _appLanguageSettingsListener;
  Future<void> _setLanguageListener() async {
    await pangeaController.userController.initialize();
    // The initState call to setAppLanguage ran before initialize() resolved,
    // so it read Profile.emptyProfile and never saw the real user settings.
    // Re-apply now that the actual profile (and the toggle) are loaded.
    setAppLanguage();
    GrammarConstructsProvider.fetchFeaturesAndTags();

    _languageListener?.cancel();
    _languageListener = pangeaController.userController.languageStream.stream
        .listen((update) {
          setAppLanguage();
          analyticsDataService.updateService.onUpdateLanguages(update);
          GrammarConstructsProvider.fetchFeaturesAndTags();
        });

    // Non-language settings changes (e.g. the app-copy-language immersion
    // toggle) emit here, not on languageStream — re-apply the locale so the
    // toggle takes effect.
    _appLanguageSettingsListener?.cancel();
    _appLanguageSettingsListener = pangeaController
        .userController
        .settingsUpdateStream
        .stream
        .listen((_) => setAppLanguage());
  }

  /// Resolves the app UI locale from the user's profile.
  ///
  /// Public because the login path has to re-apply it: this ran once from
  /// [initState] and again when the profile first loaded, both of which are
  /// long past by the time a later login lands (#8509). See
  /// PangeaController._onLogin.
  void setAppLanguage() {
    if (!mounted) return;
    try {
      Provider.of<LocaleProvider>(context, listen: false).setLocale(
        pangeaController.userController.profile.userSettings.appLanguage,
      );
    } catch (e, s) {
      Logs().e('Error setting app language', e);
      ErrorHandler.logError(e: e, s: s, data: {});
    }
  }
  // Pangea#

  void _registerSubs(String name) {
    final c = getClientByName(name);
    if (c == null) {
      Logs().w(
        'Attempted to register subscriptions for non-existing client $name',
      );
      // Both callers pass a client they have just listed, so the account
      // would get no sync, login or call listeners with nothing on screen.
      ErrorHandler.logError(
        e: StateError('Registering subscriptions for an unlisted client'),
        data: {'clientName': name},
      );
      return;
    }
    onRoomKeyRequestSub[name] ??= c.onRoomKeyRequest.stream.listen((
      RoomKeyRequest request,
    ) async {
      if (widget.clients.any(
        ((cl) =>
            cl.userID == request.requestingDevice.userId &&
            cl.identityKey == request.requestingDevice.curve25519Key),
      )) {
        Logs().i(
          '[Key Request] Request is from one of our own clients, forwarding the key...',
        );
        await request.forwardKey();
      }
    });
    onKeyVerificationRequestSub[name] ??= c.onKeyVerificationRequest.stream
        .listen((KeyVerification request) async {
          var hidPopup = false;
          request.onUpdate = () {
            if (!hidPopup &&
                {
                  KeyVerificationState.done,
                  KeyVerificationState.error,
                }.contains(request.state)) {
              FluffyChatApp.router.pop('dialog');
            }
            hidPopup = true;
          };
          request.onUpdate = null;
          hidPopup = true;
          await KeyVerificationDialog(request: request).show(
            FluffyChatApp.router.routerDelegate.navigatorKey.currentContext ??
                context,
          );
        });
    // Only the active account's sync drives the connection banner.
    onSyncStatusSub[name] ??= c.onSyncStatus.stream.listen((update) {
      if (identical(c, client)) {
        ConnectionStatusController.instance.onSyncStatus(update);
      }
    });
    final renewalFilter = TokenRenewalFilter(c.onLoginStateChanged.value);
    onLoginStateChanged[name] ??= c.onLoginStateChanged.stream.listen((
      state,
    ) async {
      // A token renewal is not a login change: nothing to tear down, rebuild
      // or navigate for (#9304, session-lifetime.instructions.md).
      if (renewalFilter.isRenewal(state)) return;
      // #Pangea
      // Mark BEFORE the handleLoginStateChange await below, which can take a
      // while (e.g. the analytics update) — getLoginClient must refuse to
      // reuse this client for the whole unwind, not just once teardown
      // itself starts (#8514).
      if (state == LoginState.loggedOut) {
        _clientsTearingDown.add(c.clientName);
      }
      // A failure reporting the state change (e.g. Firebase analytics) must NOT
      // skip the loggedOut teardown below — otherwise the account's services +
      // subscriptions (and its dosage tracker) leak on logout.
      try {
        await MatrixState.pangeaController.handleLoginStateChange(
          state,
          c.userID,
          context,
        );
      } catch (e, s) {
        Logs().e('handleLoginStateChange failed', e, s);
        // Swallowed so the teardown below still runs, which leaves this the
        // one frame that can record it.
        ErrorHandler.logError(e: e, s: s, data: {'loginState': state.name});
      }
      // Pangea#
      final loggedInWithMultipleClients = widget.clients.length > 1;
      // Tells the teacher dashboard whether any account here is still signed
      // in, whichever branch below runs (a hand-off sign-in can leave two
      // clients, which takes the multiple-clients branch on logout).
      SharedSignIn.onSessionChange(
        widget.clients,
        signedIn: state == LoginState.loggedIn,
      );
      if (state == LoginState.loggedOut) {
        // #Pangea
        // In a `finally`, because the mark is what makes `getLoginClient`
        // refuse to reuse this slot. A throw anywhere in the unwind -- a
        // service `dispose()` that fails, a subscription that will not cancel
        // -- used to skip the clear, and the account then stayed marked for
        // the life of the app: signing in again could never reuse the client,
        // with nothing on screen to say why. The clear belongs to reaching the
        // END of the unwind, not to reaching it successfully.
        // Pangea#
        // #Pangea
        // Before the services are torn down: the call recordings this account
        // left waiting to upload are the learner's, and must not survive their
        // sign-out on a shared device.
        try {
          await _callServices[c.clientName]?.purgePendingCallAudio();
        } catch (e, s) {
          Logs().w('Could not purge pending call recordings on logout', e, s);
        }
        // Pangea#
        try {
          await _cancelSubs(c.clientName);
        } finally {
          // #Pangea
          // The account LEAVES whether or not its cleanup succeeded, and the
          // mark clears with it. The two are one fact: "signing out" means "in
          // the list but on the way out", so clearing the mark while the
          // account is still listed hands it back to everything that asks -- a
          // ring, a replay or a decline could act as an account that has
          // signed out. Leaving the mark set instead strands the slot for the
          // life of the app, with nothing on screen to say why.
          //
          // So the three statements below are deliberately adjacent, with
          // nothing between them that can throw: the store write is
          // best-effort and comes after, and the announcement is last, once a
          // listener re-reading the list will see the account gone rather than
          // half-gone. The banner uses it to drop that account's ring
          // subscriptions and put away a prompt nobody can answer any more.
          //
          // InitWithRestoreExtension.deleteSessionBackup(name);
          widget.clients.remove(c);
          _clientsTearingDown.remove(c.clientName);
          try {
            ClientManager.removeClientNameFromStore(c.clientName, store);
          } catch (e, st) {
            Logs().e('Could not forget the signed-out client name', e, st);
          }
          // Best-effort like the store write, and it never throws. The iOS
          // notification extension must not keep a signed-out session's token.
          unawaited(NseSession.clear());
          PlayWithBotIntent.clear();
          PlayLevelIntent.clear();
          _accountsChanged();
          // Pangea#
        }
      }
      if (loggedInWithMultipleClients && state != LoginState.loggedIn) {
        // #Pangea
        ScaffoldMessenger.of(
          FluffyChatApp.router.routerDelegate.navigatorKey.currentContext ??
              context,
        ).showSnackBarAnnounced(
          SnackBar(content: Text(L10n.of(context).oneClientLoggedOut)),
        );
        // Pangea#

        if (state != LoginState.loggedIn) {
          FluffyChatApp.router.go(PRoutes.world);
        }
      } else {
        // #Pangea
        // FluffyChatApp.router.go(
        //   state == LoginState.loggedIn ? '/backup' : '/home',
        // );
        if (state == LoginState.loggedIn) {
          // Push, and the VoIP pusher that lets a call ring this phone, is
          // set up as soon as the account is signed in. The chat list also
          // sets it up, but a sign-in lands on the map, so a phone could
          // otherwise not ring until the learner opened their chats.
          if (identical(backgroundPush?.client, c)) {
            unawaited(backgroundPush?.setupPush());
          }
          final entersApp = await PAuthGaurd.entersApp(client);
          // Not unconditionally the world map. This state also means "the
          // session finished restoring", which on a cold start lands AFTER the
          // app has resolved the URL the user opened — and going to the map
          // then throws that URL away. See [PAuthGaurd.loggedInLanding].
          final current =
              FluffyChatApp.router.routeInformationProvider.value.uri;
          if (!entersApp) await PAuthGaurd.preserveDestination(current);
          if (!mounted) return;
          final landing = PAuthGaurd.loggedInLanding(
            current: FluffyChatApp.router.routeInformationProvider.value.uri,
            entersApp: entersApp,
          );
          if (landing != null) FluffyChatApp.router.go(landing);
        } else {
          FluffyChatApp.router.go('/home');
        }
        // Pangea#
      }
    });
    onUiaRequest[name] ??= c.onUiaRequest.stream.listen(uiaRequestHandler);
    if (PlatformInfos.isWeb || PlatformInfos.isLinux) {
      c.onSync.stream.first.then((s) {
        if (html.Notification.supported) {
          html.Notification.requestPermission();
        }
        onNotification[name] ??= c.onNotification.stream.listen(
          showLocalNotification,
        );
      });
    }
    // #Pangea
    _analyticsServices[name] ??= AnalyticsDataService(c);
    if (_activityAutoSaveServices[name] == null) {
      _activityAutoSaveServices[name] = ActivityAutoSaveService(
        client: c,
        analyticsService: _analyticsServices[name]!,
      );
      _activityAutoSaveServices[name]!.start();
    }
    _activityRolesStateRepairs[name] ??= ActivityRolesStateRepair(client: c)
      ..start();
    _activityCallFinishers[name] ??= ActivityCallFinisher(
      client: c,
      // Bound to this account's analytics now, so a bot call turn is never
      // credited to whichever account is active when it lands.
      credit: ActivityCallFinisher.creditTo(_analyticsServices[name]!),
      // After an activity call, its credit reaches the teacher now.
      uploadAnalytics: () async => analyticsServiceFor(
        name,
      )?.updateService.sendLocalAnalyticsToAnalyticsRoom(),
    )..start();
    // Reports the app was killed before the module confirmed, resent with
    // their original report ids.
    _pendingReportReplays[name] ??= PendingReportReplay(client: c)..start();
    // Pangea#
  }

  Future<void> _cancelSubs(String name) async {
    onRoomKeyRequestSub[name]?.cancel();
    onRoomKeyRequestSub.remove(name);
    onKeyVerificationRequestSub[name]?.cancel();
    onKeyVerificationRequestSub.remove(name);
    onLoginStateChanged[name]?.cancel();
    onLoginStateChanged.remove(name);
    onNotification[name]?.cancel();
    onNotification.remove(name);
    // #Pangea
    onUiaRequest[name]?.cancel();
    onUiaRequest.remove(name);
    onSyncStatusSub[name]?.cancel();
    onSyncStatusSub.remove(name);
    // A stopped sync loop would never clear a lost connection.
    ConnectionStatusController.instance.reset();
    await disposeAccountServices(name);
    // Pangea#
  }

  /// Best-effort, bounded, NON-destructive flush of an account's open engagement
  /// span. Called BEFORE `client.logout()` so the final POST uses a still-valid
  /// bearer WITHOUT tearing the services down — if logout then fails, they are
  /// intact and the `loggedOut` listener disposes them once logout is confirmed.
  /// Never throws or blocks the logout.
  Future<void> flushAccountTelemetry(String clientName) async {
    try {
      final service = _analyticsServices[clientName];
      final userId = service?.accountUserId;
      if (userId == null || userId.isEmpty) return;
      // Tombstoned, non-destructive flush: KEEPS the tracker (so a failed logout
      // leaves it live) but blocks a new span from opening during the awaited
      // POST — which would otherwise flush only after logout kills the bearer.
      //
      // The audio buffer gets the same treatment and, unlike the span, it is
      // handed the bearer explicitly: a listening observation has no Matrix
      // artefact to re-derive it from, so this is the last moment it can be
      // delivered at all. Both are bounded and independent — one timing out must
      // not cost the other its flush.
      await Future.wait([
        DosageEngagementTracker.flushForLogout(userId)
            .timeout(_flushWait)
            .catchError(
              (Object e, StackTrace s) =>
                  _reportFlushTimeout(e, s, 'engagement'),
            ),
        DosageAudioBuffer.flushForLogout(
              userId,
              accessToken: service?.accountAccessToken,
            )
            .timeout(_flushWait)
            .catchError(
              (Object e, StackTrace s) => _reportFlushTimeout(e, s, 'audio'),
            ),
      ]);
    } catch (e, s) {
      // Telemetry is best-effort; a flush failure must never block logout.
      ErrorHandler.logError(e: e, s: s, data: {'signal': 'flush-telemetry'});
    }
  }

  static const _flushWait = Duration(seconds: 5);

  /// A flush that failed has been reported by `flushForLogout` itself; one
  /// that ran past [_flushWait] here has not, and its last data is lost.
  void _reportFlushTimeout(Object e, StackTrace s, String flush) {
    if (e is! TimeoutException || e.duration != _flushWait) return;
    ErrorHandler.logError(e: e, s: s, data: {'signal': '$flush-flush-timeout'});
  }

  /// DISPOSES THIS account's dosage/analytics services (awaited). The final span
  /// is flushed by [flushAccountTelemetry] BEFORE logout; this destructive
  /// teardown runs on the `loggedOut` listener ([_cancelSubs]) and widget
  /// [dispose]. Concurrent teardowns for the same account COALESCE onto one
  /// disposal (a second caller awaits the first, never double-disposing the
  /// service/database), and the map entries are removed only AFTER disposal
  /// completes — so [analyticsDataService] returns the still-closing service
  /// mid-teardown instead of resurrecting a fresh one for a logged-out account.
  Future<void> disposeAccountServices(String clientName) {
    return _disposingServices[clientName] ??= () async {
      // #Pangea
      // Captured BEFORE any await, so the entry evicted in `finally` is the
      // one this teardown actually disposed and not whatever occupies the key
      // by the time it finishes.
      final disposingCall = _callServices[clientName];
      // The departing account's call finisher OBJECT, which every account
      // has (a bot call's owner, whether or not a friend call ever made a
      // call service), read before anything is torn down: a successor
      // reusing the name must never lose its own bot call.
      final departingFinisher = _activityCallFinishers[clientName];
      final disposingAnalytics = _analyticsServices[clientName];
      // Pangea#
      try {
        _activityAutoSaveServices[clientName]?.dispose();
        _activityRolesStateRepairs[clientName]?.dispose();
        _pendingReportReplays[clientName]?.dispose();
        _activityCallFinishers[clientName]?.dispose();
        // The CALL first, and not just the service. Disposing the service
        // retracts this account's MatrixRTC membership, which is bookkeeping;
        // the LiveKit connection, the microphone, the recorder and Android's
        // ongoing-call notification all belong to the session. Logging out
        // while on a call left every one of them running -- the other person
        // could still hear a learner who had signed out, and the phone still
        // showed a call in progress for an account that was gone.
        final live = activeCall.value;
        // By the client OBJECT when we have one. Matching on the name alone
        // would let a departing account end the SUCCESSOR's call, for the same
        // reused-name reason described above.
        if (live != null && live.room.client.clientName == clientName) {
          activeCall.value = null;
          live.dispose();
        }
        // And a call with Pangea Bot on this account, the same way.
        if (departingFinisher != null) {
          unawaited(BotCallSession.endForTeardown(finisher: departingFinisher));
        }
        await disposingCall?.dispose();
        await disposingAnalytics?.dispose();
      } finally {
        _activityAutoSaveServices.remove(clientName);
        _activityRolesStateRepairs.remove(clientName);
        _pendingReportReplays.remove(clientName);
        _activityCallFinishers.remove(clientName);
        // #Pangea
        // Only if it is still the service this teardown disposed. Disposal
        // awaits network work, and a new account can claim the same name in
        // the meantime ([callServiceForClient] installs its own service on a
        // mismatch). Removing unconditionally would strip the LIVE account's
        // service and leave the incoming-call banner subscribed to a service
        // nothing else can find — an account that silently stops ringing.
        if (identical(_callServices[clientName], disposingCall)) {
          _callServices.remove(clientName);
        }
        // Pangea#
        // On the same terms as the call service above: only if it is still
        // the one this teardown disposed.
        if (identical(_analyticsServices[clientName], disposingAnalytics)) {
          _analyticsServices.remove(clientName);
        }
        _disposingServices.remove(clientName);
      }
    }();
  }

  void initMatrix() {
    for (final c in widget.clients) {
      _registerSubs(c.clientName);
    }

    // A ring answered on the notification that rang while the app was
    // closed. Claimed here, at startup, because the answer is usually what
    // opened the app.
    if (PlatformInfos.isAndroid) {
      const IncomingCallRinger().onAnswered(
        (payload) => unawaited(_answerFromNotification(payload)),
      );
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(askForCallRingingOnce());
      });
    }

    if (PlatformInfos.isMobile) {
      backgroundPush = BackgroundPush(
        this,
        onFcmError: (errorMsg, {Uri? link}) async {
          final result = await showOkCancelAlertDialog(
            context:
                FluffyChatApp
                    .router
                    .routerDelegate
                    .navigatorKey
                    .currentContext ??
                context,
            title: L10n.of(context).pushNotificationsNotAvailable,
            message: errorMsg,
            okLabel: link == null
                ? L10n.of(context).ok
                : L10n.of(context).learnMore,
            cancelLabel: L10n.of(context).doNotShowAgain,
          );
          if (result == OkCancelResult.ok && link != null) {
            launchUrlString(
              link.toString(),
              mode: LaunchMode.externalApplication,
            );
          }
          if (result == OkCancelResult.cancel) {
            await AppSettings.showNoGoogle.setItem(true);
          }
        },
      );
    }
  }

  /// On the web, closing the tab asks first while it would end a call or leave
  /// a recording behind.
  void _guardLeaving() => setCallLeaveGuard(
    activeCall.value != null || callAudioWaitingToSend.value,
  );

  /// Whether an account syncs in [state]: only in the foreground, unless a ring
  /// is on the iOS call screen. The ring ends through sync -- the caller
  /// hanging up only retracts their membership -- so with sync off the phone
  /// rang out its whole lifetime after the caller had gone (#9558).
  static bool syncsIn(AppLifecycleState? state, {required bool ringing}) =>
      ringing ||
      (state != AppLifecycleState.inactive &&
          state != AppLifecycleState.paused);

  /// The accounts with a ring on the iOS call screen.
  @visibleForTesting
  final Set<Client> syncKeptForRing = {};

  /// Keeps [client] syncing while a ring is on the iOS call screen.
  void keepSyncingForRing(Client client, {required bool ringing}) {
    ringing ? syncKeptForRing.add(client) : syncKeptForRing.remove(client);
    if (!PlatformInfos.isMobile) return;
    client.backgroundSync = syncsIn(
      WidgetsBinding.instance.lifecycleState,
      ringing: ringing,
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final foreground = syncsIn(state, ringing: false);
    for (final client in widget.clients) {
      client.syncPresence = state == AppLifecycleState.resumed
          ? null
          : PresenceType.unavailable;
      if (PlatformInfos.isMobile) {
        client.backgroundSync = syncsIn(
          state,
          ringing: syncKeptForRing.contains(client),
        );
        client.requestHistoryOnLimitedTimeline = !foreground;
        Logs().v('Set background sync to', foreground);
      }
    }

    if (state == AppLifecycleState.resumed) {
      unawaited(askForCallRingingOnce());
      unawaited(askForMicrophoneOnce());
      pangeaController.subscriptionController.refreshOnAppResume(client.userID);
      // A call transcript half whose publish was dropped when the app
      // backgrounded at hangup is replayed now that it is back. Each service
      // self-gates on the feature flag and drops any half that already landed
      // as a server-side no-op, so this is inert on the default build.
      for (final service in _callServices.values) {
        unawaited(service.flushPendingCallTranscripts());
      }
      // A call copy or finish request for an activity played by call that
      // could not be made before is tried again.
      for (final finisher in _activityCallFinishers.values) {
        unawaited(finisher.run());
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    SuspensionGate.instance.open.removeListener(
      ReconnectingHttpClient.dropAllConnections,
    );
    activeCall.removeListener(_guardLeaving);
    callAudioWaitingToSend.removeListener(_guardLeaving);
    setCallLeaveGuard(false);

    // #Pangea
    // A call must never outlive the account UI that owns it. Disposing the
    // session hangs up (idempotent) and still writes the record.
    activeCall.value?.dispose();
    activeCall.value = null;
    unawaited(BotCallSession.endForTeardown());
    // Pangea#

    onRoomKeyRequestSub.values.map((s) => s.cancel());
    onKeyVerificationRequestSub.values.map((s) => s.cancel());
    onLoginStateChanged.values.map((s) => s.cancel());
    onNotification.values.map((s) => s.cancel());
    for (final sub in onSyncStatusSub.values) {
      sub.cancel();
    }
    client.httpClient.close();

    linuxNotifications?.close();
    // #Pangea
    // Flush + dispose every account's dosage/analytics on widget teardown so the
    // last open engagement span isn't dropped. dispose() can't be async; the
    // teardown is awaited internally and each flush POSTs on its own client, and
    // the bearer isn't invalidated by widget teardown.
    for (final name in {
      ..._analyticsServices.keys,
      ..._activityAutoSaveServices.keys,
      ..._callServices.keys,
    }) {
      unawaited(disposeAccountServices(name));
    }
    _languageListener?.cancel();
    _appLanguageSettingsListener?.cancel();
    _uriListener?.cancel();
    _screenSizeTimer?.cancel();
    _screenSizeWarning.dismiss();
    notifPermissionNotifier.dispose();
    accounts.dispose();
    // Pangea#

    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Provider(create: (_) => this, child: widget.child);
  }

  // #Pangea
  /// The in-app location an OS-delivered link maps to — pure and unit-tested
  /// (incoming_uri_path_test.dart): a bare `/<code>` course join link and the
  /// `/<uuid>` activity link flow straight through to the router's
  /// LegacyRedirects, which folds them into their tokens — no per-shape
  /// rewrite here.
  static String incomingUriToPath(Uri uri) {
    if (uri.fragment.isNotEmpty) {
      return uri.fragment.startsWith('/') ? uri.fragment : '/${uri.fragment}';
    }
    final path = uri.path.isEmpty ? '/' : uri.path;
    return uri.hasQuery ? '$path?${uri.query}' : path;
  }

  /// Whether an `app_links` emission should be navigated to.
  ///
  /// Only OS-delivered links are real inbound navigations. On **web** the
  /// plugin has no OS channel: its stream is a single value captured at
  /// construction — the URL the page was LOADED with — so every emission is a
  /// replay of the boot location the router already consumed (path URL
  /// strategy, see main.dart). Acting on that replay re-navigates the user
  /// back to the link they may already have moved on from: it arrives one
  /// post-frame AFTER the app's first frame, so closing a deep-linked
  /// activity or course in that window snapped straight back into it — the
  /// "uncloseable activity" trap (#7821). Pure, so it is unit-tested.
  static bool shouldNavigateToIncomingUri({required bool isWeb}) => !isWeb;

  Future<void> _processIncomingUris(Uri? uri) async {
    if (uri == null) return;
    if (!shouldNavigateToIncomingUri(isWeb: kIsWeb)) return;
    final path = incomingUriToPath(uri);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      FluffyChatApp.router.go(path);
    });
  }

  // Pangea#
}

class _AccountBundleWithClient {
  final Client? client;
  final AccountBundle? bundle;

  _AccountBundleWithClient({this.client, this.bundle});
}

/// What a failed fill of a call's peer transcripts is reported to Sentry as:
/// a fixed type, because the caught error's text can carry the call's room id.
class CallTranscriptFillFailed implements Exception {
  const CallTranscriptFillFailed();

  /// Reports [cause] once per call and cause type, since each merged recording
  /// that arrives asks again. Returns whether this call reported.
  ///
  /// The cause's type only. [callKey] holds the room id, a credential for the
  /// call (org voice-video-calls doc), and a caught error's text can carry a
  /// request URL that holds it too, so the key is used for dedupe here and
  /// neither it nor the cause reaches the report. The level is still the
  /// cause's own, from the one severity table: a timeout or a request that
  /// never reached a server stays a warning.
  static Future<bool> report(
    Object cause,
    StackTrace s, {
    required String callKey,
  }) async {
    if (!ErrorHandler.shouldReport(cause)) return false;
    return ErrorHandler.logErrorOnce(
      key: 'call-transcript-fill:$callKey:${cause.runtimeType}',
      e: const CallTranscriptFillFailed(),
      s: s,
      data: {'causeType': cause.runtimeType.toString()},
      level: PangeaHttpException.severityOf(cause),
    );
  }

  @override
  String toString() => "Could not fill in a call's peer transcripts";
}
