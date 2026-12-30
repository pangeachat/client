import 'dart:async';

import 'package:flutter/foundation.dart';

import 'package:permission_handler/permission_handler.dart';
import 'package:record/record.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/routes/chat/degradation_banner.dart';
import 'package:fluffychat/routes/chat/events/streaming_stt/editable_transcript.dart';
import 'package:fluffychat/routes/chat/events/streaming_stt/live_transcript.dart';
import 'package:fluffychat/routes/chat/events/streaming_stt/stt_provenance.dart';
import 'package:fluffychat/routes/chat/recording_result.dart';
import 'package:fluffychat/routes/chat/recording_take.dart';
import 'package:fluffychat/routes/chat/recording_waveform.dart';

/// Sends a recording (`ChatController.onVoiceMessageSend`). Called before the
/// microphone is off, so [recording] comes later, or is null if it was silent.
/// Without a [streamedTranscript], the whole recording is transcribed first.
///
/// True when the message was sent. False when it was not and the learner has
/// been told, for example when the server refused it.
typedef VoiceMessageSend =
    Future<bool> Function(
      Future<RecordingResult?> recording, {
      StreamingSttSendData? streamedTranscript,
    });

/// Where a voice message is between the press and the send.
enum RecordingPhase {
  idle,

  /// The microphone is opening; no sound is being kept yet.
  starting,
  recording,
  paused,

  /// Recording ended by itself; the learner chooses to send or delete it.
  ended,

  /// Waiting for the last live words.
  finishing,

  /// The learner reads the live transcript, and can fix it, before sending.
  checking,
  sending,
}

/// Why a recording was dropped without being sent.
enum RecordingProblem {
  refused,
  microphoneUnavailable,

  /// A hold ended before any sound was kept.
  letGoTooSoon,
  noSound,
  sendFailed,
}

/// Records one voice message at a time and sends it. Knows nothing of widgets:
/// it notifies when [phase] or the controls change, and has a separate
/// notifier for what changes many times a second.
class RecordingController extends ChangeNotifier {
  RecordingController({
    required this.onSend,
    required this.onSent,
    required this.onProblem,
  });

  /// What the live transcription server takes.
  static const RecordConfig _liveConfig = RecordConfig(
    encoder: AudioEncoder.pcm16bits,
    sampleRate: 16000,
    numChannels: 1,
    echoCancel: true,
    noiseSuppress: true,
  );

  VoiceMessageSend onSend;
  VoidCallback onSent;
  ValueChanged<RecordingProblem> onProblem;

  /// How long the recording is. Changes with each piece of sound kept.
  final ValueNotifier<Duration> elapsed = ValueNotifier(Duration.zero);

  /// The words heard so far, where there is live transcription.
  final ValueNotifier<String> liveText = ValueNotifier('');

  RecordingPhase _phase = RecordingPhase.idle;
  RecordingTake? _take;
  LiveTranscript? _live;
  EditableTranscript? _editable;
  DegradationBannerKind _banner = DegradationBannerKind.none;
  DegradationBannerKind _dismissedBanner = DegradationBannerKind.none;
  bool _isHold = false;
  bool _wasAllowed = false;
  bool _wasHidden = false;
  bool _isKeptForReturn = false;
  RecordingProblem? _problemWhileAside;

  RecordingPhase get phase => _phase;

  bool get isActive => _phase != RecordingPhase.idle;

  /// Whether the microphone is on, or about to be.
  bool get isCapturing => switch (_phase) {
    RecordingPhase.starting ||
    RecordingPhase.recording ||
    RecordingPhase.paused => true,
    _ => false,
  };

  /// Whether this recording outlives its chat's screen. A call in the app
  /// started before it was sent, and answering one opens the caller's chat:
  /// what the learner said waits for them to come back, until they send or
  /// delete it.
  bool get isKeptForReturn => _isKeptForReturn && _isOverUnsent;

  /// Whether the microphone is off, or going off, and nothing is sent yet.
  bool get _isOverUnsent => switch (_phase) {
    RecordingPhase.finishing ||
    RecordingPhase.checking ||
    RecordingPhase.ended => true,
    _ => false,
  };

