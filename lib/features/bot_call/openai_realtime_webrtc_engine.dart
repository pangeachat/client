import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'package:flutter_webrtc/flutter_webrtc.dart' as rtc;
import 'package:matrix/matrix.dart' show Logs;

import 'package:fluffychat/features/bot_call/live_voice_engine.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/routes/chat/calls/call_media.dart';

import 'package:livekit_client/livekit_client.dart'
    show AudioTrack, LocalAudioTrack, RemoteAudioTrack, TrackSource;
// The audio session start and stop a livekit Room runs around a call. Not in
// the package's public exports, and the public alternative
// (AudioManager.setAudioSessionOptions) switches livekit to manual audio
// management for good, which would leave later friend calls unmanaged.
// ignore: implementation_imports
import 'package:livekit_client/src/track/audio_management.dart'
    show NativeAudioManagement;

/// [LiveVoiceEngine] over OpenAI's Realtime API by WebRTC (guides
/// voice-webrtc): one peer connection carrying the microphone up and the
/// model's voice down, and a data channel named `oai-events` carrying JSON
/// client and server events. The SDP offer goes to choreo, which posts it to
/// OpenAI with the session it built and returns the answer; no key is on the
/// device (PHASE3-DESIGN section 1).
///
/// The microphone is opened through livekit's own capture, with echo
/// cancellation, so the call's recording reads it through the same tap as a DM
/// call; the model's track is wrapped as a livekit remote track for the same
/// reason.
class OpenAiRealtimeWebRtcEngine extends LiveVoiceEngine {
  static const eventsChannel = 'oai-events';

  final StreamController<VoiceEvent> _events = StreamController.broadcast();
  final StreamController<VoiceConnection> _connection =
      StreamController.broadcast();

  rtc.RTCPeerConnection? _pc;
  rtc.RTCDataChannel? _channel;
  LocalAudioTrack? _mic;
  RemoteAudioTrack? _bot;
  rtc.RTCVideoRenderer? _player;

  /// Events waiting for the channel to open, already encoded, so a caller
  /// changing its map afterwards cannot change what is sent.
  final List<String> _unsent = [];
  bool _closed = false;

  @override
  Stream<VoiceEvent> get events => _events.stream;

  @override
  Stream<VoiceConnection> get connection => _connection.stream;

  @override
  AudioTrack? get micTrack => _mic;

  @override
  AudioTrack? get botTrack => _bot;

  @override
  Future<void> start(NegotiateVoiceCall negotiate) async {
    try {
      await (_starting = _start(negotiate));
    } catch (_) {
      // Nothing half-built outlives a failed start, the microphone least,
      // including what was built after a hang-up that raced it.
      await hangUp();
      await _release();
      rethrow;
    }
    // A hang-up while starting released what existed then; what was built
    // after it is released here.
    if (_closed) await _release();
  }

  Future<void> _start(NegotiateVoiceCall negotiate) async {
    _connection.add(VoiceConnection.connecting);
    // The phone in call mode, exactly as a friend call's Room.connect puts it
    // (livekit Room: NativeAudioManagement.start before connecting): on
    // Android the communication mode the platform echo canceller works in, on
    // iOS the voice-chat session. livekit turns flutter_webrtc's own audio
    // management off, so without this a raw peer connection plays and records
    // in media mode, and the microphone hears the bot from the loudspeaker.
    // Marked only once started: a hang-up meanwhile releases again after this
    // start returns (hangUp awaits it), and that release is the one that stops.
    try {
      await NativeAudioManagement.start();
    } finally {
      // Even a start that failed partway is stopped.
      _audioSession = true;
    }
    if (_closed) return;
    // The friend call's own capture options.
    final mic = _mic = await LocalAudioTrack.create(CallMedia.microphone);
    if (_closed) return;
    mic.mediaStreamTrack.enabled = !_muted;
    final pc = _pc = await rtc.createPeerConnection({});
    pc.onConnectionState = _onConnectionState;
    pc.onTrack = _onTrack;
    _sender = await pc.addTrack(mic.mediaStreamTrack, mic.mediaStream);
    if (_closed) return;
    final channel = _channel = await pc.createDataChannel(
      eventsChannel,
      rtc.RTCDataChannelInit(),
    );
    channel.onDataChannelState = (state) {
      if (state == rtc.RTCDataChannelState.RTCDataChannelOpen) _flush();
    };
    channel.onMessage = _onMessage;

    final offer = await pc.createOffer({});
    await pc.setLocalDescription(offer);
    if (_closed) return;
    final answer = await negotiate(offer.sdp ?? '');
    if (_closed) return;
    await pc.setRemoteDescription(rtc.RTCSessionDescription(answer, 'answer'));
  }

