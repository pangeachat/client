import 'dart:async';

import 'package:flutter/material.dart';

import 'package:async/async.dart';
import 'package:flutter_linkify/flutter_linkify.dart';
import 'package:just_audio/just_audio.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/config/app_config.dart';
import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/features/analytics/listening_exposure_declaration.dart';
import 'package:fluffychat/features/dosage/dosage_audio_category.dart';
import 'package:fluffychat/features/dosage/dosage_shared_player_tracker.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/chat/calls/call_audio_opus.dart';
import 'package:fluffychat/routes/chat/events/audio_playback_speed_controller.dart';
import 'package:fluffychat/routes/chat/toolbar/message_practice/message_audio_card.dart';
import 'package:fluffychat/utils/error_reporter.dart';
import 'package:fluffychat/utils/file_description.dart';
import 'package:fluffychat/utils/localized_exception_extension.dart';
import 'package:fluffychat/utils/matrix_sdk_extensions/event_extension.dart';
import 'package:fluffychat/utils/multi_platform_audio_player.dart';
import 'package:fluffychat/utils/url_launcher.dart';
import 'package:fluffychat/widgets/announcing_snackbar.dart';
import '../../widgets/matrix.dart';

// #Pangea
// Pangea#

class AudioPlayerWidget extends StatefulWidget {
  final Color color;
  final Color linkColor;
  final double fontSize;
  // #Pangea
  // final Event event;
  final Event? event;
  final String eventId;
  final String roomId;
  final String senderId;
  final PangeaAudioFile? matrixFile;
  final bool autoplay;
  final bool enableClicks;
  final AudioPlaybackSpeedController? playbackSpeedController;

  /// Shows the clip's length throughout. By default the time shown becomes the
  /// elapsed time as soon as playback starts, which on an [autoplay] player
  /// means the length is never seen. The waveform still shows the progress.
  final bool alwaysShowLength;

  /// Which kind of listening a playback through THIS instance is, or null to
  /// measure nothing.
  ///
  /// **Supplied by the caller and never inferred here, because this widget
  /// cannot tell.** Three call sites hand it audio — the timeline, the message
  /// practice card and the analytics practice widget — and none of its own
  /// fields discriminates them: [senderId] is the learner's own mxid for the
  /// practice widget's TTS audio, and [eventId] is a string-mangled key
  /// (`_overlay`, `_practice`, `_button` suffixes), not a Matrix event id.
  /// Instrumenting on those would produce an uncategorisable signal, so each
  /// caller names its own, and a playback that is not listening, such as a
  /// learner hearing their own recording back, passes nothing.
  final DosageListeningCategory? listeningCategory;

  /// The lemmas this audio covers, for listening exposure.
  ///
  /// Voice-message playback is the one listening path outside the TTS entry
  /// point, so it declares its lemmas here instead. Threaded in rather than
  /// derived: this widget is handed ids and a file, not a transcript. The
  /// practice surfaces that reuse this player pass nothing and so declare the
  /// default exemption, exactly as they pass no category.
  final ListeningExposureDeclaration exposure;
  // Pangea#

  static const int wavesCount = 40;

  const AudioPlayerWidget(
    this.event, {
    required this.color,
    required this.linkColor,
    required this.fontSize,
    // #Pangea
    required this.eventId,
    required this.roomId,
    required this.senderId,
    this.matrixFile,
    this.autoplay = false,
    this.enableClicks = true,
    this.playbackSpeedController,
    this.alwaysShowLength = false,
    this.listeningCategory,
    this.exposure = const ListeningExposureDeclaration.exempt(
      "not a timeline voice message, or no usable transcript",
    ),
    // Pangea#
    super.key,
  });

  @override
  AudioPlayerState createState() => AudioPlayerState();
}

enum AudioPlayerStatus { notDownloaded, downloading, downloaded }

class AudioPlayerState extends State<AudioPlayerWidget> {
  static const double buttonSize = 36;

  AudioPlayerStatus status = AudioPlayerStatus.notDownloaded;
  double? _downloadProgress;

  late final MatrixState matrix;
  List<int>? _waveform;
  String? _durationString;

  // #Pangea
  StreamSubscription? _onAudioStateChanged;

  double playbackSpeed = 1.0;

