import 'package:matrix/matrix.dart';
import 'package:sentry_flutter/sentry_flutter.dart' show SentryLevel;

import 'package:fluffychat/features/bot/bot_mode.dart';
import 'package:fluffychat/features/bot/bot_options_model.dart';
import 'package:fluffychat/features/bot/utils/bot_name.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/pangea/common/utils/self_describing_error.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';

extension BotRoomExtension on Room {
  bool get isBotDM {
    if (isDirectChat && directChatMatrixID == BotName.byEnvironment) {
      return true;
    }
    if (botOptions?.mode == BotMode.directChat) {
      return true;
    }
    return false;
  }

  BotOptionsModel? get botOptions {
    if (isSpace) return null;
    final stateEvent = getState(PangeaEventTypes.botOptions);
    if (stateEvent == null) return null;
    return BotOptionsModel.fromJson(stateEvent.content);
  }

  Future<bool> get botIsInRoom async {
    final List<User> participants = await requestParticipants();
    return participants.any((User user) => user.id == BotName.byEnvironment);
  }

  Future<void> setBotOptions(BotOptionsModel options) async {
    // The profile-update fan-out can outlive the session that started it:
    // sign out mid-way and the permission read (`client.userID!`) and the
    // state write (`bearerToken!`) both throw, once per retry (CLIENT-EQ6,
    // #9104). A signed-out account has no chats to keep current — skip.
    if (!client.isLogged()) return;
    if (!canChangeStateEvent(PangeaEventTypes.botOptions)) {
      Logs().w("User doesn't have permission to set bot options in room $id");
      return;
    }

    // One attempt, then up to three retries with exponential backoff: 5 s,
    // 10 s, then 20 s.
    const maxRetries = 3;
    const maxAttempts = maxRetries + 1;
    Duration retryDelay = const Duration(seconds: 5);

    for (int attempt = 1; attempt <= maxAttempts; attempt++) {
      try {
        if (attempt > 1) {
          await Future.delayed(retryDelay);
          retryDelay *= 2;
          // The delay is where a sign-out lands between attempts.
          if (!client.isLogged()) return;
        }

        await client.setRoomStateWithKey(
          id,
          PangeaEventTypes.botOptions,
          '',
          options.toJson(),
        );

        return;
      } on TypeError catch (e, s) {
        // The SDK checks for 200 before it reads `event_id`, so a TypeError
        // here is a 200 whose body had no event id (CLIENT-F93): the server
        // took the write, and another attempt only repeats the report.
        ErrorHandler.logError(
          e: StateWriteWithoutEventIdException(
            roomId: id,
            type: PangeaEventTypes.botOptions,
            attempt: attempt,
          ),
          s: s,
          data: {'cause': e.runtimeType.toString()},
        );
        return;
      } catch (e, s) {
        ErrorHandler.logError(
          e: e,
          s: s,
          data: {'roomId': id, 'options': options.toJson(), 'attempt': attempt},
        );

        if (attempt == maxAttempts) {
          rethrow;
        }
      }
    }
  }

  Future<void> sendRegenerationRequest(String eventId, {String? reason}) =>
      sendEvent({
        "m.relates_to": {
          "rel_type": PangeaEventTypes.regenerationRequest,
          "event_id": eventId,
        },
        PangeaEventTypes.regenerationRequest: {"reason": reason},
      }, type: PangeaEventTypes.regenerationRequest);

  Future<void> sendNotificationOpenedEvent(
    String eventId, {
    String? checkInType,
  }) => sendEvent({
    'notification_event_id': eventId,
    'check_in_type': checkInType,
    'opened_at_ts': DateTime.now().millisecondsSinceEpoch,
  }, type: PangeaEventTypes.botNotificationOpened);
}

/// A state write the homeserver answered with 200 but no `event_id`, which
/// the SDK cannot read (CLIENT-F93). The write was accepted, so it is not
/// retried. It is an error: a homeserver that took a state event owes its id.
class StateWriteWithoutEventIdException implements SelfDescribingError {
  StateWriteWithoutEventIdException({
    required this.roomId,
    required this.type,
    required this.attempt,
  });

  final String roomId;
  final String type;
  final int attempt;

  @override
  SentryLevel? get reportLevel => SentryLevel.error;

  @override
  Map<String, dynamic> get reportData => {
    'roomId': roomId,
    'type': type,
    'attempt': attempt,
  };

  @override
  String toString() =>
      'StateWriteWithoutEventIdException: 200 without event_id for $type';
}
