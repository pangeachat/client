import 'dart:ui' as ui show SemanticsHitTestBehavior;

import 'package:flutter/material.dart';

import 'package:livekit_client/livekit_client.dart' as lk;

import 'package:fluffychat/features/protected_courses/protected_refusal.dart';
import 'package:fluffychat/features/protected_courses/room_controls.dart';
import 'package:fluffychat/features/subscription/widgets/unlock_button.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/extensions/localized_display_name_extension.dart';
import 'package:fluffychat/routes/chat/calls/active_call.dart';
import 'package:fluffychat/routes/chat/calls/call_media.dart';
import 'package:fluffychat/routes/chat/calls/call_ownership.dart';
import 'package:fluffychat/routes/chat/calls/call_service.dart';
import 'package:fluffychat/routes/chat/calls/call_session.dart';
import 'package:fluffychat/routes/chat/calls/call_token_repo.dart';
import 'package:fluffychat/routes/chat/calls/shell_call.dart';
import 'package:fluffychat/widgets/avatar.dart';
import 'package:fluffychat/widgets/matrix.dart';

/// The call, rendered INSIDE the chat panel it belongs to.
///
/// A call is not a route and not a full-screen takeover: it lives in the same
/// right-hand pane as its conversation, can be minimized to a slim tile at the
/// top of that pane, and the user keeps reading and typing underneath. This is
/// a view of [CallSession] and nothing more — mounting or unmounting it never
/// touches the call itself. The one thing mounting does touch is focus: the
/// panel covers the composer, so whatever was focused underneath lets go.
class CallPanel extends StatefulWidget {
  final CallSession session;

  /// How far below the panel's top its face-and-name content starts, clear of
  /// a header floating over the panel (an activity's goal header). The panel
  /// still fills its space edge to edge; the controls stay at the bottom, and
  /// a short space scrolls the content rather than dropping any of it.
  final double contentTopInset;

  /// Whether an activity call's panel offers Minimize: only where minimizing
  /// docks the call under the activity's goals ([ChatCallHost.docksUnderGoals]).
  final bool canMinimize;

  /// The smallest a call's face is drawn, and the gap under it: with less
  /// room than this the face leaves. Shared with a call with Pangea Bot.
  static const double minAvatar = 40;
  static const double avatarGap = 20;

  const CallPanel({
    required this.session,
    this.contentTopInset = 0,
    this.canMinimize = false,
    super.key,
  });

  @override
  State<CallPanel> createState() => _CallPanelState();
}

class _CallPanelState extends State<CallPanel> {
  CallSession get session => widget.session;