  /// Elapsed-playback accounting for the dosage listening signal. A DEDICATED
  /// subscription rather than a hook into [_onAudioStateChanged]: that one is
  /// re-attached by both [_onPlayerChange] and [_onButtonTap] and is not scoped
  /// to this widget owning the shared player, so measuring off it would count
  /// somebody else's playback.
  StreamSubscription<PlayerState>? _listeningSub;

  /// Null — and therefore measuring nothing — unless the caller named a
  /// category. The practice surfaces name none.
  DosageSharedPlayerTracker? _listeningTracker;

  /// Whether the playback currently in flight has already banked its exposure.
  /// Reset when a fresh playback starts, so a replay counts again: exposure is
  /// deliberately not deduplicated — repetition is the variable.
  bool _exposureRecorded = false;

  /// Whether the learner moved the playhead during this playback.
  ///
  /// Completion alone does not mean the message was heard: dragging the slider
  /// to the last second of a two-minute voice message reaches `completed`
  /// having played almost none of it. There is no per-word coverage to consult,
  /// so a scrubbed playback declines to record rather than guessing which words
  /// were reached.
  bool _scrubbed = false;
  // Pangea#

  /// Banks this message's lemmas once the playback that THIS widget owns runs
  /// to completion.
  ///
  /// On completion rather than on start, for the same reason read-aloud mints
  /// in its `finally`: a playback the learner scrubs away from or interrupts
  /// did not expose them to the words it never reached.
  void _recordExposure(bool playing, bool completed) {
    if (matrix.voiceMessageEventId.value != widget.eventId) return;
    if (playing && !completed) {
      _exposureRecorded = false;
      _scrubbed = false;
      return;
    }
    if (!completed || _exposureRecorded || _scrubbed) return;
    _exposureRecorded = true;
    widget.exposure.record(matrix.client.userID);
  }

  @override
  void dispose() {
    // #Pangea
    // UNCONDITIONAL, and before everything else. The teardown below runs only
    // when this widget owns the shared player, so anything left inside it leaks
    // for every other bubble on screen. Closing the measurement here is also
    // what counts a playback the learner navigated away from mid-way: they heard
    // what they heard, and no playback path distinguishes "stopped" from
    // "finished" anyway.
    matrix.voiceMessageEventId.removeListener(_onListeningOwnershipChange);
    _listeningSub?.cancel();
    _listeningSub = null;
    _listeningTracker?.close();
    // UNCONDITIONAL, like the listening cleanup above and for the same reason:
    // `_onPlayerChange` is added to `voiceMessageEventId` in `initState`
    // REGARDLESS of ownership, and `_onAudioStateChanged` may be attached by
    // `_onButtonTap`/`_onPlayerChange` without this widget owning the player.
    // Cleaning them up only inside the owns-the-player branch below leaked one
    // listener (and possibly a stream subscription) on the long-lived shared
    // notifier for every AudioPlayerWidget that unmounts without owning it --
    // amplified by the call-transcript screen, which mounts/unmounts several
    // per-device players.
    matrix.voiceMessageEventId.removeListener(_onPlayerChange);
    _onAudioStateChanged?.cancel();
    _onAudioStateChanged = null;
    // Pangea#
    super.dispose();
    // #Pangea
    widget.playbackSpeedController?.playbackSpeed.removeListener(
      _onUpdatePlaybackSpeed,
    );
    // final audioPlayer = matrix.voiceMessageEventId.value != widget.event.eventId
    final audioPlayer = matrix.voiceMessageEventId.value != widget.eventId
        // Pangea#
        ? null
        : matrix.audioPlayer;
    if (audioPlayer != null) {
      // #Pangea
      // if (audioPlayer.playing && !audioPlayer.isAtEndPosition) {
      //   WidgetsBinding.instance.addPostFrameCallback((_) {
      //     ScaffoldMessenger.of(matrix.context).showMaterialBanner(
      //       MaterialBanner(
      //         padding: EdgeInsets.zero,
      //         leading: StreamBuilder(
      //           stream: audioPlayer.playerStateStream.asBroadcastStream(),
      //           builder: (context, _) => IconButton(
      //             onPressed: () {
      //               if (audioPlayer.isAtEndPosition) {
      //                 audioPlayer.seek(Duration.zero);
      //               } else if (audioPlayer.playing) {
      //                 audioPlayer.pause();
      //               } else {
      //                 audioPlayer.play();
      //               }
      //             },
      //             icon: audioPlayer.playing && !audioPlayer.isAtEndPosition
      //                 ? const Icon(Icons.pause_outlined)
      //                 : const Icon(Icons.play_arrow_outlined),
      //           ),
      //         ),
      //         content: StreamBuilder(
      //           stream: audioPlayer.positionStream.asBroadcastStream(),
      //           builder: (context, _) => GestureDetector(
      //             onTap: () => FluffyChatApp.router.go(
      //               '/rooms/${widget.event.room.id}?event=${widget.event.eventId}',
      //             ),
      //             child: Text(
      //               '🎙️ ${audioPlayer.position.minuteSecondString} / ${audioPlayer.duration?.minuteSecondString} - ${widget.event.senderFromMemoryOrFallback.calcDisplayname()}',
      //               maxLines: 1,
      //               overflow: TextOverflow.ellipsis,
      //             ),
      //           ),
      //         ),
      //         actions: [
      //           IconButton(
      //             onPressed: () {
      //               audioPlayer.pause();
      //               audioPlayer.dispose();
      //               matrix.voiceMessageEventId.value = matrix.audioPlayer =
      //                   null;

      //               WidgetsBinding.instance.addPostFrameCallback((_) {
      //                 ScaffoldMessenger.of(
      //                   matrix.context,
      //                 ).clearMaterialBanners();
      //               });
      //             },
      //             icon: const Icon(Icons.close_outlined),
      //           ),
      //         ],
      //       ),
      //     );
      //   });
      //   return;
      // }
      // Pangea#
      audioPlayer.pause();
      audioPlayer.dispose();
      matrix.voiceMessageEventId.value = matrix.audioPlayer = null;
      // `_onPlayerChange`/`_onAudioStateChanged` are now torn down
      // unconditionally above, so nothing more is needed here.
    }
  }

