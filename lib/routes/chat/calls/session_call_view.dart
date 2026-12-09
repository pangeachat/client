import 'dart:async';

import 'package:flutter/material.dart';

import 'package:just_audio/just_audio.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/activity_sessions/activity_call_copy.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/widgets/full_width_dialog.dart';
import 'package:fluffychat/routes/chat/calls/call_audio_opus.dart';
import 'package:fluffychat/routes/chat/calls/call_panel.dart';
import 'package:fluffychat/routes/chat/calls/call_playback_controller.dart';
import 'package:fluffychat/routes/chat/calls/session_call_card.dart';
import 'package:fluffychat/routes/chat/calls/session_call_player_slot.dart';
import 'package:fluffychat/routes/chat/calls/turn_timeline.dart';
import 'package:fluffychat/utils/multi_platform_audio_player.dart';
import 'package:fluffychat/widgets/matrix.dart';

/// One recording of a call in its activity session: a learner's copy of a
/// friend call, or the bot call's one copy holding both voices.
class SessionCallRecording {
  final Event copy;

  /// Where its file starts, on the clock the turns are placed on.
  final int startMs;

  /// The call's merged full-call recording (both voices), not one learner's.
  final bool full;

  const SessionCallRecording(this.copy, this.startMs, {this.full = false});
}

/// A call in its activity session, read from its copies there: every turn
/// of both speakers in time order, and the recordings they are heard in.
class SessionCall {
  final List<CallTurn> turns;

  /// For each turn (same order), the recording it is heard in, or null.
  final List<SessionCallRecording?> recordingOf;
  final List<SessionCallRecording> recordings;

  const SessionCall(this.turns, this.recordingOf, this.recordings);

  /// The call [callKey] of [session], from its copies in [events].
  ///
  /// A bot call's copy names each line's speaker and places it in its one
  /// file. A friend call has a copy per learner, each its sender's words
  /// placed in its own file; the two are put on one timeline by each copy's
  /// start (`started_at_ms` + `at_ms`).
  factory SessionCall.of(Room session, String callKey, Iterable<Event> events) {
    final copies = [
      for (final e in events)
        if (callCopyKeyOf(e) == callKey && !e.redacted) e,
    ];
    final me = session.client.userID;
    final raw =
        <
          ({
            String speaker,
            String text,
            int at,
            int fileMs,
            SessionCallRecording? recording,
          })
        >[];
    final recordings = <SessionCallRecording>[];
    SessionCallRecording? full;
    for (final copy in copies) {
      final marker = copy.content[ActivityCallCopy.marker] as Map;
      final started = marker['started_at_ms'];
      final base = started is int ? started : 0;
      // The merged full-call copy: listed first, played as is; it carries no
      // turns, which stay with each learner's own recording. One is shown.
      if (ActivityCallCopy.isMergedCopy(copy.content)) {
        if (full == null || copy.eventId.compareTo(full.copy.eventId) < 0) {
          full = SessionCallRecording(copy, base, full: true);
        }
        continue;
      }
      final hasAudio =
          copy.content['url'] is String || copy.content['file'] is Map;
      final recording = hasAudio ? SessionCallRecording(copy, base) : null;
      if (recording != null) recordings.add(recording);
      final segments = marker['segments'];
      if (segments is! List) continue;
      for (final s in segments) {
        if (s is! Map || s['text'] is! String) continue;
        final at = s['at_ms'];
        if (at is! int) continue;
        final speaker = s['speaker'];
        raw.add((
          speaker: speaker is String ? speaker : copy.senderId,
          text: s['text'] as String,
          at: base + at,
          fileMs: at,
          recording: recording,
        ));
      }
    }
    // One order for the list and for its player, by time then as given.
    final order = List<int>.generate(raw.length, (i) => i)
      ..sort((a, b) {
        final byTime = raw[a].at.compareTo(raw[b].at);
        return byTime != 0 ? byTime : a.compareTo(b);
      });
    final origin = raw.isEmpty ? 0 : raw[order.first].at;
    final turns = <CallTurn>[];
    final recordingOf = <SessionCallRecording?>[];
    for (final i in order) {
      final t = raw[i];
      final user = session.unsafeGetUserFromMemoryOrFallback(t.speaker);
      // Each turn plays to the next turn heard in the same file.
      int? end;
      for (final j in order) {
        if (identical(raw[j].recording, t.recording) && raw[j].at > t.at) {
          end = raw[j].fileMs;
          break;
        }
      }
      final duration = t.recording?.copy.content.tryGetMap<String, Object?>(
        'info',
      )?['duration'];
      end ??= duration is int ? duration : t.fileMs;
      turns.add(
        CallTurn(
          senderId: t.speaker,
          name: user.calcDisplayname(),
          avatarUrl: user.avatarUrl,
          isMe: t.speaker == me,
          at: Duration(milliseconds: t.at - origin),
          text: t.text,
          audioStartMs: t.recording == null ? null : t.fileMs,
          audioEndMs: t.recording == null
              ? null
              : (end < t.fileMs ? t.fileMs : end),
          identityKey: '$i|${t.at}|${t.speaker}',
        ),
      );
      recordingOf.add(t.recording);
    }
    return SessionCall(turns, recordingOf, [?full, ...recordings]);
  }
}