  void _onConnectionState(rtc.RTCPeerConnectionState state) {
    if (_closed) return;
    switch (state) {
      case rtc.RTCPeerConnectionState.RTCPeerConnectionStateConnected:
        _connection.add(VoiceConnection.connected);
      case rtc.RTCPeerConnectionState.RTCPeerConnectionStateDisconnected:
        _connection.add(VoiceConnection.interrupted);
      case rtc.RTCPeerConnectionState.RTCPeerConnectionStateFailed:
      case rtc.RTCPeerConnectionState.RTCPeerConnectionStateClosed:
        // Over for good: released at once, which also reports it closed.
        unawaited(hangUp());
      default:
        break;
    }
  }

  Future<void> _onTrack(rtc.RTCTrackEvent event) async {
    if (_closed || event.track.kind != 'audio' || event.streams.isEmpty) {
      return;
    }
    final stream = event.streams.first;
    _bot = RemoteAudioTrack(
      TrackSource.unknown,
      stream,
      event.track,
      receiver: event.receiver,
    );
    if (kIsWeb) {
      // A browser plays a remote track only through a media element; native
      // platforms play it on their own.
      try {
        final player = rtc.RTCVideoRenderer();
        await player.initialize();
        if (_closed) {
          await player.dispose();
          return;
        }
        _player = player;
        player.srcObject = stream;
      } catch (e, s) {
        ErrorHandler.logError(e: e, s: s, data: {});
      }
    }
  }

  void _onMessage(rtc.RTCDataChannelMessage message) {
    if (message.isBinary) return;
    try {
      final event = VoiceEvent.fromJson(jsonDecode(message.text));
      if (event != null && !_events.isClosed) _events.add(event);
    } catch (e, s) {
      ErrorHandler.logError(e: e, s: s, data: {});
    }
  }

  @override
  void send(Map<String, dynamic> event) {
    if (_closed) return;
    _unsent.add(jsonEncode(event));
    _flush();
  }

  /// Sends held events one after another, in order: each send starts only
  /// when the one before it has returned. A send the channel refuses is
  /// reported; the channel is then broken and the connection's state says so.
  Future<void> _sending = Future.value();

  void _flush() {
    final channel = _channel;
    if (channel == null ||
        channel.state != rtc.RTCDataChannelState.RTCDataChannelOpen) {
      return;
    }
    while (_unsent.isNotEmpty) {
      final event = _unsent.removeAt(0);
      _sending = _sending.then((_) async {
        if (_closed) return;
        try {
          await channel.send(rtc.RTCDataChannelMessage(event));
        } catch (e, s) {
          ErrorHandler.logError(e: e, s: s, data: {});
        }
      });
    }
  }

  /// The learner's choice, kept so a mute made while the microphone is still
  /// opening applies once it is open.
  bool _muted = false;

  /// What sends the microphone to the model.
  rtc.RTCRtpSender? _sender;

  /// The microphone is taken off the connection, not stopped: the local
  /// track keeps capturing, so the recording (which taps it) and the
  /// platform's echo canceller run on as before. Changes apply one at a
  /// time, each to the latest wish, so a quick close-then-open can never
  /// land closed; a failed change is tried once more.
  @override
  void setUplinkOpen(bool open) {
    _uplinkWanted = open;
    _uplinkChain = _uplinkChain.then((_) => _applyUplink());
  }

