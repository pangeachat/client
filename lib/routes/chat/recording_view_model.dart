import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';

import 'package:matrix/matrix.dart';

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/chat/degradation_banner.dart';
import 'package:fluffychat/routes/chat/events/streaming_stt/live_transcript.dart';
import 'package:fluffychat/routes/chat/recording_controller.dart';
import 'package:fluffychat/routes/chat/recording_press.dart';
import 'package:fluffychat/routes/chat/recording_problem_message.dart';

class PermissionException implements Exception {}

/// Records voice messages for the message box it builds. The
/// [RecordingController] does the recording; this handles what needs the
/// screen: the press, the focus, the Escape key and what a screen reader says.
class RecordingViewModel extends StatefulWidget {
  final Room room;
  final VoiceMessageSend onSend;

  /// Connects to live transcription for one recording. Null where there is
  /// none.
  final LiveTranscript Function()? liveTranscriptFactory;

  /// Whether the language is the reason there is no live transcription, which
  /// the learner is told.
  final bool languageUnsupportedForStreaming;

  final Widget Function(BuildContext, RecordingViewModelState) builder;

  const RecordingViewModel({
    required this.room,
    required this.onSend,
    required this.builder,
    this.liveTranscriptFactory,
    this.languageUnsupportedForStreaming = false,
    super.key,
  });

  @override
  RecordingViewModelState createState() => RecordingViewModelState();
}

class RecordingViewModelState extends State<RecordingViewModel> {
  /// Whether a voice message is being recorded anywhere, so that nothing is
  /// read aloud into the microphone.
  static bool isRecordingAnywhere = false;

  /// The chats' message boxes on screen, each of which may be recording.
  static final Set<RecordingViewModelState> _onScreen = {};

  /// Recordings a call ended whose chat has closed since, by account and
  /// room. Answering a call opens the caller's chat, and what the learner said
  /// must still be there, with why it stopped, when they come back.
  static final Map<String, RecordingController> _keptForReturn = {};

  static String _keyOf(Room room) => '${room.client.clientName} ${room.id}';

  /// An account signed out: what it recorded goes with it.
  static void dropKept(Client account) {
    // One on screen would be kept again when its chat closes.
    for (final state in _onScreen.toList()) {
      if (state.widget.room.client == account) state.controller.cancel();
    }
    final ofAccount = '${account.clientName} ';
    _keptForReturn.removeWhere((key, kept) {
      if (!key.startsWith(ofAccount)) return false;
      kept.dispose();
      return true;
    });
  }

  /// A call in the app is starting: it takes the microphone, so a recording
  /// ends as it does for a phone call.
  static void endForCall() {
    for (final state in _onScreen.toList()) {
      state.controller.endForCall();
    }
  }

  late RecordingController controller;
  late final AppLifecycleListener _lifecycle;

  final FocusNode micFocus = FocusNode();

  /// The recording row's main button, which stays through every phase.
  final FocusNode controlsFocus = FocusNode();

  /// Around the recording row, to know whether the focus is in it.
  final FocusNode rowFocus = FocusNode(
    canRequestFocus: false,
    skipTraversal: true,
  );

  RecordingPress? _press;
  RecordingPhase _lastPhase = RecordingPhase.idle;
  DegradationBannerKind _lastBanner = DegradationBannerKind.none;
  bool _wasHold = false;
  bool _returnsFocusToMic = false;

  bool get isRecording => controller.isActive;

  /// The press on the microphone, while the learner holds it.
  RecordingPress? get press => controller.isHold ? _press : null;

  @override
  void initState() {
    super.initState();
    _own(
      _takeKept() ??
          RecordingController(
            onSend: widget.onSend,
            onSent: _onSent,
            onProblem: _onProblem,
          ),
    );
    _onScreen.add(this);
    _lifecycle = AppLifecycleListener(onHide: () => controller.appHidden());
  }

  String get _keptKey => _keyOf(widget.room);

  void _own(RecordingController recording) {
    controller = recording
      ..onSend = widget.onSend
      ..onSent = _onSent
      ..onProblem = _onProblem
      ..addListener(_onChanged);
    // A recording that was kept is neither new nor news.
    _lastPhase = controller.phase;
    _lastBanner = controller.banner;
    _wasHold = controller.isHold;
    isRecordingAnywhere = isRecordingAnywhere || controller.isActive;
  }

