import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/features/bot_call/bot_call_session.dart';
import 'package:fluffychat/routes/chat/activity_sessions/goal_header_constants.dart';
import 'package:fluffychat/routes/chat/calls/call_panel.dart';
import 'package:fluffychat/routes/chat/calls/call_session.dart';
import 'package:fluffychat/routes/chat/calls/shell_call.dart';
import 'package:fluffychat/widgets/matrix.dart';

/// Hosts the active call INSIDE the chat it belongs to.
///
/// Mounted in every chat view's body stack; renders nothing unless the app's
/// one active call is for THIS room. Expanded, the call panel fills the chat
/// pane; minimized, a slim tile docks at the top and the conversation stays
/// usable underneath.
///
/// While this host is showing the call it registers itself as the call's
/// presenter, which is what keeps the GLOBAL floating tile away — the two can
/// never show at once, and the call is always visible somewhere.
/// The call [roomId]'s screen presents, out of the app's [active] call: the
/// one whose home is that room. A session holding its ended summary still
/// presents; everything else that is over does not.
CallSession? callPresentedIn(String roomId, CallSession? active) {
  if (active == null || (active.isOver && !active.showingSummary)) {
    return null;
  }
  // #Pangea
  // One home per call: a call played for an activity is presented on that
  // activity's screen only, never also in its DM.
  return active.homeRoomId == roomId ? active : null;
  // Pangea#
}

/// Whether [roomId]'s screen is covered by a call's panel (in the chat, or
/// full screen over the app): nothing from its message timeline may open
/// over it. A minimized call leaves the chat in view, except an activity call
/// on a screen it cannot dock in ([docksUnderGoals] false), which
/// [ChatCallHost] shows as its full panel.
bool callPanelCovers(
  String roomId,
  CallSession? active, {
  required bool docksUnderGoals,
}) {
  final call = callPresentedIn(roomId, active);
  if (call == null) return false;
  if (!call.minimized) return true;
  return call.activityRoomId != null && !docksUnderGoals;
}

/// [callPanelCovers] for the call with Pangea Bot: its panel covers
/// [roomId]'s screen unless it is minimized on a screen that docks it.
bool botCallPanelCovers(String roomId, {required bool docksUnderGoals}) {
  final bot = BotCallSession.presentedIn(roomId);
  if (bot == null) return false;
  return !(bot.minimized && docksUnderGoals);
}

/// The app's dark theme for [child], a part of an activity session's goal
/// header, while a call's panel, a friend's or Pangea Bot's, fills the screen
/// under it: the panel is dark in both modes, so a light header over it would
/// mix the two. A direct chat's header is left as it is.
class CallHeaderTheme extends StatelessWidget {
  final String roomId;

  /// As [ChatCallHost.docksUnderGoals].
  final bool docksUnderGoals;

  /// The app's active call; [MatrixState.activeCall] when null.
  final ValueListenable<CallSession?>? calls;
  final Widget child;

  const CallHeaderTheme({
    required this.roomId,
    required this.docksUnderGoals,
    required this.child,
    @visibleForTesting this.calls,
    super.key,
  });

  bool _covered(CallSession? friend) =>
      botCallPanelCovers(roomId, docksUnderGoals: docksUnderGoals) ||
      (friend?.activityRoomId != null &&
          callPanelCovers(roomId, friend, docksUnderGoals: docksUnderGoals));

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: calls ?? Matrix.of(context).activeCall,
    builder: (context, friend, _) => ValueListenableBuilder(
      valueListenable: BotCallSession.active,
      builder: (context, bot, _) => ListenableBuilder(
        listenable: Listenable.merge([?friend, ?bot]),
        // Always a Theme, so the header keeps its state as a call comes and
        // goes.
        builder: (context, _) => Theme(
          data: _covered(friend)
              ? FluffyThemes.darkOf(context)
              : Theme.of(context),
          child: child,
        ),
      ),
    ),
  );
}

/// The bot call shown as the tile docked under [roomId]'s goals.
BotCallSession? botCallDockedIn(String roomId) {
  final bot = BotCallSession.presentedIn(roomId);
  return bot != null && bot.minimized && !bot.isOver ? bot : null;
}

/// The friend call shown as the tile docked under [roomId]'s goals: the
/// activity call presented there, minimized (and not over or full screen).
CallSession? friendCallDockedIn(String roomId, CallSession? active) {
  final call = callPresentedIn(roomId, active);
  if (call == null || call.activityRoomId == null) return null;
  if (call.fullscreen || !call.minimized) return null;
  if (call.isOver && !call.showingSummary) return null;
  return call;
}