  /// Why the recording was dropped while its chat was closed ([setAside]),
  /// for the chat to say when it opens again.
  RecordingProblem? get problemWhileAside => _problemWhileAside;

  /// Whether the learner is holding the microphone, or let go to send.
  bool get isHold => _isHold;

  /// Whether the learner's words show as they talk.
  bool get isLive => _live != null;

  String? get liveLanguage => _live?.lang;

  /// The server has no pause, so a recording can pause only without it.
  bool get canPause =>
      !_isHold &&
      !isLive &&
      (_phase == RecordingPhase.recording || _phase == RecordingPhase.paused);

  /// Whether stopping leads to the transcript rather than to sending.
  bool get stopsToCheck => isLive && isCapturing;

  EditableTranscriptController? get editableController => _editable?.controller;

  List<double> get amplitudes => _take?.amplitudes ?? const [];

  /// What to tell the learner about this recording, until they dismiss it.
  DegradationBannerKind get banner =>
      _banner == _dismissedBanner ? DegradationBannerKind.none : _banner;

  void dismissBanner() {
    _dismissedBanner = _banner;
    notifyListeners();
  }

  /// Opens the microphone. [live] hears the words, where the language has live
  /// transcription.
  Future<void> start({
    required bool isHold,
    LiveTranscript? live,
    bool languageUnsupported = false,
  }) async {
    if (isActive) return;
    final take = _take = RecordingTake(
      config: live == null ? _fileConfig() : _liveConfig,
    );
    _isHold = isHold;
    _live = live;
    if (languageUnsupported) {
      _banner = DegradationBannerKind.languageUnsupported;
    }
    _listen(take, live);
    _setPhase(RecordingPhase.starting);
    unawaited(_keepScreenOn(true));
    _wasAllowed = await _isMicrophoneAllowed();
    if (!identical(_take, take)) return;
    if (await _open(take) && live != null) await _connect(live);
  }

  static RecordConfig _fileConfig() => RecordConfig(
    encoder: AudioEncoder.pcm16bits,
    sampleRate: AppSettings.audioRecordingSamplingRate.value,
    numChannels: AppSettings.audioRecordingNumChannels.value,
    autoGain: AppSettings.audioRecordingAutoGain.value,
    echoCancel: AppSettings.audioRecordingEchoCancel.value,
    noiseSuppress: AppSettings.audioRecordingNoiseSuppress.value,
  );

  /// Whether the microphone was allowed before this recording. If not, the
  /// learner may have to let go of the button to answer the question.
  static Future<bool> _isMicrophoneAllowed() async {
    try {
      return await Permission.microphone.status.isGranted;
    } catch (_) {
      // silent-ok: some browsers and computers can't say, so assume it asks.
      return false;
    }
  }

  void _listen(RecordingTake take, LiveTranscript? live) {
    take
      ..onStarted = (() => _setPhase(RecordingPhase.recording))
      ..onSound = _onSound
      ..onEnded = _onEnded;
    live
      ?..onUpdate = _onWords
      ..onLost = _onWordsLost;
  }

  /// Opens the microphone, or says why it did not. False also when the
  /// recording was dropped meanwhile.
  Future<bool> _open(RecordingTake take) async {
    var problem = RecordingProblem.refused;
    try {
      final isOpen = await take.open();
      if (isOpen) return identical(_take, take);
    } catch (e, s) {
      ErrorHandler.logError(e: e, s: s, data: {});
      problem = RecordingProblem.microphoneUnavailable;
    }
    if (identical(_take, take)) _drop(problem);
    return false;
  }

  Future<void> _connect(LiveTranscript live) async {
    final isConnected = await live.connect();
    if (isConnected || !identical(_live, live) || !isCapturing) return;
    // Refused, or too slow: the whole recording is transcribed instead.
    _live = null;
    notifyListeners();
  }

  void _onSound(Uint8List pcm) {
    _live?.add(pcm);
    _wasHidden = false;
    elapsed.value = _take?.duration ?? Duration.zero;
  }

