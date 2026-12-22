import 'dart:convert';

import 'package:async/async.dart' show Result;
import 'package:matrix/matrix.dart' hide Result;

import 'package:fluffychat/features/activity_sessions/activity_room_extension.dart';
import 'package:fluffychat/features/activity_sessions/activity_summary_analytics_model.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/routes/chat/choreographer/activity_orchestrator/orchestrator_room_extension.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';
import 'package:fluffychat/routes/chat/events/event_wrappers/pangea_message_event.dart';

/// One player's session XP as their app last sent it
/// ([PangeaEventTypes.sessionXp]).
class SentSessionXp {
  static const String xpKey = 'xp';

  final int xp;
  final DateTime sentAt;

  const SentSessionXp({required this.xp, required this.sentAt});

  /// [event]'s XP, or null when it is not a well-formed session XP event.
  static SentSessionXp? fromEvent(MatrixEvent event) {
    final xp = event.content[xpKey];
    if (event.type != PangeaEventTypes.sessionXp || xp is! int || xp < 0) {
      return null;
    }
    return SentSessionXp(xp: xp, sentAt: event.originServerTs);
  }
}

/// Sends and reads the session XP events behind the session board (#9930).
extension SessionXpRoomExtension on Room {
  /// Events asked for per page when reading back, and the most pages read:
  /// each player's newest is in the first page unless the others have sent
  /// that many since. A player still unfound after that shows no figure
  /// until their app sends again.
  static const int _pageSize = 100;
  static const int _maxPages = 5;

  /// The most pages of messages read for filling learners in: far more than
  /// a session holds, so reaching it is reported.
  static const int _maxMessagePages = 10;

  /// Sends the viewer's own session XP to this room. A rate-limited send is
  /// expected and not reported; the caller tries again after the wait.
  Future<Result<void>> sendSessionXp(int xp) async {
    try {
      await client.sendMessage(
        id,
        PangeaEventTypes.sessionXp,
        client.generateUniqueTransactionId(),
        {SentSessionXp.xpKey: xp},
      );
      return Result.value(null);
    } on MatrixException catch (e, s) {
      if (e.error != MatrixError.M_LIMIT_EXCEEDED) {
        ErrorHandler.logError(e: e, s: s, data: {'roomID': id, 'xp': xp});
      }
      return Result.error(e, s);
    } catch (e, s) {
      ErrorHandler.logError(e: e, s: s, data: {'roomID': id, 'xp': xp});
      return Result.error(e, s);
    }
  }

  /// The newest session XP each of [players] sent to this room, read back
  /// from the server, so it holds however long ago they sent it. A player
  /// with none sent is left out.
  Future<Result<Map<String, SentSessionXp>>> newestSessionXp(
    Set<String> players,
  ) async {
    final found = <String, SentSessionXp>{};
    if (players.isEmpty) return Result.value(found);
    final filter = jsonEncode({
      'types': [PangeaEventTypes.sessionXp],
      'senders': players.toList(),
    });
    String? from;
    try {
      for (var page = 0; page < _maxPages; page++) {
        final response = await client.getRoomEvents(
          id,
          Direction.b,
          from: from,
          limit: _pageSize,
          filter: filter,
        );
        // Newest first, so a player's first well-formed event is their newest.
        for (final event in response.chunk) {
          final sender = event.senderId;
          if (found.containsKey(sender) || !players.contains(sender)) continue;
          final sent = SentSessionXp.fromEvent(event);
          if (sent == null) {
            reportMalformedSessionXp(event);
            continue;
          }
          found[sender] = sent;
        }
        from = response.end;
        if (from == null ||
            response.chunk.isEmpty ||
            found.length == players.length) {
          break;
        }
      }
      return Result.value(found);
    } catch (e, s) {
      ErrorHandler.logError(
        e: e,
        s: s,
        data: {'roomID': id, 'players': players.length},
      );
      return Result.error(e, s);
    }
  }

  /// Each message's XP once its words are known, by event id, kept for the
  /// app's life: a message's words do not change once known, so reopening a
  /// session counts only what is new.
  static final Map<String, int> _messageXp = {};

  /// XP for the goals the orchestrator awarded [userId] here.
  int goalXpOf(String userId) => goalXp * completedGoalsOf(userId).length;

  /// [message]'s XP, counted as the activity summary counts a learner's
  /// messages, which is how their app credited them when they sent it. Null
  /// while its words are not known: they can arrive after the message, and a
  /// voice message's transcript is its own event, which [timeline] holds only
  /// for the part of the chat it has loaded. Read through [timeline] too, an
  /// edit counts once the chat has loaded it, like the summary's count.
  int? messageXp(Event message, Timeline timeline) {
    final cached = _messageXp[message.eventId];
    if (cached != null) return cached;
    final pangeaMessage = PangeaMessageEvent(
      event: message,
      timeline: timeline,
      ownMessage: message.senderId == client.userID,
    );
    if (pangeaMessage.originalSent?.tokens?.isNotEmpty != true) return null;
    final xp =
        (ActivitySummaryAnalyticsModel()..addMessageConstructs(pangeaMessage))
            .xpForUser(message.senderId);
    return _messageXp[message.eventId] = xp;
  }

  /// Every message [senders] wrote here, from the server, so a session's
  /// whole history counts however much of it the chat has loaded. Edit
  /// events are left out, as they are not messages of their own.
  Future<Result<List<Event>>> sessionMessagesOf(Set<String> senders) async {
    if (senders.isEmpty) return Result.value(const []);
    final filter = jsonEncode({
      'types': [EventTypes.Message],
      'senders': senders.toList(),
    });
    final messages = <Event>[];
    String? from;
    try {
      for (var page = 0; ; page++) {
        if (page == _maxMessagePages) {
          ErrorHandler.logErrorOnce(
            key: 'session_xp_messages_capped:$id',
            e: 'Session board stopped reading messages at its page cap',
            data: {'roomID': id, 'pages': page},
          );
          break;
        }
        final response = await client.getRoomEvents(
          id,
          Direction.b,
          from: from,
          limit: _pageSize,
          filter: filter,
        );
        for (final event in response.chunk) {
          final message = Event.fromMatrixEvent(event, this);
          if (message.relationshipType == RelationshipTypes.edit) continue;
          messages.add(message);
        }
        if (response.end == null ||
            response.end == from ||
            response.chunk.isEmpty) {
          break;
        }
        from = response.end;
      }
      return Result.value(messages);
    } catch (e, s) {
      ErrorHandler.logError(
        e: e,
        s: s,
        data: {'roomID': id, 'senders': senders.length},
      );
      return Result.error(e, s);
    }
  }

  /// A session XP event no app writes: another app's bug, reported once per
  /// room and left off the board. A redacted one has lost its content and is
  /// no bug, so it is skipped quietly.
  void reportMalformedSessionXp(MatrixEvent event) {
    if (event.unsigned?['redacted_because'] != null) return;
    ErrorHandler.logErrorOnce(
      key: 'session_xp_malformed:$id',
      e: 'Malformed session XP event',
      data: {'roomID': id, 'eventID': event.eventId, 'content': event.content},
    );
  }
}