  void _onButtonTap() async {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      ScaffoldMessenger.of(matrix.context).clearMaterialBanners();
    });
    final currentPlayer =
        // #Pangea
        // matrix.voiceMessageEventId.value != widget.event.eventId
        matrix.voiceMessageEventId.value != widget.eventId
        // Pangea#
        ? null
        : matrix.audioPlayer;
    if (currentPlayer != null) {
      // #Pangea
      currentPlayer.setSpeed(playbackSpeed);
      _onAudioStateChanged?.cancel();
      _onAudioStateChanged = matrix.audioPlayer!.playerStateStream.listen((
        state,
      ) {
        if (state.processingState == ProcessingState.completed) {
          matrix.audioPlayer!.stop();
          matrix.audioPlayer!.seek(Duration.zero);
        }
      });
      // Pangea#
      // #Pangea
      // Resuming/pausing the player this widget already owns. Attach before the
      // transition so the state stream reports it. Synchronous and no-op unless
      // a category was supplied.
      _watchListening(currentPlayer);
      // Pangea#
      if (currentPlayer.isAtEndPosition) {
        currentPlayer.seek(Duration.zero);
      } else if (currentPlayer.playing) {
        currentPlayer.pause();
      } else {
        currentPlayer.play();
      }
      return;
    }

    // #Pangea
    // matrix.voiceMessageEventId.value = widget.event.eventId;
    matrix.voiceMessageEventId.value = widget.eventId;
    // Pangea#
    matrix.audioPlayer
      ?..stop()
      ..dispose();
    // #Pangea
    // File? file;
    // Pangea#
    MatrixFile? matrixFile;

    setState(() => status = AudioPlayerStatus.downloading);
    try {
      // #Pangea
      // final fileSize = widget.event.content
      final fileSize = widget.event?.content
          // Pangea#
          .tryGetMap<String, dynamic>('info')
          ?.tryGet<int>('size');
      // #Pangea
      // matrixFile = await widget.event.downloadAndDecryptAttachment(
      matrixFile = await widget.event?.downloadAndDecryptAttachment(
        // Pangea#
        onDownloadProgress: fileSize != null && fileSize > 0
            ? (progress) {
                if (!mounted) return;
                final progressPercentage = progress / fileSize;
                setState(() {
                  _downloadProgress = progressPercentage < 1
                      ? progressPercentage
                      : null;
                });
              }
            : null,
      );

      // #Pangea
      // final attachmentUrl = widget.event.attachmentOrThumbnailMxcUrl();

      // if (!kIsWeb && attachmentUrl != null) {
      //   final tempDir = await getTemporaryDirectory();
      //   final fileName = Uri.encodeComponent(attachmentUrl.pathSegments.last);
      //   file = File('${tempDir.path}/${fileName}_${matrixFile.name}');

      //   await file.writeAsBytes(matrixFile.bytes);

      //   if (Platform.isIOS &&
      //       matrixFile.mimeType.toLowerCase() == 'audio/ogg') {
      //     Logs().v('Convert ogg audio file for iOS...');
      //     final convertedFile = File('${file.path}.caf');
      //     if (await convertedFile.exists() == false) {
      //       OpusCaf().convertOpusToCaf(file.path, convertedFile.path);
      //     }
      //     file = convertedFile;
      //   }
      // }
      // Pangea#
      if (!mounted) return;
      setState(() {
        status = AudioPlayerStatus.downloaded;
      });
    } catch (e, s) {
      Logs().v('Could not download audio file', e, s);
      if (!mounted) rethrow;
      // #Pangea
      ScaffoldMessenger.of(context).showSnackBarAnnounced(
        SnackBar(content: Text(e.toLocalizedString(context))),
        assertive: true,
      );
      // Pangea#
      rethrow;
    }
    if (!context.mounted) return;
    // #Pangea
    // if (matrix.voiceMessageEventId.value != widget.event.eventId) return;
    if (matrix.voiceMessageEventId.value != widget.eventId) return;
    matrix.audioPlayer?.dispose();
    // Pangea#

    final audioPlayer = matrix.audioPlayer = AudioPlayer();

    // #Pangea
    // The player this widget will play through now exists; watch it for the
    // listening measurement. Attached BEFORE the source is set so the very first
    // playing transition is seen.
    _watchListening(audioPlayer);
    // Pangea#

    // #Pangea
    // if (file != null) {
    //   audioPlayer.setFilePath(file.path);
    // } else {
    //   await audioPlayer.setAudioSource(
    //     AudioSource.uri(
    //       Uri.dataFromBytes(matrixFile.bytes, mimeType: matrixFile.mimeType),
    //     ),
    //   );
    // }
    // Pangea#
    if (!mounted) return;

    // #Pangea
    // audioPlayer.play().onError(
    //   ErrorReporter(context, 'Unable to play audio message').onErrorCallback,
    // );
    final downloaded = widget.matrixFile ?? matrixFile;
    // A call recording uploaded as Ogg Opus plays as the WAV it decodes to
    // (not every platform's player takes Ogg); any other audio as it is.
    final fileToPlay = downloaded == null
        ? null
        : await callRecordingFileToPlay(widget.event, downloaded);
    if (!mounted) return;
    final matrixFilePlayer = MultiPlatformAudioPlayer(
      audioPlayer: audioPlayer,
      bytes: fileToPlay!.bytes,
      name: fileToPlay.name,
      mimeType: fileToPlay.mimeType,
    );
    // `onError` has to yield the future's own type now that play() reports
    // whether it reached the end; a failure did not reach it.
    matrixFilePlayer.setAudioSourceAndPlay().onError<Object>((e, s) {
      ErrorReporter(
        context,
        'Unable to play audio message',
      ).onErrorCallback(e, s);
      return false;
    });
    // Pangea#
  }

  // #Pangea
  // Future<void> _toggleSpeed() async {
  //   final audioPlayer = matrix.audioPlayer;
  //   if (audioPlayer == null) return;
  //   switch (audioPlayer.speed) {
  //     case 1.0:
  //       await audioPlayer.setSpeed(1.25);
  //       break;
  //     case 1.25:
  //       await audioPlayer.setSpeed(1.5);
  //       break;
  //     case 1.5:
  //       await audioPlayer.setSpeed(2.0);
  //       break;
  //     case 2.0:
  //       await audioPlayer.setSpeed(0.5);
  //       break;
  //     case 0.5:
  //     default:
  //       await audioPlayer.setSpeed(1.0);
  //       break;
  //   }
  //   setState(() {});
  // }

  void _toggleSpeed() async {
    final audioPlayer = matrix.audioPlayer;
    if (widget.playbackSpeedController == null) {
      switch (playbackSpeed) {
        case 1.0:
          setState(() => playbackSpeed = 0.75);
          break;
        case 0.75:
          setState(() => playbackSpeed = 0.5);
          break;
        case 0.5:
          setState(() => playbackSpeed = 1.25);
          break;
        case 1.25:
          setState(() => playbackSpeed = 1.5);
          break;
        default:
          setState(() => playbackSpeed = 1.0);
          break;
      }
    } else {
      widget.playbackSpeedController!.toggleSpeed();
    }
    if (audioPlayer == null) return;
    await audioPlayer.setSpeed(
      widget.playbackSpeedController?.playbackSpeed.value ?? playbackSpeed,
    );
    setState(() {});
  }
  // Pangea#

  List<int>? _getWaveform() {
    // #Pangea
    final eventWaveForm =
        widget.matrixFile?.waveform ??
        widget.event?.content
            .tryGetMap<String, dynamic>('org.matrix.msc1767.audio')
            ?.tryGetList<int>('waveform');
    // final eventWaveForm = widget.event.content
    //     .tryGetMap<String, dynamic>('org.matrix.msc1767.audio')
    //     ?.tryGetList<int>('waveform');
    // Pangea#
    if (eventWaveForm == null || eventWaveForm.isEmpty) {
      return null;
    }
    while (eventWaveForm.length < AudioPlayerWidget.wavesCount) {
      for (var i = 0; i < eventWaveForm.length; i = i + 2) {
        eventWaveForm.insert(i, eventWaveForm[i]);
      }
    }
    var i = 0;
    final step = (eventWaveForm.length / AudioPlayerWidget.wavesCount).round();
    while (eventWaveForm.length > AudioPlayerWidget.wavesCount) {
      eventWaveForm.removeAt(i);
      i = (i + step) % AudioPlayerWidget.wavesCount;
    }
    return eventWaveForm.map((i) => i > 1024 ? 1024 : i).toList();
  }

  // #Pangea
  void _onPlayerChange() {
    if (matrix.audioPlayer == null) return;
    _onAudioStateChanged?.cancel();
    _onAudioStateChanged = matrix.audioPlayer?.playerStateStream.listen((
      state,
    ) {
      if (state.processingState == ProcessingState.completed) {
        matrix.audioPlayer?.stop();
        matrix.audioPlayer?.seek(Duration.zero);
      }
    });
  }

  /// Watches the shared player for THIS widget's playback. Called from
  /// [_onButtonTap] — where this instance actually starts a playback — rather
  /// than from the notifier listener, because the fresh [AudioPlayer] does not
  /// exist yet at the moment the notifier fires.
  void _watchListening(AudioPlayer? player) {
    if (_listeningTracker == null || player == null) return;
    _listeningSub?.cancel();
    _listeningSub = player.playerStateStream.listen((state) {
      final completed = state.processingState == ProcessingState.completed;
      _listeningTracker?.update(
        playing: state.playing,
        completed: completed,
        currentOwnerId: matrix.voiceMessageEventId.value,
      );
      _recordExposure(state.playing, completed);
    });
  }

  /// Closes an open measurement when the shared player moves to another widget
  /// or another surface. Whatever was heard up to that point is real and is
  /// emitted; what follows belongs to whoever took the player.
  void _onListeningOwnershipChange() {
    final tracker = _listeningTracker;
    if (tracker == null) return;
    if (matrix.voiceMessageEventId.value == widget.eventId) return;
    _listeningSub?.cancel();
    _listeningSub = null;
    tracker.close();
  }

  void _onUpdatePlaybackSpeed() {
    if (widget.playbackSpeedController == null) return;
    setState(
      () => playbackSpeed = widget.playbackSpeedController!.playbackSpeed.value,
    );
    if (matrix.audioPlayer != null) {
      matrix.audioPlayer!.setSpeed(playbackSpeed);
    }
  }
  // Pangea#

  @override
  void initState() {
    super.initState();
    matrix = Matrix.of(context);
    // #Pangea
    WidgetsBinding.instance.addPostFrameCallback((_) => _onPlayerChange());
    matrix.voiceMessageEventId.addListener(_onPlayerChange);
    final listeningCategory = widget.listeningCategory;
    if (listeningCategory != null) {
      _listeningTracker = DosageSharedPlayerTracker(
        category: listeningCategory,
        // A practice item with no room passes an empty one: to a listening
        // signal that is a surface with no room, which is a null.
        roomId: widget.roomId.isEmpty ? null : widget.roomId,
        ownerId: widget.eventId,
        // Read live at emit time, not captured here: an account switch or a
        // token refresh mid-playback must not post under a stale identity.
        userId: () => matrix.client.userID,
        accessToken: () => matrix.client.accessToken,
      );
      matrix.voiceMessageEventId.addListener(_onListeningOwnershipChange);
    }
    if (widget.playbackSpeedController != null) {
      playbackSpeed = widget.playbackSpeedController!.playbackSpeed.value;
      widget.playbackSpeedController!.playbackSpeed.addListener(
        _onUpdatePlaybackSpeed,
      );
    }
    // Pangea#
    _waveform = _getWaveform();

    // #Pangea
    // if (matrix.voiceMessageEventId.value == widget.event.eventId &&
    if (matrix.voiceMessageEventId.value == widget.eventId &&
        // Pangea#
        matrix.audioPlayer != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        ScaffoldMessenger.of(matrix.context).clearMaterialBanners();
      });
    }

    // #Pangea
    // final durationInt = widget.event.content
    //     .tryGetMap<String, dynamic>('info')
    //     ?.tryGet<int>('duration');
    int? durationInt;
    if (widget.matrixFile?.duration != null) {
      durationInt = widget.matrixFile!.duration;
    } else {
      durationInt = widget.event?.content
          .tryGetMap<String, dynamic>('info')
          ?.tryGet<int>('duration');
    }
    // Pangea#
    if (durationInt != null) {
      final duration = Duration(milliseconds: durationInt);
      _durationString = duration.minuteSecondString;
    }

    // A message that failed to send may have no recording to download.
    if (widget.autoplay && widget.event?.status.isError != true) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _onButtonTap());
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final waveform = _waveform;

    return ValueListenableBuilder(
      valueListenable: matrix.voiceMessageEventId,
      builder: (context, eventId, _) {
        // #Pangea
        // final audioPlayer = eventId != widget.event.eventId
        //     ? null
        //     : matrix.audioPlayer;
        final audioPlayer = eventId != widget.eventId
            ? null
            : matrix.audioPlayer;
        // Pangea#

        // #Pangea
        // final fileDescription = widget.event.fileDescription;
        final fileDescription = widget.event?.fileDescription;
        // Pangea#

        // #Pangea
        // return StreamBuilder<Object>(
        return AbsorbPointer(
          absorbing: widget.event != null && !widget.event!.status.isSent,
          child: StreamBuilder<Object>(
            // Pangea#
            stream: audioPlayer == null
                ? null
                : StreamGroup.merge([
                    audioPlayer.positionStream.asBroadcastStream(),
                    audioPlayer.playerStateStream.asBroadcastStream(),
                  ]),
            builder: (context, _) {
              final maxPosition =
                  audioPlayer?.duration?.inMilliseconds.toDouble() ?? 1.0;
              var currentPosition =
                  audioPlayer?.position.inMilliseconds.toDouble() ?? 0.0;
              if (currentPosition > maxPosition) currentPosition = maxPosition;

              final wavePosition =
                  (currentPosition / maxPosition) *
                  AudioPlayerWidget.wavesCount;

              // #Pangea
              // final statusText = audioPlayer == null
              //     ? _durationString ?? '00:00'
              //     : audioPlayer.position.minuteSecondString;
              final length =
                  _durationString ?? audioPlayer?.duration?.minuteSecondString;
              final statusText = audioPlayer == null || widget.alwaysShowLength
                  ? length ?? '00:00'
                  : audioPlayer.position.minuteSecondString;
              // Pangea#
              return Padding(
                padding: const EdgeInsets.all(12.0),
                child: Column(
                  mainAxisSize: .min,
                  crossAxisAlignment: .start,
                  children: [
                    ConstrainedBox(
                      constraints: const BoxConstraints(
                        maxWidth: FluffyThemes.columnWidth,
                      ),
                      child: Row(
                        mainAxisSize: .min,
                        children: <Widget>[
                          SizedBox(
                            width: buttonSize,
                            height: buttonSize,
                            child: status == AudioPlayerStatus.downloading
                                ? CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: widget.color,
                                    value: _downloadProgress,
                                  )
                                // #Pangea
                                : Semantics(
                                    container: true,
                                    button: true,
                                    enabled: widget.enableClicks,
                                    label:
                                        audioPlayer?.playing == true &&
                                            audioPlayer?.isAtEndPosition ==
                                                false
                                        ? L10n.of(context).pause
                                        : L10n.of(context).playAudio,
                                    child: InkWell(
                                      borderRadius: BorderRadius.circular(64),
                                      // onLongPress: () =>
                                      //     widget.event.saveFile(context),
                                      // onTap: _onButtonTap,
                                      onLongPress: widget.enableClicks
                                          ? () =>
                                                widget.event?.saveFile(context)
                                          : null,
                                      onTap: widget.enableClicks
                                          ? _onButtonTap
                                          : null,
                                      child: Material(
                                        color: widget.color.withAlpha(64),
                                        borderRadius: BorderRadius.circular(64),
                                        child: Icon(
                                          audioPlayer?.playing == true &&
                                                  audioPlayer
                                                          ?.isAtEndPosition ==
                                                      false
                                              ? Icons.pause_outlined
                                              : Icons.play_arrow_outlined,
                                          color: widget.color,
                                        ),
                                      ),
                                    ),
                                  ),
                            // Pangea#
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Stack(
                              children: [
                                if (waveform != null)
                                  Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 16.0,
                                    ),
                                    child: Row(
                                      children: [
                                        for (
                                          var i = 0;
                                          i < AudioPlayerWidget.wavesCount;
                                          i++
                                        )
                                          Expanded(
                                            child: Container(
                                              height: 32,
                                              alignment: Alignment.center,
                                              child: Container(
                                                margin:
                                                    const EdgeInsets.symmetric(
                                                      horizontal: 1,
                                                    ),
                                                decoration: BoxDecoration(
                                                  color: i < wavePosition
                                                      ? widget.color
                                                      : widget.color.withAlpha(
                                                          128,
                                                        ),
                                                  borderRadius:
                                                      BorderRadius.circular(64),
                                                ),
                                                height:
                                                    32 * (waveform[i] / 1024),
                                              ),
                                            ),
                                          ),
                                      ],
                                    ),
                                  ),
                                SizedBox(
                                  height: 32,
                                  // #Pangea
                                  child: SliderTheme(
                                    data: SliderTheme.of(context).copyWith(
                                      thumbColor:
                                          widget.senderId ==
                                              Matrix.of(context).client.userID
                                          ? widget.color
                                          : theme.colorScheme.onSurface,
                                      disabledThumbColor:
                                          widget.senderId ==
                                              Matrix.of(context).client.userID
                                          ? widget.color
                                          : theme.colorScheme.onSurface,
                                      activeTrackColor: waveform == null
                                          ? widget.color
                                          : Colors.transparent,
                                      inactiveTrackColor: waveform == null
                                          ? widget.color.withAlpha(128)
                                          : Colors.transparent,
                                    ),
                                    // Pangea#
                                    // A Slider keeps an OverlayPortal for its
                                    // value indicator shown at all times, and
                                    // the portal puts an empty semantics node
                                    // the size of the nearest Overlay there.
                                    // That was the chat panel's: on web the
                                    // node covered the whole chat and took
                                    // every mouse click, so a click on the
                                    // focused message box moved browser focus
                                    // off it and typing was lost (#10411).
                                    // An Overlay of the slider's own size
                                    // keeps the node on the slider. Unclipped,
                                    // because the thumb's hover and focus halo
                                    // is taller than the slider's box.
                                    child: Overlay.wrap(
                                      clipBehavior: Clip.none,
                                      child: Slider(
                                        // #Pangea
                                        // thumbColor:
                                        //     widget.event.senderId ==
                                        //         widget.event.room.client.userID
                                        //     ? theme.colorScheme.onPrimary
                                        //     : theme.colorScheme.primary,
                                        // activeColor: waveform == null
                                        //     ? widget.color
                                        //     : Colors.transparent,
                                        // inactiveColor: waveform == null
                                        //     ? widget.color.withAlpha(128)
                                        //     : Colors.transparent,
                                        // Pangea#
                                        max: maxPosition,
                                        value: currentPosition,
                                        // #Pangea
                                        onChanged: !widget.enableClicks
                                            ? null
                                            : (position) {
                                                if (audioPlayer == null) {
                                                  _onButtonTap();
                                                  return;
                                                }
                                                _scrubbed = true;
                                                audioPlayer.seek(
                                                  Duration(
                                                    milliseconds: position
                                                        .round(),
                                                  ),
                                                );
                                              },
                                        // onChanged: (position) => audioPlayer == null
                                        //     ? _onButtonTap()
                                        //     : audioPlayer.seek(
                                        //         Duration(
                                        //           milliseconds: position.round(),
                                        //         ),
                                        //       ),
                                        // Pangea#
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          // #Pangea
                          // SizedBox(
                          //   width: 36,
                          //   child: Text(
                          //     statusText,
                          //     style: TextStyle(
                          //       color: widget.color,
                          //       fontSize: 12,
                          //     ),
                          //   ),
                          // ),
                          Text(
                            statusText,
                            style: TextStyle(color: widget.color, fontSize: 12),
                          ),
                          // Pangea#
                          const SizedBox(width: 8),
                          // #Pangea
                          Material(
                            color: widget.color.withAlpha(64),
                            borderRadius: BorderRadius.circular(
                              AppConfig.borderRadius,
                            ),
                            child: InkWell(
                              borderRadius: BorderRadius.circular(
                                AppConfig.borderRadius,
                              ),
                              onTap: !widget.enableClicks ? null : _toggleSpeed,
                              child: SizedBox(
                                width: 32,
                                height: 20,
                                child: Center(
                                  child: Text(
                                    '${audioPlayer?.speed.toString() ?? playbackSpeed}x',
                                    style: TextStyle(
                                      color: widget.color,
                                      fontSize: 9,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                          // AnimatedCrossFade(
                          //   firstChild: Padding(
                          //     padding: const EdgeInsets.only(right: 8.0),
                          //     child: Icon(
                          //       Icons.mic_none_outlined,
                          //       color: widget.color,
                          //     ),
                          //   ),
                          //   secondChild: Material(
                          //     color: widget.color.withAlpha(64),
                          //     borderRadius: BorderRadius.circular(
                          //       AppConfig.borderRadius,
                          //     ),
                          //     child: InkWell(
                          //       borderRadius: BorderRadius.circular(
                          //         AppConfig.borderRadius,
                          //       ),
                          //       onTap: _toggleSpeed,
                          //       child: SizedBox(
                          //         width: 32,
                          //         height: 20,
                          //         child: Center(
                          //           child: Text(
                          //             '${audioPlayer?.speed.toString()}x',
                          //             style: TextStyle(
                          //               color: widget.color,
                          //               fontSize: 9,
                          //             ),
                          //           ),
                          //         ),
                          //       ),
                          //     ),
                          //   ),
                          //   alignment: Alignment.center,
                          //   crossFadeState: audioPlayer == null
                          //       ? CrossFadeState.showFirst
                          //       : CrossFadeState.showSecond,
                          //   duration: FluffyThemes.animationDuration,
                          // ),
                          // Pangea#
                        ],
                      ),
                    ),
                    if (fileDescription != null) ...[
                      const SizedBox(height: 8),
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 8,
                        ),
                        child: Linkify(
                          text: fileDescription,
                          textScaleFactor: MediaQuery.textScalerOf(
                            context,
                          ).scale(1),
                          style: TextStyle(
                            color: widget.color,
                            fontSize: widget.fontSize,
                          ),
                          options: const LinkifyOptions(humanize: false),
                          linkStyle: TextStyle(
                            color: widget.linkColor,
                            fontSize: widget.fontSize,
                            decoration: TextDecoration.underline,
                            decorationColor: widget.linkColor,
                          ),
                          onOpen: (url) =>
                              UrlLauncher(context, url.url).launchUrl(),
                        ),
                      ),
                    ],
                  ],
                ),
              );
            },
          ),
        );
      },
    );
  }
}

extension on AudioPlayer {
  bool get isAtEndPosition {
    final duration = this.duration;
    if (duration == null) return true;
    return position >= duration;
  }
}

extension on Duration {
  String get minuteSecondString =>
      '${inMinutes.toString().padLeft(2, '0')}:${(inSeconds % 60).toString().padLeft(2, '0')}';
}