class ChatCallHost extends StatefulWidget {
  final String roomId;

  /// How far below the top of the pane the call's content starts: clear of a
  /// floating header the host sits under (an activity's goal header). The
  /// panel itself still covers the whole pane. Zero in a DM.
  final double topInset;

  /// Whether this screen has the activity's goals header with its slot for a
  /// minimized call ([DockedCallTile]): decided by the screen that builds
  /// both, so the host and the tile flip in the same frame. False elsewhere,
  /// where an activity call is never minimized.
  final bool docksUnderGoals;

  /// The app's active call; [MatrixState.activeCall] when null.
  final ValueNotifier<CallSession?>? calls;

  const ChatCallHost({
    required this.roomId,
    this.topInset = 0,
    this.docksUnderGoals = false,
    @visibleForTesting this.calls,
    super.key,
  });

  @override
  State<ChatCallHost> createState() => _ChatCallHostState();
}

class _ChatCallHostState extends State<ChatCallHost> {
  ValueNotifier<CallSession?>? _sessions;
  CallSession? _attachedTo;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final sessions = widget.calls ?? Matrix.of(context).activeCall;
    if (identical(sessions, _sessions)) return;
    _sessions?.removeListener(_onSessionChanged);
    _sessions = sessions..addListener(_onSessionChanged);
    _onSessionChanged();
  }

  /// The session this host should present: the app's active call, when it is
  /// for this host's room.
  CallSession? get _mine => callPresentedIn(widget.roomId, _sessions?.value);

  void _onSessionChanged() {
    // Presence is registered from the fact of PRESENTING, not from being
    // mounted: a chat that is open but not the call's room presents nothing.
    //
    // AFTER the frame, never during it. Attaching notifies the session, and a
    // notification raised while a frame is being built does not reach the
    // widgets that frame has already built -- the global tile builds a few
    // milliseconds before this runs, so it never learned that a presenter had
    // appeared. It stayed on screen above the call panel for the whole call,
    // showing the state it saw at that first build: "Connecting", while the
    // panel beside it counted the minutes.
    void settle() {
      // Deferring means this can arrive after the host is gone -- the learner
      // left the chat between the frame and its callback. dispose() has
      // already detached by then, and attaching from here would leave a
      // presenter nobody owns: the global tile would stand down for a panel
      // that no longer exists, and the live call would have no UI anywhere.
      if (!mounted) return;
      final now = _mine;
      if (now != null && !identical(_attachedTo, now)) {
        _attachedTo?.detachPresenter();
        _attachedTo = now..attachPresenter();
      } else if (now == null && _attachedTo != null) {
        _attachedTo?.detachPresenter();
        _attachedTo = null;
      }
      if (mounted) setState(() {});
    }

    final phase = SchedulerBinding.instance.schedulerPhase;
    if (phase == SchedulerPhase.persistentCallbacks ||
        phase == SchedulerPhase.midFrameMicrotasks) {
      SchedulerBinding.instance.addPostFrameCallback((_) => settle());
      return;
    }
    settle();
  }

  @override
  void didUpdateWidget(ChatCallHost old) {
    super.didUpdateWidget(old);
    // The framework can REUSE this State for a different room — same widget
    // type, same position in the tree, new roomId — and nothing else would
    // re-evaluate whose call this host presents. Without this, the old call
    // kept a presenter registered while this host rendered nothing, and the
    // global tile stood down too: a live call with no UI anywhere.
    if (old.roomId != widget.roomId) _onSessionChanged();
  }

  @override
  void dispose() {
    _sessions?.removeListener(_onSessionChanged);
    _attachedTo?.detachPresenter();
    _attachedTo = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final session = _mine;
    if (session == null) return const SizedBox.shrink();
    return ListenableBuilder(
      listenable: session,
      builder: (context, _) {
        if (session.isOver && !session.showingSummary) {
          return const SizedBox.shrink();
        }
        // In fullscreen the GLOBAL host paints the panel over the whole app;
        // painting it here too would stack two copies.
        if (session.fullscreen) return const SizedBox.shrink();
        // #Pangea
        // An activity call minimized is the tile docked under the activity's
        // goals ([DockedCallTile]), which flips on the same session in the
        // same frame. On a screen with no goals to dock under it is its full
        // panel, never a tile over the session.
        if (session.minimized && session.activityRoomId != null) {
          if (widget.docksUnderGoals) return const SizedBox.shrink();
          return Positioned.fill(
            child: CallPanel(
              session: session,
              contentTopInset: widget.topInset,
            ),
          );
        }
        // Pangea#
        if (session.minimized) {
          // Docked at the top of the pane; the chat stays interactive below.
          return Positioned(
            top: 8 + widget.topInset,
            left: 8,
            right: 8,
            child: SafeArea(
              child: CallMiniTile(session: session, onOpen: session.expand),
            ),
          );
        }
        return Positioned.fill(
          child: CallPanel(
            session: session,
            contentTopInset: widget.topInset,
            canMinimize: widget.docksUnderGoals,
          ),
        );
      },
    );
  }
}

