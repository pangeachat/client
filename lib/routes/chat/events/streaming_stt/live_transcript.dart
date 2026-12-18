import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:meta/meta.dart';

import 'package:fluffychat/routes/chat/events/streaming_stt/stt_partial_model.dart';
import 'package:fluffychat/routes/chat/events/streaming_stt/stt_stream_repo.dart';
import 'package:fluffychat/routes/chat/events/streaming_stt/stt_stream_state.dart';

/// The words the live transcription server hears in the sound it is given.
/// Owns the connection and no microphone. Sound given before the server is
/// ready waits here, so a slow connection costs no words.
class LiveTranscript {
  LiveTranscript({
    required this.repo,
    this.connectTimeout = const Duration(seconds: 10),
    this.finishTimeout = const Duration(seconds: 5),
  });

  /// The largest message the server takes (the choreographer's
  /// `MAX_FRAME_BYTES`).
  static const int _maxMessageBytes = 64000;

  final SttStreamRepo repo;

  /// How long [connect] waits for the server to say it is ready.
  final Duration connectTimeout;

  /// How long [finish] waits for the words still on their way.
  final Duration finishTimeout;

  /// Fired when the words, or the engine that hears them, change.
  void Function()? onUpdate;

  /// Fired once if the connection ends by itself after it was ready.
  void Function()? onLost;

  // The server settles one segment at each pause and then starts the next from
  // nothing, so the transcript is every settled segment plus the current one.
  final List<String> _settledSegments = <String>[];
  final List<SttWord> _settledWords = <SttWord>[];
  String _interim = '';

  final BytesBuilder _waiting = BytesBuilder(copy: false);
  final List<StreamSubscription<void>> _subscriptions =
      <StreamSubscription<void>>[];
  Future<bool>? _connecting;
  bool _isReady = false;
  bool _isFinishing = false;
  bool _isOver = false;
  bool _saidStop = false;

  /// The settled words alone; the segment being spoken is still changing.
  String get settledText => _settledSegments.join(' ');

  /// The settled words and the segment being spoken, replaced in place.
  String get liveText => <String>[
    ..._settledSegments,
    if (_interim.isNotEmpty) _interim,
  ].join(' ');

  /// What a finished recording says: the settled words, or the last guess when
  /// none settled.
  String get text => settledText.isNotEmpty ? settledText : liveText;

  /// The timings of the words in [settledText].
  List<SttWord> get settledWords => List<SttWord>.unmodifiable(_settledWords);

  /// The language the server was opened with, fixed for the recording.
  String get lang => repo.lang;

  /// The engine the server chose, or a neutral name until it says.
  String get service => repo.selectedProvider ?? 'streaming_v2';

  /// Whether a backup engine is serving because the first one failed.
  bool get isOnBackupEngine => repo.degraded;

  /// Connects. True once the server is ready; false when it refuses, or does
  /// not answer within [connectTimeout].
  Future<bool> connect() => _connecting ??= _connect();

  Future<bool> _connect() async {
    if (_isOver) return false;
    repo.connect();
    _subscriptions.addAll([
      repo.partials.listen(_onPartial),
      repo.state.listen(_onState),
      repo.providerUpdates.listen((_) => onUpdate?.call()),
    ]);
    final isReady = await _awaitState({
      SttStreamState.open,
    }).timeout(connectTimeout, onTimeout: () => false);
    if (_isOver) return false;
    if (!isReady) {
      await close();
      return false;
    }
    _isReady = true;
    _sendWaiting();
    return true;
  }

  /// True when the connection reaches one of [wanted]; false when it ends in
  /// any other way.
  Future<bool> _awaitState(Set<SttStreamState> wanted) async {
    await for (final state in repo.state) {
      if (wanted.contains(state)) return true;
      if (_isEnd(state)) return false;
    }
    return false;
  }

  static bool _isEnd(SttStreamState state) =>
      state == SttStreamState.closed || state == SttStreamState.error;

  /// Gives the server the next piece of the recording.
  void add(Uint8List pcm) {
    if (_isOver) return;
    if (_isReady) {
      repo.sendAudio(pcm);
    } else {
      _waiting.add(pcm);
    }
  }

  void _sendWaiting() {
    final sound = _waiting.takeBytes();
    for (var start = 0; start < sound.length; start += _maxMessageBytes) {
      final end = math.min(start + _maxMessageBytes, sound.length);
      repo.sendAudio(Uint8List.sublistView(sound, start, end));
    }
  }

  void _onPartial(SttPartial partial) {
    final text = partial.transcript.trim();
    if (partial.isFinal || partial.speechFinal) {
      if (text.isNotEmpty) {
        _settledSegments.add(text);
        _settledWords.addAll(partial.words);
      }
      _interim = '';
    } else {
      _interim = text;
    }
    onUpdate?.call();
  }

  void _onState(SttStreamState state) {
    if (!_isEnd(state) || !_isReady || _isFinishing || _isOver) return;
    _isOver = true;
    onLost?.call();
  }

  /// Says the sound is over, waits for the last words, and closes. The server
  /// closes the connection once it has sent them all; a slow or lost one costs
  /// [finishTimeout] at most, connecting included.
  Future<void> finish() async {
    _isFinishing = true;
    await _collectLastWords().timeout(finishTimeout, onTimeout: () {});
    await close();
  }

  Future<void> _collectLastWords() async {
    final connecting = _connecting;
    if (connecting == null || !await connecting || _isOver) return;
    final hasEnded = _awaitState({SttStreamState.closed, SttStreamState.error});
    _sayStop();
    await hasEnded;
  }

  void _sayStop() {
    if (_saidStop) return;
    _saidStop = true;
    repo.stop();
  }

  /// Drops the connection without waiting for more words. Safe to call twice.
  Future<void> close() async {
    _isOver = true;
    _waiting.clear();
    await Future.wait(_subscriptions.map((sub) => sub.cancel()));
    _sayStop();
    await repo.close();
  }

  /// Applies [partial] as if the server had sent it.
  @visibleForTesting
  void debugApplyPartial(SttPartial partial) => _onPartial(partial);
}