  @override
  void initState() {
    super.initState();
    // Covering a text field does not take its focus, so opening the call over
    // the composer left the keyboard up and the learner typing into a bar
    // they could not see (#8884). Every way of showing the call -- expanding
    // the mini tile, placing or answering, going fullscreen -- mounts this
    // panel, so the panel is the one place that drops the focus it covers.
    FocusManager.instance.primaryFocus?.unfocus();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final theme = Theme.of(context);

    // Opaque for the same reason the minimized bar is (#8681): the panel
    // covers the app in fullscreen and the chat underneath it in the pane, and
    // its dark Material publishes no semantics node of its own -- so on web
    // with the semantics tree on, every node it covers stayed clickable
    // straight through it. Only its own controls should be reachable while it
    // is up, and they are its children, which keep their clicks.
    return Semantics(
      container: true,
      hitTestBehavior: ui.SemanticsHitTestBehavior.opaque,
      child: _belowHeader(
        context,
        ListenableBuilder(
          listenable: session,
          builder: (context, _) {
            if (session.showingSummary) return _summary(context, l10n, theme);
            final layout = CallVideoLayout.from(session.videoFeeds());
            // Live video anywhere puts the panel in its video layout; when every
            // camera is off -- or none was ever on -- it is the voice panel, the
            // same face-and-name screen a call that never turned a camera on
            // shows. A camera switched off mid-call lands there, not on a frozen
            // last frame (#8795).
            final hasVideo = layout.hasVideo;
            return Material(
              // Its own dark surface: every calling product darkens the call
              // area, and a flat container colour reads as an unfinished page.
              color: const Color(0xFF14131A),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (hasVideo) _videoLayer(layout) else _voiceBackdrop(theme),
                  SafeArea(
                    child: Column(
                      children: [
                        // #Pangea
                        // A call played for an activity lives on its
                        // activity's screen: the learner can neither minimize
                        // it to a tile over the session nor make it full
                        // screen. Only when the app itself has put it full
                        // screen is the way back out shown. The row keeps its
                        // height so the panel lays out as before.
                        if (session.activityRoomId == null)
                          _topBar(l10n)
                        else if (session.fullscreen)
                          Align(
                            alignment: Alignment.centerRight,
                            child: _fullscreenButton(l10n),
                          )
                        else
                          const SizedBox(height: kMinInteractiveDimension),
                        // Pangea#
                        Expanded(
                          child: hasVideo
                              ? const SizedBox.shrink()
                              // A short pane takes its space from the avatar,
                              // never from the name or the timer, and never
                              // pushes the controls off the bottom.
                              : _peerPanel(context, l10n, theme),
                        ),
                        if (hasVideo)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: Text(
                              callStatusLine(l10n, session),
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: Colors.white70,
                              ),
                            ),
                          ),
                        if (!session.isFailed)
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 24),
                            child: Column(
                              children: [
                                // Says what happens to the words (transcribed,
                                // saved, readable by both), not only that they
                                // are counted: knowing that is what makes
                                // capturing the other speaker's audio legitimate
                                // (voice-video-calls.instructions.md, "Recording").
                                Text(
                                  // A call played for an activity is saved in
                                  // the activity too, where everyone in it,
                                  // teachers included, can read and hear it.
                                  session.activityRoomId != null
                                      ? l10n.activityCallRecordingNotice
                                      : l10n.callTranscriptSharedNotice,
                                  textAlign: TextAlign.center,
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: Colors.white38,
                                  ),
                                ),
                                // Task 4 (#8792): an unsubscribed local user gets
                                // a way to unlock the whole-call transcript
                                // right where the notice tells them this call is
                                // being saved, rather than only discovering the
                                // gate later inside the transcript reader.
                                // Read live, never cached -- the same "checked
                                // at read time" rule the reader's own paywall
                                // follows.
                                if (!MatrixState
                                    .pangeaController
                                    .subscriptionController
                                    .showSubscriptionGatedContent) ...[
                                  const SizedBox(height: 8),
                                  UnlockButton(
                                    label: l10n
                                        .callTranscriptSubscribeForTranscription,
                                    fontSize: 13,
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 16,
                                      vertical: 8,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        _ownershipBanner(l10n, theme),
                        if (session.isFailed)
                          _failedControls(l10n)
                        else
                          _controls(l10n),
                      ],
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  /// Everything the panel shows (live call, ringing, the ended or declined
  /// summary, an error) starts below a header floating over it
  /// ([CallPanel.contentTopInset]), corner controls included: every state
  /// keeps its content in a SafeArea, so the inset is given once, as top
  /// padding. The backgrounds still fill the panel edge to edge.
  Widget _belowHeader(BuildContext context, Widget child) {
    final inset = widget.contentTopInset;
    if (inset <= 0) return child;
    final media = MediaQuery.of(context);
    if (media.padding.top >= inset) return child;
    return MediaQuery(
      data: media.copyWith(padding: media.padding.copyWith(top: inset)),
      child: child,
    );
  }

  /// The moment after: who it was, that it ended, and how long it lasted.
  ///
  /// Held for three seconds (or an X) before the panel goes -- a call that
  /// vanishes the instant it ends reads as a drop, and the duration is the
  /// one fact the learner looks for.
  ///
  /// The number is [CallSession.callDuration]: the same clock the timer on
  /// screen was counting, frozen at the moment the call ended, so the figure
  /// the learner watched reach 1:08 is the figure they are shown a second
  /// later. Deliberately NOT the segmented talk time the card and the
  /// analytics use -- that restarts at zero after a rejoin -- so this and the
  /// card can differ for one call, by whatever the peer spent vanished inside
  /// the grace window. Two numbers, each right for what it measures, and this
  /// is the one the learner just watched.
  Widget _summary(BuildContext context, L10n l10n, ThemeData theme) {
    final peer = session.peer;
    final name =
        peer?.calcDisplayname() ?? session.room.getLocalizedDisplayname();
    return Material(
      color: const Color(0xFF14131A),
      child: Stack(
        fit: StackFit.expand,
        children: [
          _voiceBackdrop(theme),
          SafeArea(
            child: Column(
              children: [
                Align(
                  alignment: Alignment.topRight,
                  child: _OverlayFreeIconButton(
                    label: l10n.close,
                    icon: const Icon(Icons.close, color: Colors.white),
                    onPressed: session.dismissSummary,
                  ),
                ),
                Expanded(
                  child: Center(
                    child: SingleChildScrollView(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Avatar(
                            mxContent: peer?.avatarUrl,
                            name: name,
                            size: 108,
                            showPresence: false,
                          ),
                          const SizedBox(height: 20),
                          Text(
                            name,
                            style: theme.textTheme.headlineSmall?.copyWith(
                              color: Colors.white,
                              fontWeight: FontWeight.w600,
                            ),
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: 14),
                          Text(
                            session.movedToOtherDevice
                                ? l10n.callContinuingElsewhere
                                : session.wasDeclined
                                ? callStatusLine(l10n, session)
                                : l10n.callEnded,
                            textAlign: TextAlign.center,
                            style: theme.textTheme.titleMedium?.copyWith(
                              color: Colors.white70,
                            ),
                          ),
                          // A moved call is not over for the learner, so it
                          // shows no duration -- only that it continues. Nor
                          // does a declined call: nobody talked.
                          if (!session.movedToOtherDevice &&
                              session.hadPeer) ...[
                            const SizedBox(height: 6),
                            Text(
                              formatCallDuration(session.callDuration),
                              style: theme.textTheme.headlineMedium?.copyWith(
                                color: Colors.white,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 48),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _voiceBackdrop(ThemeData theme) => DecoratedBox(
    decoration: BoxDecoration(
      gradient: LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          theme.colorScheme.primary.withValues(alpha: 0.28),
          const Color(0xFF14131A),
        ],
      ),
    ),
  );

  /// Minimize on the left, fullscreen on the right — and neither is hang up:
  /// resizing the call must never be the thing that ends it.
  Widget _topBar(L10n l10n) => Row(
    mainAxisAlignment: MainAxisAlignment.spaceBetween,
    children: [
      _OverlayFreeIconButton(
        label: l10n.callMinimize,
        icon: const Icon(Icons.expand_more, color: Colors.white),
        onPressed: session.minimize,
      ),
      _fullscreenButton(l10n),
    ],
  );

  Widget _fullscreenButton(L10n l10n) => _OverlayFreeIconButton(
    label: session.fullscreen ? l10n.callExitFullscreen : l10n.callFullscreen,
    icon: Icon(
      session.fullscreen ? Icons.fullscreen_exit : Icons.fullscreen,
      color: Colors.white,
    ),
    onPressed: session.toggleFullscreen,
  );

  static const double _fullAvatar = 108;
  static const double _minAvatar = CallPanel.minAvatar;
  static const double _avatarGap = CallPanel.avatarGap;

  Widget _peerPanel(BuildContext context, L10n l10n, ThemeData theme) {
    final peer = session.peer;
    // The avatar is the one flexible part: it takes what height is left after
    // the name and the status line, up to its full size, shrinking first and
    // leaving altogether when too little is left to read as a face.
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Flexible(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final room = constraints.maxHeight - _avatarGap;
              if (room < _minAvatar) return const SizedBox.shrink();
              final size = room < _fullAvatar ? room : _fullAvatar;
              return Padding(
                padding: const EdgeInsets.only(bottom: _avatarGap),
                child: SizedBox.square(
                  dimension: size,
                  child: FittedBox(
                    child: Stack(
                      clipBehavior: Clip.none,
                      children: [
                        Avatar(
                          mxContent: peer?.avatarUrl,
                          name:
                              peer?.calcDisplayname() ??
                              session.room.getLocalizedDisplayname(),
                          size: _fullAvatar,
                          showPresence: false,
                        ),
                        if (session.peerMuted)
                          Positioned(
                            right: -2,
                            bottom: -2,
                            child: _MuteBadge(),
                          ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ),
        Text(
          peer?.calcDisplayname() ?? session.room.getLocalizedDisplayname(),
          style: theme.textTheme.headlineSmall?.copyWith(
            color: Colors.white,
            fontWeight: FontWeight.w600,
          ),
          textAlign: TextAlign.center,
        ),
        if (peer != null) ...[
          const SizedBox(height: 4),
          Text(
            peer.id,
            style: theme.textTheme.bodySmall?.copyWith(color: Colors.white38),
          ),
        ],
        const SizedBox(height: 14),
        Text(
          callStatusLine(l10n, session),
          textAlign: TextAlign.center,
          style: theme.textTheme.titleMedium?.copyWith(color: Colors.white70),
        ),
      ],
    );
  }

  /// The peer full-bleed with this device inset — the layout every video call
  /// uses. Each tile is its participant's camera when on and their avatar when
  /// off, so a camera switched off shows a face rather than a frozen frame
  /// (#8795); the peer keeps the full-bleed either way.
  Widget _videoLayer(CallVideoLayout layout) => Stack(
    fit: StackFit.expand,
    children: [
      // The PEER always holds the full-bleed, even when only this device's
      // camera is live: a video call must never drop the person on the other
      // end off the screen in favour of your own self-view (#8795). A peer
      // with no live camera shows their avatar here, not a frozen frame.
      _slotTile(layout.peer, isLocal: false),
      if (session.peerMuted)
        Positioned(
          left: 14,
          top: 72 + widget.contentTopInset,
          child: const _MuteBadge(),
        ),
      // This device's inset, shown only once it has published a camera of its
      // own -- its video while on, its avatar the moment it is switched off.
      if (layout.self != null)
        Positioned(
          right: 16,
          // Below a header floating over the panel, like the rest of it.
          top: 72 + widget.contentTopInset,
          width: 108,
          height: 160,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: _slotTile(layout.self, isLocal: true, avatarSize: 72),
          ),
        ),
    ],
  );

  /// One participant's slot, video or avatar. A null [feed] -- the participant
  /// has published no camera at all -- is an off camera too and shows the
  /// avatar; the name and face come from whose slot it is, this device's
  /// ([CallSession.me]) or the peer's.
  Widget _slotTile(
    CallVideoFeed? feed, {
    required bool isLocal,
    double avatarSize = 108,
  }) {
    final user = isLocal ? session.me : session.peer;
    return CallVideoTile(
      track: feed?.track,
      cameraOff: feed?.cameraOff ?? true,
      avatarUrl: user?.avatarUrl,
      name: user?.calcDisplayname() ?? session.room.getLocalizedDisplayname(),
      avatarSize: avatarSize,
    );
  }

  Widget _controls(L10n l10n) {
    final live =
        session.stage == CallStage.connected && !session.isReconnecting;
    final mute = CallButton(
      icon: session.muted ? Icons.mic_off : Icons.mic,
      label: session.muted ? l10n.callUnmute : l10n.callMute,
      background: Colors.white.withValues(alpha: 0.14),
      foreground: Colors.white,
      onPressed: (live && !session.mediaHeld) ? session.toggleMute : null,
    );
    final hangUp = CallButton(
      icon: Icons.call_end,
      label: l10n.callHangUp,
      background: const Color(0xFFD32F2F),
      foreground: Colors.white,
      large: true,
      onPressed: session.endCall,
    );
    final camera = CallButton(
      icon: session.cameraOn ? Icons.videocam : Icons.videocam_off,
      label: session.cameraOn ? l10n.callCameraOff : l10n.callCameraOn,
      background: Colors.white.withValues(alpha: 0.14),
      foreground: Colors.white,
      onPressed: (live && !session.mediaHeld) ? session.toggleCamera : null,
    );
    // #Pangea
    // A call played for an activity is minimized from here, to the tile
    // under the activity's goals, so the learner can see the activity and
    // its vocabulary while they talk. Never while the app holds it full
    // screen, and only where minimizing shows the session with the call
    // docked under its goals ([CallPanel.canMinimize]).
    final inActivity = session.activityRoomId != null;
    final minimize = inActivity && !session.fullscreen && widget.canMinimize
        ? CallButton(
            icon: Icons.expand_more,
            label: l10n.callMinimize,
            background: Colors.white.withValues(alpha: 0.14),
            foreground: Colors.white,
            onPressed: session.minimize,
          )
        : null;
    // One order for every call with a friend, a direct chat's or an
    // activity's, and the one WhatsApp and Discord use: the extras first,
    // then mute, and the red button last. A call with Pangea Bot has a row of
    // its own, with Hang up first (bot_call_panel.dart).
    final buttons = [?minimize, camera, mute, hangUp];
    // Pangea#
    return Padding(
      padding: const EdgeInsets.only(bottom: 28, top: 16),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          for (final (index, button) in buttons.indexed) ...[
            if (index > 0) const SizedBox(width: 22),
            button,
          ],
        ],
      ),
    );
  }

  /// The two-devices-one-call prompt: the choice, or -- when the other device
  /// does not speak this protocol -- the older-version prompt with only a leave.
  /// It names no device: "two of your devices", "your other device".
  Widget _ownershipBanner(L10n l10n, ThemeData theme) {
    final prompt = session.ownershipPrompt;
    if (prompt == null) return const SizedBox.shrink();
    final isChoice = prompt.kind == OwnershipPromptKind.choice;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 4),
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.10),
          borderRadius: BorderRadius.circular(16),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              isChoice ? l10n.callDevicesTitle : l10n.callDevicesOlderTitle,
              textAlign: TextAlign.center,
              style: theme.textTheme.titleMedium?.copyWith(
                color: Colors.white,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              isChoice ? l10n.callDevicesBody : l10n.callDevicesOlderBody,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall?.copyWith(color: Colors.white70),
            ),
            const SizedBox(height: 12),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (isChoice) ...[
                  FilledButton(
                    onPressed: session.chooseThisDevice,
                    child: Text(l10n.callDevicesUseThis),
                  ),
                  const SizedBox(width: 12),
                ],
                OutlinedButton(
                  onPressed: session.leaveForOtherDevice,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.white,
                    side: const BorderSide(color: Colors.white38),
                  ),
                  child: Text(l10n.callDevicesLeaveHere),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  /// A failed call keeps its screen — vanishing on failure is what makes an
  /// error indistinguishable from a crash — until the user dismisses it.
  Widget _failedControls(L10n l10n) => Padding(
    padding: const EdgeInsets.only(bottom: 28, top: 16),
    child: CallButton(
      icon: Icons.close,
      label: l10n.close,
      background: Colors.white.withValues(alpha: 0.14),
      foreground: Colors.white,
      onPressed: session.dismissFailed,
    ),
  );
}

/// One line saying what the call is doing. Shared by the panel and both tiles
/// so no two surfaces can disagree about the same call.
String callStatusLine(L10n l10n, CallSession session) {
  if (session.isFailed) {
    return callFailureLine(
      l10n,
      session.error,
      viewer: session.room.client.userID,
      courseIds: session.room.protectedOwners,
    );
  }
  // Read off the outcome, not the stage: the stage only says so once teardown
  // has finished, and the screen is showing the reason while it runs.
  if (session.wasDeclined) return _declinedLine(l10n, session);
  // A call that is OVER outranks anything it was doing on the way out. The
  // reconnecting flags used to be read first, so a call that ended while a
  // peer's grace was open still read "reconnecting" -- on a phone, minutes
  // after the other side hung up, which is the same false promise the grace
  // itself was fixed for.
  switch (session.stage) {
    case CallStage.ended:
      return l10n.callEnded;
    case CallStage.declined:
      return _declinedLine(l10n, session);
    case CallStage.failed:
      return callFailureLine(
        l10n,
        session.error,
        viewer: session.room.client.userID,
        courseIds: session.room.protectedOwners,
      );
    case CallStage.connecting:
    case CallStage.connected:
      break;
  }
  // Above the ordinary lines, because it is the one thing on this screen the
  // learner cannot discover for themselves: the call looks completely normal
  // to them while the other person hears silence.
  if (session.microphoneRefused) return l10n.callNoMicrophone;
  if (session.isReconnecting) return l10n.callReconnecting;
  if (session.peerReconnecting) {
    return l10n.callPeerReconnecting(
      session.peer?.calcDisplayname() ?? l10n.user,
    );
  }
  switch (session.stage) {
    case CallStage.connecting:
      return session.placedCall ? l10n.callRinging : l10n.callConnecting;
    case CallStage.connected:
      if (!session.hadPeer) return l10n.callRinging;
      // An activity call's last minute shows the time left before its cap.
      final left = session.activityTimeLeft;
      if (left != null && left <= const Duration(minutes: 1)) {
        return l10n.callTimeLeft(formatCallDuration(left));
      }
      return formatCallDuration(_elapsed(session));
    case CallStage.failed:
      return callFailureLine(
        l10n,
        session.error,
        viewer: session.room.client.userID,
        courseIds: session.room.protectedOwners,
      );
    case CallStage.ended:
      return l10n.callEnded;
    case CallStage.declined:
      return _declinedLine(l10n, session);
  }
}

String _declinedLine(L10n l10n, CallSession session) => session.peerWasBusy
    ? l10n.callPeerBusy(session.peer?.calcDisplayname() ?? l10n.user)
    : l10n.callDeclinedByPeer;

/// What went wrong, specifically. One generic string for every failure made
/// no-focus, a refused token, an unreachable SFU and being already in a call
/// all indistinguishable — undiagnosable in the field and unhelpful on screen.
String callFailureLine(
  L10n l10n,
  Object? error, {
  String? viewer,
  Set<String> courseIds = const {},
}) {
  final refusal = ProtectedRefusal.fromError(error, courseIds: courseIds);
  if (refusal != null) return refusal.message(l10n, viewer: viewer);
  if (error is AlreadyInACall) return l10n.callFailedBusy;
  if (error is CallTokenException) {
    return l10n.callFailedService;
  }
  if (error is StateError && error.message.contains('focus')) {
    return l10n.callFailedNoFocus;
  }
  return l10n.callFailed;
}

Duration _elapsed(CallSession session) {
  // The CALL's clock, counted from when it began -- which a rejoined session
  // carries over, so both people read the same number instead of one of them
  // restarting at zero after a refresh. Deliberately NOT talkDuration: that
  // is the segmented time anyone could actually be heard, which is the right
  // answer for the card and the analytics and the wrong one for a timer that
  // is supposed to match the other person's screen.
  //
  // Not clamped here. This used to guard its own subtraction and nothing
  // else, which left the line above -- the fallback taken whenever nobody has
  // arrived yet -- unguarded, and it is the same wall clock underneath. The
  // clamp belongs to the formatter, which is the thing that cannot express a
  // negative, and which both this and the ended-call summary go through.
  final began = session.callStartedAt;
  if (began == null) return session.talkDuration;
  return DateTime.now().difference(began);
}

/// `M:SS`, or `H:MM:SS` past an hour.
///
/// Nothing shorter than no time. The arithmetic below cannot express a
/// negative -- Dart's modulo is never negative, so one second short of nothing
/// formats as "0:59" and a minute short as "59:00", both perfectly plausible
/// durations on a screen whose whole job is to state how long the call was.
/// The clamp lives here, with the assumption, rather than at the call sites:
/// the live timer remembered it and the ended-call summary did not, and the
/// summary is the surface a learner actually reads the number off.
String formatCallDuration(Duration d) {
  final seconds = d.isNegative ? 0 : d.inSeconds;
  final s = (seconds % 60).toString().padLeft(2, '0');
  final m = (seconds ~/ 60) % 60;
  final h = seconds ~/ 3600;
  if (h > 0) return '$h:${m.toString().padLeft(2, '0')}:$s';
  return '$m:$s';
}

/// The minimized call: a slim tile with the essentials — who, how long, mute,
/// hang up — and a tap anywhere else to expand. Docked at the top of the chat
/// pane while its room is open; floating (via the global host) when the user
/// has navigated elsewhere.
class CallMiniTile extends StatelessWidget {
  /// The live call, a friend call or one with Pangea Bot.
  final ShellCall call;

  /// What tapping the tile body does — expand in place (in the chat) or
  /// navigate back to the call's room first (global).
  final VoidCallback onOpen;

  CallMiniTile({required CallSession session, required this.onOpen, super.key})
    : call = CallSessionShell(session);

  const CallMiniTile.shell({
    required this.call,
    required this.onOpen,
    super.key,
  });

  /// Pangea Bot goes by its own name here as everywhere else in the app.
  String _name(L10n l10n) =>
      localizedPangeaUserName(call.userId, l10n) ?? call.name;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final theme = Theme.of(context);
    return ListenableBuilder(
      listenable: call,
      // The tile floats over the app, so it has to WIN the clicks it covers.
      // On web with the semantics tree on (staging forces it via
      // ENABLE_SEMANTICS) a click is dispatched by the `flt-semantics` DOM
      // element under the cursor, not by Flutter's hit test -- and without
      // this the InkWell below is not a container boundary, so the engine
      // parents the whole page underneath it. Its node then blankets the
      // viewport while every page node nested inside it sits ON TOP: a tap on
      // the tile opened whatever button it covered (#8681, the Courses
      // panel's add-course icons), and a tap anywhere else on the page
      // expanded the call. `container` splits the tile back out into its own
      // node, and `opaque` is what earns it `pointer-events: all` and a
      // z-index above its earlier-painted siblings -- the same tool
      // `ModalRoute` uses, and the same fix as #8181 and #7803. The tile's own
      // mute and hang-up buttons are children of this node, so they keep
      // their clicks.
      builder: (context, _) => Semantics(
        container: true,
        hitTestBehavior: ui.SemanticsHitTestBehavior.opaque,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: const Color(0xFF1E1D26),
            borderRadius: BorderRadius.circular(14),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.35),
                blurRadius: 14,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: Material(
            color: Colors.transparent,
            borderRadius: BorderRadius.circular(14),
            child: InkWell(
              borderRadius: BorderRadius.circular(14),
              onTap: onOpen,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 8,
                ),
                child: Row(
                  children: [
                    Avatar(
                      mxContent: call.avatarUrl,
                      name: _name(l10n),
                      userId: call.userId,
                      size: 32,
                      showPresence: false,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            _name(l10n),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: Colors.white,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          Text(
                            call.statusLine(l10n),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: Colors.white70,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 6),
                    Semantics(
                      label: call.muted ? l10n.callUnmute : l10n.callMute,
                      button: true,
                      // a11y-ignore: the name is on the Semantics above. This
                      // tile also renders from GlobalCallTile, which sits above
                      // the router and so has no Overlay ancestor -- a Tooltip
                      // there throws, and one in the banner stopped calls being
                      // answered at all.
                      child: IconButton(
                        // a11y-ignore: named by the Semantics above
                        visualDensity: VisualDensity.compact,
                        icon: Icon(
                          call.muted ? Icons.mic_off : Icons.mic,
                          size: 20,
                          color: Colors.white,
                        ),
                        onPressed: call.canToggleMute ? call.toggleMute : null,
                      ),
                    ),
                    Semantics(
                      label: l10n.callHangUp,
                      button: true,
                      // a11y-ignore: as above -- named by the Semantics, and no
                      // Overlay above the router for a Tooltip to use.
                      child: IconButton(
                        // a11y-ignore: named by the Semantics above
                        visualDensity: VisualDensity.compact,
                        icon: const Icon(
                          Icons.call_end,
                          size: 20,
                          color: Color(0xFFEF5350),
                        ),
                        onPressed: call.hangUp,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A round call control with its name under it.
class CallButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color background;
  final Color foreground;
  final bool large;
  final VoidCallback? onPressed;

  const CallButton({
    super.key,
    required this.icon,
    required this.label,
    required this.background,
    required this.foreground,
    required this.onPressed,
    this.large = false,
  });

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      CallControl(
        icon: icon,
        label: label,
        background: background,
        foreground: foreground,
        onPressed: onPressed,
        size: large ? 66 : CallControl.defaultSize,
      ),
      const SizedBox(height: 8),
      Text(label, style: const TextStyle(color: Colors.white70, fontSize: 12)),
    ],
  );
}

/// The round control itself, with no text of its own: a friend call's row
/// captions it ([CallButton]), a call with Pangea Bot shows it bare, with a
/// tooltip.
class CallControl extends StatelessWidget {
  static const double defaultSize = 56;

  final IconData icon;

  /// The control's name for a screen reader, and its tooltip's text.
  final String label;

  /// What pressing it does, when its name alone does not say.
  final String? semanticsHint;

  /// Whether the control is on, for one that turns something on and off.
  final bool? toggled;
  final Color background;
  final Color foreground;
  final double size;
  final VoidCallback? onPressed;

  /// Whether to show [label] as a tooltip. Off for a friend call: full screen
  /// it renders above the router, where a Tooltip has no Overlay and throws
  /// (#8779).
  final bool tooltip;

  const CallControl({
    super.key,
    required this.icon,
    required this.label,
    required this.background,
    required this.foreground,
    required this.onPressed,
    this.semanticsHint,
    this.toggled,
    this.size = defaultSize,
    this.tooltip = false,
  });

  @override
  Widget build(BuildContext context) {
    final disabled = onPressed == null;
    // Labelled on the CONTROL, not only beside it. A caption is a separate
    // widget, so without this the button itself reaches a screen reader
    // unnamed -- and an end-to-end test can only find it by pixel position,
    // which is what made the call harness silently useless once the layout
    // moved.
    final control = Semantics(
      button: true,
      enabled: !disabled,
      label: label,
      hint: semanticsHint,
      toggled: toggled,
      child: Opacity(
        opacity: disabled ? 0.4 : 1,
        child: Material(
          color: background,
          shape: const CircleBorder(),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: onPressed,
            child: SizedBox.square(
              dimension: size,
              child: Icon(
                icon,
                color: foreground,
                size: size > defaultSize ? 30 : 24,
              ),
            ),
          ),
        ),
      ),
    );
    if (!tooltip) return control;
    // The name is on the Semantics above; said once.
    return Tooltip(message: label, excludeFromSemantics: true, child: control);
  }
}

/// The corner statement that the other person cannot be heard.
///
/// The standard badge every calling product shows; without it, a muted peer
/// is indistinguishable from a broken connection, and the learner talks into
/// a silence they cannot explain.
class _MuteBadge extends StatelessWidget {
  const _MuteBadge();

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    return Semantics(
      label: l10n.callPeerMuted,
      liveRegion: true,
      child: Container(
        padding: const EdgeInsets.all(6),
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.65),
          shape: BoxShape.circle,
        ),
        child: const Icon(Icons.mic_off, size: 18, color: Colors.white),
      ),
    );
  }
}

/// An icon button whose accessible name is a Semantics label, not a Tooltip.
///
/// In fullscreen the global call tile renders [CallPanel] above the router,
/// where nothing has an Overlay ancestor. A Tooltip is an OverlayPortal, so
/// `IconButton(tooltip:)` there threw "No Overlay widget found" on every
/// rebuild and the button rendered as an error box -- a learner in fullscreen
/// had no minimize or exit-fullscreen control (#8779). Same rule the banner
/// and [CallMiniTile] already keep.
class _OverlayFreeIconButton extends StatelessWidget {
  final Widget icon;
  final String label;
  final VoidCallback? onPressed;

  const _OverlayFreeIconButton({
    required this.icon,
    required this.label,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) => Semantics(
    label: label,
    button: true,
    child: IconButton(
      // a11y-ignore: named by the Semantics above -- no Overlay above the
      // router for a Tooltip to render into.
      icon: icon,
      onPressed: onPressed,
    ),
  );
}

/// How a call's video feeds map onto the panel's two slots: the peer's
/// full-bleed and this device's inset.
///
/// Splitting the feeds by participant, rather than laying them out in
/// publication order, is what keeps the peer in the full-bleed whatever either
/// camera is doing. The feeds exist only for cameras that were PUBLISHED, so a
/// call where only THIS device's camera is live has a single feed and it is
/// the local one; laying that out as `feeds.first` put the self-view
/// full-bleed and dropped the peer off the screen entirely (#8795). Here the
/// peer keeps its slot -- shown as its avatar when it has no live camera --
/// and this device is always the inset.
class CallVideoLayout {
  /// The peer's video feed, or null when the peer has published no camera. A
  /// null peer is still laid out full-bleed, as the peer's avatar.
  final CallVideoFeed? peer;

  /// This device's video feed, or null when it has published no camera. The
  /// inset is shown only when this is non-null.
  final CallVideoFeed? self;

  /// Whether any camera is actually live -- the panel is in its video layout
  /// then, and the voice layout (the big peer avatar) otherwise, which is what
  /// a call whose cameras are all off looks like.
  final bool hasVideo;

  const CallVideoLayout({
    required this.peer,
    required this.self,
    required this.hasVideo,
  });

  /// Resolves the peer and self slots from [feeds] (the peer being the first
  /// remote feed, this device the first local one) and whether either camera
  /// is live.
  factory CallVideoLayout.from(List<CallVideoFeed> feeds) {
    CallVideoFeed? peer;
    CallVideoFeed? self;
    for (final feed in feeds) {
      if (feed.isLocal) {
        self ??= feed;
      } else {
        peer ??= feed;
      }
    }
    final hasVideo =
        (peer != null && !peer.cameraOff) || (self != null && !self.cameraOff);
    return CallVideoLayout(peer: peer, self: self, hasVideo: hasVideo);
  }
}

/// One participant's video in a call: their live camera, or their avatar when
/// the camera is off or has not published a frame.
///
/// A camera switched off is not torn down — LiveKit mutes its publication and
/// the last frame stays attached, so a renderer left on it freezes on that
/// frame and repaints black once the view is disposed and rebuilt (#8795).
/// Showing the avatar the moment the camera is off — exactly as a call that
/// never turned one on already does — is the fix, and it is one condition
/// ([CallVideoFeed.cameraOff]) so the peer's full-bleed, this device's inset
/// self-view, and the camera-held-closed path in #8446 all reuse it.
class CallVideoTile extends StatelessWidget {
  /// The published video track. Null when nothing is published; present but
  /// deliberately unrendered when [cameraOff] (it is a frozen last frame).
  final lk.VideoTrack? track;

  /// Whether to show the avatar rather than [track].
  final bool cameraOff;

  /// The participant's avatar and name, for the off/absent state.
  final Uri? avatarUrl;
  final String name;
  final double avatarSize;

  const CallVideoTile({
    required this.track,
    required this.cameraOff,
    required this.avatarUrl,
    required this.name,
    this.avatarSize = 108,
    super.key,
  });

  /// Builds the live-camera view. The default is the real platform renderer; a
  /// widget test overrides it with a findable stand-in, because
  /// [lk.VideoTrackRenderer] opens a real renderer and registers a view on the
  /// track through the SDK's `@internal` API -- neither of which stands up
  /// under `flutter test`. This is the only seam that lets the video layer, and
  /// a camera going off then ON again, be exercised at all. Reset in tearDown.
  @visibleForTesting
  static Widget Function(lk.VideoTrack track) buildVideoView =
      lk.VideoTrackRenderer.new;

  @override
  Widget build(BuildContext context) {
    final live = track;
    // The avatar is the DEFAULT, reached by an explicit off-condition rather
    // than by catching a renderer that failed: a live track that will not paint
    // still mounts its renderer and surfaces its own error, instead of being
    // hidden behind a quietly black fallback.
    if (live != null && !cameraOff) {
      return buildVideoView(live);
    }
    return ColoredBox(
      color: const Color(0xFF14131A),
      child: Center(
        child: Avatar(
          mxContent: avatarUrl,
          name: name,
          size: avatarSize,
          showPresence: false,
        ),
      ),
    );
  }
}