/// Opens the call [callKey] of [session] from its copies there, for someone
/// who cannot open it in the participants' direct chat (a teacher) and for
/// every call with Pangea Bot: the call viewer's own turn list, the line
/// playing highlighted and scrolled to.
Future<void> showSessionCall(
  BuildContext context, {
  required Room session,
  required String callKey,
  required Iterable<Event> events,
}) => showDialog(
  context: context,
  useRootNavigator: false,
  builder: (_) => FullWidthDialog(
    maxWidth: 640,
    maxHeight: 800,
    dialogContent: SessionCallView(
      call: SessionCall.of(session, callKey, events),
    ),
  ),
);

class SessionCallView extends StatefulWidget {
  final SessionCall call;

  const SessionCallView({required this.call, super.key});

  @override
  State<SessionCallView> createState() => _SessionCallViewState();
}

class _SessionCallViewState extends State<SessionCallView> {
  MatrixState? _matrix;
  SessionCallRecording? _current;
  CallPlaybackController? _playback;
  StreamController<Duration>? _position;
  StreamController<bool>? _playing;
  final List<StreamSubscription<Object?>> _subs = [];
  final ValueNotifier<int?> _noActive = ValueNotifier(null);
  final ValueNotifier<bool> _notPlaying = ValueNotifier(false);

  SessionCall get call => widget.call;

