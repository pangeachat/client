import 'package:flutter/foundation.dart';

import 'package:matrix/matrix.dart' hide CallSession;

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/chat/calls/active_call.dart';
import 'package:fluffychat/routes/chat/calls/call_panel.dart';
import 'package:fluffychat/routes/chat/calls/call_session.dart';

/// What the app's call shell (the floating tile over the app, the minimized
/// tile in a chat) needs from a live call: a friend call ([CallSession]) or
/// a call with Pangea Bot. One call at a time, whichever kind.
abstract class ShellCall implements Listenable {
  /// The room whose account the call belongs to.
  Room get room;

  /// The one screen the call belongs to and the tile returns to.
  String get homeRoomId;

  /// Who is on the other end, as the tile names them.
  String get name;
  Uri? get avatarUrl;

  /// Their account, so the tile draws them as the rest of the app does
  /// (Pangea Bot by its own name and face, not its profile's).
  String? get userId;

  /// One line saying what the call is doing (the timer while it runs).
  String statusLine(L10n l10n);

  bool get muted;

  /// Whether mute can be toggled right now.
  bool get canToggleMute;
  void toggleMute();

  /// The tile's red button: hangs up (or clears a failed call).
  void hangUp();

  bool get isOver;
  bool get showingSummary;
  bool get fullscreen;

  /// Whether the call's own screen is showing it, so the floating tile stands
  /// down.
  bool get hasPresenter;

  /// Back to the call's full view, wherever it is presented.
  void expand();

  /// Covers the whole app with the call (a call on a non-active account).
  void showFullscreen();
}

/// A friend call in the shell: everything read straight from its session,
/// exactly as the tiles read it before.
class CallSessionShell implements ShellCall {
  final CallSession session;

  const CallSessionShell(this.session);

  @override
  void addListener(VoidCallback listener) => session.addListener(listener);

  @override
  void removeListener(VoidCallback listener) =>
      session.removeListener(listener);

  @override
  Room get room => session.room;

  @override
  String get homeRoomId => session.homeRoomId;

  @override
  String get name =>
      session.peer?.calcDisplayname() ?? session.room.getLocalizedDisplayname();

  @override
  Uri? get avatarUrl => session.peer?.avatarUrl;

  @override
  String? get userId => session.peer?.id;

  @override
  String statusLine(L10n l10n) => callStatusLine(l10n, session);

  @override
  bool get muted => session.muted;

  @override
  bool get canToggleMute =>
      session.stage == CallStage.connected &&
      !session.isReconnecting &&
      !session.mediaHeld;

  @override
  void toggleMute() => session.toggleMute();

  @override
  void hangUp() =>
      session.isFailed ? session.dismissFailed() : session.endCall();

  @override
  bool get isOver => session.isOver;

  @override
  bool get showingSummary => session.showingSummary;

  @override
  bool get fullscreen => session.fullscreen;

  @override
  bool get hasPresenter => session.hasPresenter;

  @override
  void expand() => session.expand();

  @override
  void showFullscreen() => session.showFullscreen();
}