  /// The recording kept for this chat. One dropped while the learner was away
  /// is not it, and they are told why it was dropped.
  RecordingController? _takeKept() {
    final kept = _keptForReturn.remove(_keptKey);
    if (kept == null || kept.isActive) return kept;
    final problem = kept.problemWhileAside;
    kept.dispose();
    if (problem != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _onProblem(problem);
      });
    }
    return null;
  }

  /// Takes the recording kept for this chat, if it is not recording. The same
  /// chat can open again before its old screen has closed, for example when
  /// a call is answered in a chat that was open at one of its messages.
  void _takeKeptLate() {
    if (!mounted || isRecording) return;
    final kept = _takeKept();
    if (kept == null) return;
    controller
      ..removeListener(_onChanged)
      ..dispose();
    setState(() => _own(kept));
  }

  void _onSent() => _announce(L10n.of(context).recordingSent);

  void _onProblem(RecordingProblem problem) =>
      RecordingProblemMessage.show(context, problem);

  @override
  void didUpdateWidget(RecordingViewModel oldWidget) {
    super.didUpdateWidget(oldWidget);
    controller.onSend = widget.onSend;
  }

  @override
  void dispose() {
    if (isRecording) isRecordingAnywhere = false;
    _lifecycle.dispose();
    _press?.dispose();
    _onScreen.remove(this);
    controller.removeListener(_onChanged);
    if (controller.isKeptForReturn) {
      controller.setAside();
      final key = _keptKey;
      _keptForReturn.remove(key)?.dispose();
      _keptForReturn[key] = controller;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        for (final state in _onScreen.toList()) {
          if (state._keptKey == key) state._takeKeptLate();
        }
      });
    } else {
      controller.dispose();
    }
    micFocus.dispose();
    controlsFocus.dispose();
    rowFocus.dispose();
    super.dispose();
  }

  /// A finger or a mouse went down on the microphone.
  void startFromPress(PointerDownEvent down) {
    if (isRecording) return;
    _press?.dispose();
    _press = RecordingPress(down, onEnded: _onPressEnded);
    _returnsFocusToMic = false;
    _start(isHold: true);
  }

  /// The microphone was pressed from a keyboard or a screen reader.
  void startHandsFree() {
    if (isRecording) return;
    _returnsFocusToMic = true;
    _start(isHold: false);
  }

  void _start({required bool isHold}) {
    // Asked early, so that sending doesn't wait for the server's size limit.
    unawaited(widget.room.client.getConfig());
    unawaited(
      controller.start(
        isHold: isHold,
        live: widget.liveTranscriptFactory?.call(),
        languageUnsupported: widget.languageUnsupportedForStreaming,
      ),
    );
  }

  void _onPressEnded(RecordingPressEnd end) {
    if (!controller.isHold) return;
    switch (end) {
      case RecordingPressEnd.tapped || RecordingPressEnd.lost:
        controller.goHandsFree();
      case RecordingPressEnd.released:
        controller.letGo();
      case RecordingPressEnd.slidAway:
        cancel();
    }
  }

  void cancel() {
    if (!isRecording) return;
    controller.cancel();
    if (!isRecording) _announce(L10n.of(context).recordingCanceled);
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent ||
        event.logicalKey != LogicalKeyboardKey.escape ||
        !controller.isCapturing) {
      return KeyEventResult.ignored;
    }
    cancel();
    return KeyEventResult.handled;
  }

  void _onChanged() {
    isRecordingAnywhere = controller.isActive;
    _announceChange();
    _moveFocus();
    _lastPhase = controller.phase;
    _lastBanner = controller.banner;
    _wasHold = controller.isHold;
    setState(() {});
  }

  /// To the recording controls once hands-free recording replaces the message
  /// box, and back to the microphone if that is where the learner started.
  void _moveFocus() {
    final isHandsFree = isRecording && !controller.isHold;
    final wasHandsFree = _lastPhase != RecordingPhase.idle && !_wasHold;
    if (isHandsFree && !wasHandsFree) {
      _focusNextFrame(controlsFocus);
    } else if (!isRecording && rowFocus.hasFocus && _returnsFocusToMic) {
      _focusNextFrame(micFocus);
    }
  }

  void _focusNextFrame(FocusNode node) =>
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && node.context != null) node.requestFocus();
      });

  void _announceChange() {
    final l10n = L10n.of(context);
    if (controller.banner != _lastBanner) {
      _announce(DegradationBanner.messageOf(controller.banner, l10n));
    }
    if (controller.phase == _lastPhase) return;
    _announce(switch (controller.phase) {
      RecordingPhase.starting => l10n.readAloudStarting,
      RecordingPhase.recording => l10n.recording,
      RecordingPhase.paused => l10n.recordingPaused,
      RecordingPhase.checking when _lastPhase == RecordingPhase.finishing =>
        l10n.recordingCheckWords,
      RecordingPhase.sending => l10n.recordingSending,
      _ => null,
    });
  }

  void _announce(String? message) {
    if (message == null) return;
    SemanticsService.sendAnnouncement(
      View.of(context),
      message,
      Directionality.of(context),
    );
  }

  @override
  Widget build(BuildContext context) => Focus(
    canRequestFocus: false,
    skipTraversal: true,
    onKeyEvent: _onKey,
    child: widget.builder(context, this),
  );
}
