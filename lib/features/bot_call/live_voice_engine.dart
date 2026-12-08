import 'dart:async';

import 'package:livekit_client/livekit_client.dart' show AudioTrack;

/// One event from the live voice model, as it arrived: its `type` and the
/// whole decoded event. The controller reads the fields it needs by name.
class VoiceEvent {
  final String type;
  final Map<String, dynamic> data;

  const VoiceEvent(this.type, this.data);

  /// An event decoded from the model's events channel, or null when it is not
  /// an event (no `type`).
  static VoiceEvent? fromJson(Object? json) {
    if (json is! Map) return null;
    final type = json['type'];
    if (type is! String || type.isEmpty) return null;
    return VoiceEvent(type, Map<String, dynamic>.from(json));
  }
}

/// Where the connection to the voice model stands.
enum VoiceConnection {
  /// Negotiating; nothing to hear yet.
  connecting,

  /// Audio and events flow.
  connected,

  /// The network went away; it may come back.
  interrupted,

  /// Over, by hang-up or for good.
  closed,
}

/// Trades this device's SDP offer for the voice model's answer, through
/// choreo (no key on the phone). Throws on a refusal.
typedef NegotiateVoiceCall = Future<String> Function(String offerSdp);

/// A live voice conversation with a model, on this device: the microphone
/// goes up, the model's voice comes back, and events flow both ways.
///
/// One implementation today ([OpenAiRealtimeWebRtcEngine]); the controller
/// knows only this, so the engine can be swapped.
abstract class LiveVoiceEngine {
  /// Opens the microphone, negotiates through [negotiate] and connects.
  Future<void> start(NegotiateVoiceCall negotiate);

  /// Sends one client event to the model (for example `response.create`).
  /// Sent once the events channel is open; held until then.
  void send(Map<String, dynamic> event);

  /// Ends the learner's turn: commits what the microphone sent since the last
  /// commit, so the model transcribes it.
  void commit() => send({'type': 'input_audio_buffer.commit'});

  /// Asks the model for one spoken reply.
  void createResponse() => send({'type': 'response.create'});

  /// Mutes or unmutes the microphone.
  void setMuted(bool muted);

  /// Whether the microphone is sent to the model. Closed while the bot's line
  /// plays, so nothing the microphone hears then (speech, noise, the
  /// loudspeaker's echo) reaches the model. Unlike [setMuted] it leaves the
  /// microphone itself running, so the call's own recording and echo
  /// cancellation are untouched.
  void setUplinkOpen(bool open) {}

  /// Closes the connection and releases the microphone. Idempotent.
  Future<void> hangUp();

  /// Events from the model, in arrival order.
  Stream<VoiceEvent> get events;

  /// The connection's state as it changes.
  Stream<VoiceConnection> get connection;

  /// The microphone's current level, 0 to 1, or null when unknown.
  Future<double?> micLevel();

  /// The model's current voice level, 0 to 1, or null when unknown.
  Future<double?> botLevel();

  /// The learner's microphone track, for recording; null before [start].
  AudioTrack? get micTrack;

  /// The model's voice track, for recording; null until it arrives.
  AudioTrack? get botTrack;
}