  void _onWords() {
    final live = _live;
    if (live == null) return;
    liveText.value = live.liveText;
    if (live.isOnBackupEngine &&
        _banner != DegradationBannerKind.degradedLive) {
      _banner = DegradationBannerKind.degradedLive;
      notifyListeners();
    }
  }

  void _onWordsLost() {
    unawaited(_live?.close());
    _live = null;
    // Once the microphone is off, why it ended matters more than this.
    if (isCapturing) _banner = DegradationBannerKind.degradedToBatch;
    notifyListeners();
  }

  /// The press was short, or the system took it: keep recording without it.
  void goHandsFree() {
    if (!_isHold) return;
    _isHold = false;
    notifyListeners();
  }

  /// The learner let go of a hold, which sends what they said.
  void letGo() {
    if (!_isHold) return;
    if (_phase != RecordingPhase.starting) {
      unawaited(send());
    } else if (_wasAllowed) {
      _drop(RecordingProblem.letGoTooSoon);
    } else {
      goHandsFree();
    }
  }

  Future<void> pause() async {
    if (!canPause || _phase == RecordingPhase.paused) return;
    _setPhase(RecordingPhase.paused);
    await _take?.pause();
  }

  Future<void> resume() async {
    if (_phase != RecordingPhase.paused) return;
    _setPhase(RecordingPhase.recording);
    await _take?.resume();
  }

  /// The app left the screen. Android gives a hidden app silence for sound, and
  /// a browser may stop the sound.
  void appHidden() {
    _wasHidden = true;
    if (!kIsWeb &&
        defaultTargetPlatform == TargetPlatform.android &&
        _phase == RecordingPhase.recording) {
      _take?.interrupt();
    }
  }

  /// A call in the app is starting, and it takes the microphone. Ends the
  /// recording the way a phone call does: what was said is kept, with why.
  /// One that is already over and not sent is kept too: the phone may have
  /// stopped it when the call rang, or the learner may be checking its words.
  void endForCall() {
    if (_phase == RecordingPhase.starting) {
      // Nothing was kept yet, so there is nothing to send.
      cancel();
      return;
    }
    if (isCapturing) {
      _isKeptForReturn = true;
      _take?.interrupt();
    } else if (_isOverUnsent) {
      _isKeptForReturn = true;
    }
  }

  /// The chat's screen closed with the recording kept ([isKeptForReturn]).
  /// Nobody is there to hear from it until [onSend], [onSent] and [onProblem]
  /// are set again.
  void setAside() {
    // Unexpected, and a failed send keeps the recording.
    onSend = (_, {streamedTranscript}) async =>
        throw StateError('A voice message was sent with its chat closed');
    onSent = () {};
    onProblem = (problem) => _problemWhileAside = problem;
    // The finger that held the microphone went with the chat's screen.
    _isHold = false;
    unawaited(_keepScreenOn(false));
  }

  void _onEnded(RecordingEnd end) {
    if (_phase == RecordingPhase.starting) {
      _drop(RecordingProblem.microphoneUnavailable);
      return;
    }
    if (!isCapturing) return;
    _banner = switch (end) {
      RecordingEnd.limit => DegradationBannerKind.limitReached,
      RecordingEnd.interrupted => DegradationBannerKind.interrupted,
      RecordingEnd.microphoneStopped =>
        kIsWeb && _wasHidden
            ? DegradationBannerKind.interrupted
            : DegradationBannerKind.microphoneStopped,
    };
    if (end == RecordingEnd.limit && _isHold) {
      // Letting go still sends, as it does before the limit.
      _setPhase(RecordingPhase.ended);
      return;
    }
    _isHold = false;
    unawaited(_finish());
  }

  /// The learner pressed stop. Shows the words to check, or sends at once when
  /// there are none.
  Future<void> stop() async {
    if (!isCapturing || _phase == RecordingPhase.starting) return;
    await _finish();
    if (_phase == RecordingPhase.ended) await send();
  }