  bool _uplinkWanted = true;
  bool _uplinkSent = true;
  Future<void> _uplinkChain = Future.value();

  Future<void> _applyUplink({bool retry = true}) async {
    final sender = _sender;
    final mic = _mic;
    final open = _uplinkWanted;
    if (sender == null || mic == null || _closed || open == _uplinkSent) {
      return;
    }
    try {
      await sender.replaceTrack(open ? mic.mediaStreamTrack : null);
      _uplinkSent = open;
    } catch (e, s) {
      ErrorHandler.logError(e: e, s: s, data: {'open': open});
      if (retry) {
        await _applyUplink(retry: false);
      } else if (open && !_closed) {
        // The microphone must never stay off: reopening is tried again
        // until it works or the call ends.
        Timer(const Duration(seconds: 1), () {
          if (_uplinkWanted && !_closed) setUplinkOpen(true);
        });
      }
    }
    // A wish that changed meanwhile is applied in turn; a change that keeps
    // failing is not retried for ever.
    if (_uplinkWanted != open && !_closed) await _applyUplink();
  }

  @override
  void setMuted(bool muted) {
    _muted = muted;
    _mic?.mediaStreamTrack.enabled = !muted;
  }

  @override
  Future<double?> micLevel() => _level(local: true);

  @override
  Future<double?> botLevel() => _level(local: false);

  /// The audio level the connection's statistics report: the microphone's on
  /// its media source, the model's on its inbound stream.
  Future<double?> _level({required bool local}) async {
    final pc = _pc;
    if (pc == null || _closed) return null;
    try {
      for (final report in await pc.getStats()) {
        final values = report.values;
        if (values['kind'] != 'audio') continue;
        final matches = local
            ? report.type == 'media-source'
            : report.type == 'inbound-rtp';
        if (!matches) continue;
        final level = values['audioLevel'];
        if (level is num) return level.toDouble();
      }
    } catch (e, s) {
      // silent-ok: no level this tick; the next poll asks again.
      Logs().w('Could not read the call audio level', e, s);
    }
    return null;
  }

  /// The start in progress, which a hang-up waits out before its final
  /// release, so a microphone still opening is closed before it returns.
  Future<void>? _starting;

  /// The one shutdown every caller waits on.
  Future<void>? _hangingUp;

  @override
  Future<void> hangUp() => _hangingUp ??= _hangUp();

  Future<void> _hangUp() async {
    _closed = true;
    _unsent.clear();
    await _release();
    try {
      // Stops at its next step, as it sees the call closed.
      await _starting;
    } catch (_) {
      // silent-ok: a failed start is reported by its own caller.
    }
    await _release();
    _connection.add(VoiceConnection.closed);
    await _connection.close();
    await _events.close();
  }

  /// Releases every resource that exists, each on its own, so one that fails
  /// to close never keeps the others open. Safe to run again: what it
  /// released is forgotten.
  Future<void> _release() async {
    Future<void> step(Future<void> Function() close) async {
      try {
        await close();
      } catch (e, s) {
        ErrorHandler.logError(e: e, s: s, data: {});
      }
    }

    final channel = _channel;
    _channel = null;
    if (channel != null) await step(channel.close);
    final pc = _pc;
    _pc = null;
    if (pc != null) await step(pc.close);
    final mic = _mic;
    _mic = null;
    if (mic != null) await step(mic.stop);
    // The model's track ends with the connection; it is only forgotten.
    _bot = null;
    final player = _player;
    _player = null;
    if (player != null) await step(player.dispose);
    // Out of call mode once nothing is playing or recording, as a Room's
    // disconnect does.
    if (_audioSession) {
      _audioSession = false;
      // One call at a time (a friend call cannot start or be answered while
      // this one is live), so no other call holds the session here.
      await step(NativeAudioManagement.stop);
    }
  }

  /// Whether this call put the phone in call mode.
  bool _audioSession = false;
}