// #Pangea
/// A minimized activity call, docked at the top of the chat under the
/// activity's goal header, which sits in the chat's app bar (#9929): never
/// over the app bar, and under the goal list when that list is open.
///
/// Built only on a screen that docks ([ChatCallHost.docksUnderGoals]); it
/// shows the tile exactly while the room's call is minimized, read from the
/// same session the host reads, so the two flip in the same frame.
class DockedCallTile extends StatefulWidget {
  final String roomId;

  /// The app's active call; [MatrixState.activeCall] when null.
  final ValueListenable<CallSession?>? calls;

  const DockedCallTile({required this.roomId, this.calls, super.key});

  /// The height the docked tile last laid out at, for the timeline's top
  /// spacer ([DockedCallSpacer]). Never read to decide which call UI shows;
  /// a stale value only misplaces the spacer for a frame.
  static final ValueNotifier<double> lastHeight = ValueNotifier(0);

  @override
  State<DockedCallTile> createState() => _DockedCallTileState();
}

class _DockedCallTileState extends State<DockedCallTile> {
  final GlobalKey _tile = GlobalKey();

  ValueListenable<CallSession?> get _calls =>
      widget.calls ?? Matrix.of(context).activeCall;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: _calls,
    builder: (context, active, _) => ValueListenableBuilder(
      valueListenable: BotCallSession.active,
      builder: (context, botCall, _) => ListenableBuilder(
        listenable: Listenable.merge([?active, ?botCall]),
        builder: (context, _) => _tileFor(context, active),
      ),
    ),
  );

  Widget _tileFor(BuildContext context, CallSession? active) {
    final friend = friendCallDockedIn(widget.roomId, active);
    final ShellCall? call = friend != null
        ? CallSessionShell(friend)
        : botCallDockedIn(widget.roomId);
    if (call == null) return const SizedBox.shrink();
    SchedulerBinding.instance.addPostFrameCallback((_) {
      // The host can be gone by the next frame (its screen left).
      if (!mounted) return;
      final height = _tile.currentContext?.size?.height;
      if (height != null) DockedCallTile.lastHeight.value = height;
    });
    final margin = GoalHeaderConstants.dockedCallMargin(context);
    return Align(
      alignment: Alignment.topCenter,
      child: Padding(
        key: _tile,
        padding: EdgeInsets.all(margin),
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            maxWidth: FluffyThemes.columnWidth * 1.5,
          ),
          child: CallMiniTile.shell(call: call, onOpen: call.expand),
        ),
      ),
    );
  }
}

/// The timeline's top spacer, [clearance] plus the docked tile's height
/// while the room's call is docked at the top of the chat.
class DockedCallSpacer extends StatelessWidget {
  final String roomId;
  final double clearance;

  /// The app's active call; [MatrixState.activeCall] when null.
  final ValueListenable<CallSession?>? calls;

  const DockedCallSpacer({
    required this.roomId,
    required this.clearance,
    this.calls,
    super.key,
  });

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: calls ?? Matrix.of(context).activeCall,
    builder: (context, active, _) => ValueListenableBuilder(
      valueListenable: BotCallSession.active,
      builder: (context, botCall, _) => ListenableBuilder(
        listenable: Listenable.merge([
          ?active,
          ?botCall,
          DockedCallTile.lastHeight,
        ]),
        builder: (context, _) => SizedBox(
          height:
              clearance +
              (friendCallDockedIn(roomId, active) != null ||
                      botCallDockedIn(roomId) != null
                  ? DockedCallTile.lastHeight.value
                  : 0),
        ),
      ),
    ),
  );
}
// Pangea#