  /// Turns the microphone off and gets the last words: to [checking] if there
  /// are any, else to [ended].
  Future<void> _finish() async {
    final take = _take;
    final live = _live;
    if (take == null) return;
    _setPhase(RecordingPhase.finishing);
    await take.stop();
    if (!identical(_take, take)) return;
    if (!take.isAudible) {
      _drop(RecordingProblem.noSound);
      return;
    }
    await live?.finish();
    if (!identical(_take, take)) return;
    // Words lost while stopping leave _live empty, and the rest is incomplete.
    final hasWords = identical(_live, live) && (live?.text.trim() ?? '') != '';
    if (hasWords) _editable = _editableFrom(live!);
    _setPhase(hasWords ? RecordingPhase.checking : RecordingPhase.ended);
  }

  static EditableTranscript _editableFrom(LiveTranscript live) =>
      EditableTranscript(
        originalAsrText: live.text,
        words: live.settledWords,
        service: live.service,
        langCode: live.lang,
      );

  /// Sends the recording, with the checked words if the learner checked them.
  Future<void> send() async {
    final take = _take;
    final editable = _editable;
    if (take == null || _isBusy) return;
    final checked = editable?.buildSendData();
    _setPhase(RecordingPhase.sending);
    unawaited(_live?.close());
    final bool isSent;
    try {
      isSent = await onSend(_resultOf(take), streamedTranscript: checked);
    } catch (e, s) {
      ErrorHandler.logError(e: e, s: s, data: {});
      if (identical(_take, take)) _keepUnsent(editable);
      return;
    }
    if (!identical(_take, take)) return;
    if (!take.isAudible) {
      _drop(RecordingProblem.noSound);
      return;
    }
    editable?.markSent();
    _reset();
    if (isSent) onSent();
  }

  /// Lets the learner try again.
  void _keepUnsent(EditableTranscript? editable) {
    _isHold = false;
    _setPhase(
      editable == null ? RecordingPhase.ended : RecordingPhase.checking,
    );
    onProblem(RecordingProblem.sendFailed);
  }

  bool get _isBusy => switch (_phase) {
    RecordingPhase.idle ||
    RecordingPhase.starting ||
    RecordingPhase.finishing ||
    RecordingPhase.sending => true,
    _ => false,
  };

  /// The recording once the microphone is off, or null if it was silent. Left
  /// to finish if the learner leaves the chat meanwhile: they already sent it.
  static Future<RecordingResult?> _resultOf(RecordingTake take) async {
    await take.stop();
    if (!take.isAudible) return null;
    return RecordingResult(
      wav: take.toWav(),
      milliseconds: take.duration.inMilliseconds,
      waveform: RecordingWaveform.fromAmplitudes(take.amplitudes),
    );
  }

  /// Drops the recording. A message being sent can't be called back.
  void cancel() {
    if (_phase == RecordingPhase.sending) return;
    _reset();
  }

  void _drop(RecordingProblem problem) {
    _reset();
    onProblem(problem);
  }

  void _reset() {
    if (!isActive) return;
    _release();
    _banner = _dismissedBanner = DegradationBannerKind.none;
    _isHold = _wasAllowed = _wasHidden = _isKeptForReturn = false;
    elapsed.value = Duration.zero;
    liveText.value = '';
    _setPhase(RecordingPhase.idle);
  }

  void _release() {
    unawaited(_take?.close());
    unawaited(_live?.close());
    final editable = _editable;
    _take = null;
    _live = null;
    _editable = null;
    editable
      ?..markCancelled()
      ..dispose();
    unawaited(_keepScreenOn(false));
  }

  static Future<void> _keepScreenOn(bool isOn) async {
    try {
      await WakelockPlus.toggle(enable: isOn);
    } catch (e, s) {
      // A screen that may turn off is no reason to stop recording.
      ErrorHandler.logError(e: e, s: s, data: {'isOn': isOn});
    }
  }

  void _setPhase(RecordingPhase phase) {
    _phase = phase;
    notifyListeners();
  }

  @override
  void dispose() {
    if (isActive) _release();
    elapsed.dispose();
    liveText.dispose();
    super.dispose();
  }
}
