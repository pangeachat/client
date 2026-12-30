// LiveKit marks its CallKit coordination (the external call system mode and
// the engine gate) experimental in livekit_client 2.11. It is LiveKit's
// documented way to keep its audio engine off a session CallKit owns.
// ignore_for_file: experimental_member_use

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:livekit_client/livekit_client.dart';
import 'package:permission_handler/permission_handler.dart';

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:fluffychat/utils/push_helper.dart';

/// A ring the iOS call screen is showing, as the push described it.
class CallScreenRing {
  /// The call screen's own id for it.
  final String uuid;
  final String roomId;
  final String eventId;

  /// The account's client name, as its VoIP pusher tagged the push. Every
  /// account on the phone shares one VoIP token, so this is what says which
  /// account the call is for. Empty when the push carried none.
  final String account;

  const CallScreenRing({
    required this.uuid,
    required this.roomId,
    required this.eventId,
    required this.account,
  });

  factory CallScreenRing.fromMap(Map<Object?, Object?> map) => CallScreenRing(
    uuid: map['uuid'] as String? ?? '',
    roomId: map['roomId'] as String? ?? '',
    eventId: map['eventId'] as String? ?? '',
    account: map['account'] as String? ?? '',
  );
}

/// Why the app ended a call on the call screen. Shown by the system, which
/// words each one itself.
enum CallScreenEndReason {
  remoteEnded,
  unanswered,
  answeredElsewhere,
  declinedElsewhere,
  failed,
}

/// The learner ended a call on the call screen.
class CallScreenEnd {
  final CallScreenRing ring;

  /// Whether they had answered it: hanging up a call, rather than declining a
  /// ring.
  final bool answered;

  const CallScreenEnd(this.ring, {required this.answered});
}

/// The iOS call screen (CallKit), woken by a VoIP push (PushKit). iOS only.
///
/// The native side puts a ring on the call screen from the push alone, before
/// any Dart has run -- Apple requires it -- and hands it here. Everything after
/// that is the app's: whether the ring still rings, answering, declining, and
/// ending the call screen once the ring or the call it became is over. Design:
/// voice-video-calls.instructions.md, "Ringing when the app is closed".
class IosCallScreen {
  IosCallScreen._();

  /// For tests, which stand in for the call screen with a subclass and feed
  /// it events through [receive].
  @visibleForTesting
  IosCallScreen.forTesting();

  static final instance = IosCallScreen._();

  static const _channel = MethodChannel('chat.pangea/call_screen');

  /// Marks the notification [tellMicrophoneOff] shows: tapping it gets the
  /// microphone turned on rather than opening a chat.
  static const microphoneTap = 'pangea_microphone_settings';

  final _rings = StreamController<CallScreenRing>.broadcast();
  final _answers = StreamController<CallScreenRing>.broadcast();
  final _answersWithoutMicrophone =
      StreamController<CallScreenRing>.broadcast();
  final _ends = StreamController<CallScreenEnd>.broadcast();
  final _mutes = StreamController<bool>.broadcast();

  /// This phone's VoIP push token, base64, once PushKit has issued it.
  final voipToken = ValueNotifier<String?>(null);

  Future<void>? _listening;

  /// Rings the call screen put up, including any from before [listen].
  Stream<CallScreenRing> get rings => _rings.stream;

  /// Rings the learner answered on the call screen.
  Stream<CallScreenRing> get answers => _answers.stream;

  /// Rings the learner answered on the call screen that it refused, because
  /// iOS had never asked for the microphone and could not ask with the app
  /// out of sight. The call screen has ended them, and they never reach
  /// [answers].
  Stream<CallScreenRing> get answersWithoutMicrophone =>
      _answersWithoutMicrophone.stream;

  /// Calls the learner ended on the call screen.
  Stream<CallScreenEnd> get ends => _ends.stream;

  /// The learner muted (true) or unmuted the call from the call screen.
  Stream<bool> get mutes => _mutes.stream;

  /// Starts receiving the call screen's events, including those from before
  /// this was called: the app is usually launched BY the push.
  Future<void> listen() => _listening ??= _listen();

  Future<void> _listen() async {
    if (!PlatformInfos.isIOS) return;
    _channel.setMethodCallHandler(_onCall);
    voipToken.value = await _channel.invokeMethod<String>('listen');
  }