  late final SessionCallPlayerSlot<AudioPlayer> _slot;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_matrix != null) return;
    final matrix = _matrix = Matrix.of(context);
    _slot = SessionCallPlayerSlot<AudioPlayer>(
      readShared: () => matrix.audioPlayer,
      writeShared: (player) => matrix.audioPlayer = player,
      ownership: matrix.voiceMessageEventId,
      create: AudioPlayer.new,
      pause: (player) => player.pause(),
      dispose: (player) => player.dispose(),
      isAlive: () => mounted,
      onCreated: (player) {
        for (final sub in _subs) {
          unawaited(sub.cancel());
        }
        _subs
          ..clear()
          ..add(player.positionStream.listen((p) => _position?.add(p)))
          ..add(
            player.playerStateStream.listen((s) => _playing?.add(s.playing)),
          );
      },
    );
  }

  /// The turns as [recording]'s player sees them: only its own turns can be
  /// highlighted or sought, so an index means the same turn in the list.
  List<CallTurn> _turnsFor(SessionCallRecording recording) => [
    for (var i = 0; i < call.turns.length; i++)
      identical(call.recordingOf[i], recording)
          ? call.turns[i]
          : CallTurn(
              senderId: call.turns[i].senderId,
              name: call.turns[i].name,
              isMe: call.turns[i].isMe,
              avatarUrl: call.turns[i].avatarUrl,
              at: call.turns[i].at,
              text: call.turns[i].text,
              identityKey: call.turns[i].identityKey,
            ),
  ];

  /// Makes [recording] the one this view plays and follows.
  void _select(SessionCallRecording recording) {
    if (identical(_current, recording)) return;
    _playback?.dispose();
    _position?.close();
    _playing?.close();
    _current = recording;
    _position = StreamController<Duration>.broadcast();
    _playing = StreamController<bool>.broadcast();
    _playback = CallPlaybackController(
      position: _position!.stream,
      playing: _playing!.stream,
      ownership: _matrix!.voiceMessageEventId,
      mergedEventId: recording.copy.eventId,
      turns: _turnsFor(recording),
      startMergedPlayer: () => _load(recording),
      seek: (at) async => _own(recording)?.seek(at),
      play: () async => _own(recording)?.play(),
    );
    setState(() {});
  }

  /// This view's player for [recording], while it holds the app's player.
  AudioPlayer? _own(SessionCallRecording recording) =>
      _slot.own(recording.copy.eventId);

  /// The load in flight and the recording it is for: a second press while a
  /// file downloads waits for that load rather than playing an empty player.
  Future<void>? _loading;
  SessionCallRecording? _loadingFor;

  /// Takes the app's one audio player for [recording], as the call viewer
  /// does for its full-call recording.
  Future<void> _load(SessionCallRecording recording) {
    final pending = _loading;
    if (pending != null && identical(_loadingFor, recording)) return pending;
    _loadingFor = recording;
    return _loading = _loadNow(recording).whenComplete(() {
      if (identical(_loadingFor, recording)) {
        _loading = null;
        _loadingFor = null;
      }
    });
  }

  Future<void> _loadNow(SessionCallRecording recording) => _slot.load(
    recording.copy.eventId,
    // A call recording: an Ogg Opus one plays as the WAV it decodes to, as
    // every player of a call recording does.
    download: () async => playableCallRecording(
      await recording.copy.downloadAndDecryptAttachment(),
    ),
    setSource: (player, file) => MultiPlatformAudioPlayer(
      audioPlayer: player,
      bytes: file.bytes,
      name: file.name,
      mimeType: file.mimeType,
    ).setAudioSource(),
  );

  Future<void> _toggle(SessionCallRecording recording) async {
    try {
      _select(recording);
      final player = _own(recording);
      if (player != null && player.playing) {
        await player.pause();
        return;
      }
      final pending = _loading;
      if (pending != null && identical(_loadingFor, recording)) {
        await pending;
      } else if (player == null) {
        await _load(recording);
      }
      await _own(recording)?.play();
    } catch (e, s) {
      Logs().w('Could not play a session call recording', e, s);
    }
  }

  void _seekToTurn(int index) {
    final recording = call.recordingOf[index];
    if (recording == null) return;
    _select(recording);
    unawaited(
      _playback!
          .seekToTurn(index)
          .catchError(
            (Object e, StackTrace s) => Logs().w('Seek failed', e, s),
          ),
    );
  }

  @override
  void dispose() {
    _playback?.dispose();
    for (final sub in _subs) {
      unawaited(sub.cancel());
    }
    if (_matrix != null) _slot.release();
    unawaited(_position?.close());
    unawaited(_playing?.close());
    _noActive.dispose();
    _notPlaying.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final theme = Theme.of(context);
    final playback = _playback;
    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.callTranscriptTitle),
        leading: IconButton(
          icon: const Icon(Icons.close),
          tooltip: l10n.close,
          onPressed: Navigator.of(context).pop,
        ),
      ),
      body: Column(
        children: [
          for (final recording in call.recordings)
            ListTile(
              leading: ValueListenableBuilder<bool>(
                valueListenable:
                    identical(_current, recording) && playback != null
                    ? playback.isPlaying
                    : _notPlaying,
                builder: (context, playing, _) => IconButton.filledTonal(
                  icon: Icon(playing ? Icons.pause : Icons.play_arrow),
                  tooltip: playing ? l10n.pause : l10n.playAudio,
                  onPressed: () => _toggle(recording),
                ),
              ),
              title: Text(
                recording.full || call.recordings.length == 1
                    ? l10n.callTranscriptFullCall
                    : recording.copy.senderFromMemoryOrFallback
                          .calcDisplayname(),
                style: theme.textTheme.titleSmall,
              ),
              subtitle: Text(
                formatCallDuration(
                  Duration(
                    milliseconds:
                        (recording.copy.content.tryGetMap<String, Object?>(
                              'info',
                            )?['duration']
                            as int?) ??
                        0,
                  ),
                ),
              ),
            ),
          const Divider(height: 1),
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: TurnTimeline(
                turns: call.turns,
                activeIndex: playback?.activeIndex ?? _noActive,
                isPlaying: playback?.isPlaying ?? _notPlaying,
                onSeekTurn: _seekToTurn,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