  /// An event from the call screen, as the platform delivers it.
  @visibleForTesting
  Future<void> receive(MethodCall call) => _onCall(call);

  Future<void> _onCall(MethodCall call) async {
    final args = call.arguments is Map
        ? call.arguments as Map<Object?, Object?>
        : const <Object?, Object?>{};
    switch (call.method) {
      case 'token':
        voipToken.value = args['token'] as String?;
      case 'incoming':
        _rings.add(CallScreenRing.fromMap(args));
      case 'answer':
        _answers.add(CallScreenRing.fromMap(args));
      case 'answerWithoutMicrophone':
        _answersWithoutMicrophone.add(CallScreenRing.fromMap(args));
      case 'end':
        _ends.add(
          CallScreenEnd(
            CallScreenRing.fromMap(args),
            answered: args['answered'] == true,
          ),
        );
      case 'mute':
        _mutes.add(args['muted'] == true);
    }
  }

  /// Takes a call off the call screen: its ring is over, or the call it
  /// became has ended.
  Future<void> end(String uuid, CallScreenEndReason reason) =>
      _channel.invokeMethod<void>('end', {'uuid': uuid, 'reason': reason.name});

  /// Corrects the call screen once the app has read the ring: the push does
  /// not say whether the call is video.
  Future<void> setVideo(String uuid, bool video) =>
      _channel.invokeMethod<void>('update', {'uuid': uuid, 'video': video});

  /// Leaves the audio session to the call screen, for a call answered there.
  /// iOS turns it on for the call and off when the call ends, and LiveKit
  /// must touch it at neither moment: the native side runs the audio engine
  /// only while iOS has the session on.
  Future<void> takeAudioSession() =>
      AudioManager.instance.setAudioSessionManagementMode(
        AudioSessionManagementMode.externalCallSystem,
      );

  /// Whether iOS lets the app use the microphone.
  Future<bool> microphoneAllowed() async =>
      (await Permission.microphone.status).isGranted;

  /// Tells the learner that a call they answered on the call screen did not
  /// connect because the microphone is off, or because iOS had never asked
  /// for it (see [answersWithoutMicrophone]). Tapping the notification gets
  /// it turned on (see [turnOnMicrophone]).
  Future<void> tellMicrophoneOff(
    L10n l10n, {
    required String account,
    required String roomId,
    required String eventId,
  }) async {
    // On iOS "denied" is the status before iOS has ever asked.
    final neverAsked = (await Permission.microphone.status).isDenied;
    await FlutterLocalNotificationsPlugin().show(
      eventId.hashCode,
      l10n.callMicrophoneOffTitle,
      neverAsked
          ? l10n.callMicrophoneAskMessage
          : l10n.callMicrophoneOffMessage,
      const NotificationDetails(iOS: DarwinNotificationDetails()),
      payload: FluffyChatPushPayload(
        account,
        roomId,
        eventId,
        additionalData: {microphoneTap: 'true'},
      ).toString(),
    );
  }

  /// Gets the microphone turned on from the [tellMicrophoneOff] notification:
  /// iOS's own prompt if it has never asked, otherwise Pangea Chat's page in
  /// Settings, the only place iOS lets the learner change their answer.
  /// Decided at the tap, since the learner may have answered in between: if
  /// they have allowed it, the tap only opens the app.
  static Future<void> turnOnMicrophone() async {
    final status = await Permission.microphone.status;
    if (status.isGranted) return;
    // On iOS "denied" is the status before iOS has ever asked.
    if (status.isDenied) {
      await Permission.microphone.request();
    } else {
      await openAppSettings();
    }
  }

  /// Gives the audio session back to the app, for calls made inside it, once
  /// the call answered on the call screen has released its media, or when the
  /// answer started no call. The call screen is told first, so iOS turning the
  /// session off afterwards does not gate the engine off again.
  Future<void> returnAudioSession() async {
    await _channel.invokeMethod<void>('audioReturned');
    await AudioManager.instance.setAudioSessionManagementMode(
      AudioSessionManagementMode.automatic,
    );
    await AudioManager.instance.setEngineAvailability(
      AudioEngineAvailability.defaultAvailability,
    );
  }
}
