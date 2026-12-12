import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:matrix/matrix.dart';

import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/features/moderation/moderation_refusal.dart';
import 'package:fluffychat/features/protected_courses/protected_course_status_store.dart';
import 'package:fluffychat/features/protected_courses/protected_courses_extension.dart';
import 'package:fluffychat/features/protected_courses/protected_refusal.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/pangea/extensions/pangea_room_extension.dart';
import 'package:fluffychat/routes/chat/send_refused_dialog.dart';
import 'package:fluffychat/utils/localized_exception_extension.dart';

/// The message box of a suspended account in a chat it may still write in
/// ([ProtectedRoomControls.suspendedMessageAllowed]): the one paused line,
/// then plain text only, sent through `course_management/suspended_message`.
/// No attachments, voice, stickers or AI tools: the server takes plain text
/// alone, and the AI tools are paused.
class SuspendedMessageComposer extends StatefulWidget {
  final Room room;
  final double padding;

  const SuspendedMessageComposer({
    super.key,
    required this.room,
    required this.padding,
  });

  /// The route's limit on `body` (suspended_message.py `MAX_BODY_CHARS`).
  static const int maxChars = 4000;

  @override
  State<SuspendedMessageComposer> createState() =>
      _SuspendedMessageComposerState();
}

class _SuspendedMessageComposerState extends State<SuspendedMessageComposer> {
  final TextEditingController _text = TextEditingController();

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Room get _room => widget.room;

  Future<void> _send() async {
    final message = _text.text;
    if (message.trim().isEmpty) return;
    // Cleared before any await, so a second tap has nothing to send twice.
    _text.clear();
    // The local echo's id is the route's txn_id: the event syncs back with
    // it as its transaction id, which replaces the echo.
    final String txnId;
    try {
      txnId = await _room.sendFakeMessage(text: message);
    } catch (e, s) {
      // Nothing was sent: the text goes back in the box.
      ErrorHandler.logError(e: e, s: s, data: {'roomId': _room.id});
      if (!mounted) return;
      _restore(message);
      _snack(L10n.of(context).accountPausedSendRetry);
      return;
    }
    try {
      await _room.client.sendSuspendedMessage(_room.id, message, txnId: txnId);
    } on SuspendedSendException catch (e) {
      if (e.kind == SuspendedSendFailure.notSuspended) {
        await _sendNormally(message, txnId);
        return;
      }
      await _giveBack(message, txnId);
      if (e.kind == SuspendedSendFailure.notAllowed) {
        // The chat no longer qualifies, or the account's status changed:
        // read it again so the box follows.
        ProtectedCourseStatusStore.instance.refreshFor(_room.client.userID);
        if (!mounted) return;
        _refused(
          const ProtectedRefusal(
            ProtectedRefusal.suspended,
          ).message(L10n.of(context), viewer: _room.client.userID),
        );
      } else if (mounted) {
        _snack(L10n.of(context).accountPausedSendRetry);
      }
    } catch (e, s) {
      await _giveBack(message, txnId);
      final moderation = ModerationRefusal.fromError(e);
      final protected = ProtectedRefusal.fromError(e);
      ErrorHandler.logError(
        e: e,
        s: s,
        data: {'roomId': _room.id, 'textLength': message.length},
      );
      if (!mounted) return;
      if (moderation != null) {
        _refused(moderation.message(L10n.of(context)));
      } else if (protected != null) {
        _refused(
          protected.message(L10n.of(context), viewer: _room.client.userID),
        );
      } else {
        _snack(e.toLocalizedString(context));
      }
    }
  }

  /// The account is no longer suspended: the message goes as any other, and
  /// `/mine` is read again so the full box comes back.
  Future<void> _sendNormally(String message, String txnId) async {
    ProtectedCourseStatusStore.instance.refreshFor(_room.client.userID);
    try {
      await _room.pangeaSendTextEvent(message, txid: txnId);
    } catch (e, s) {
      // The SDK keeps the failed message in the timeline, to send again.
      ErrorHandler.logError(
        e: e,
        s: s,
        data: {'roomId': _room.id, 'textLength': message.length},
      );
      if (mounted) _snack(e.toLocalizedString(context));
    }
  }

  /// Drops the echo of a message that was not sent and gives its text back.
  /// With the box gone (the chat closed, or the box swapped out), there is
  /// nowhere to give it back: the echo stays in the timeline as a failed
  /// message instead, so its text is not lost.
  Future<void> _giveBack(String message, String txnId) async {
    final Event? echo;
    try {
      echo = await _room.client.database.getEventById(txnId, _room);
    } catch (e, s) {
      ErrorHandler.logError(e: e, s: s, data: {'roomId': _room.id});
      if (mounted) _restore(message);
      return;
    }
    // Decided after the read, with no await between the check and the text
    // going back.
    final inBox = mounted;
    if (inBox) _restore(message);
    if (echo == null || echo.status.isSent) return;
    try {
      await (inBox ? echo.cancelSend() : _markFailed(echo));
    } catch (e, s) {
      // The unsent echo stays in the timeline as it was.
      ErrorHandler.logError(e: e, s: s, data: {'roomId': _room.id});
    }
  }

  Future<void> _markFailed(Event echo) async {
    final json = echo.toJson()..['status'] = EventStatus.error.intValue;
    json['unsigned'] = {
      ...?echo.unsigned,
      messageSendingStatusKey: EventStatus.error.intValue,
    };
    final failed = Event.fromJson(json, _room);
    final client = _room.client;
    await client.database.transaction(
      () => client.handleSync(
        SyncUpdate(
          nextBatch: '',
          rooms: RoomsUpdate(
            join: {
              _room.id: JoinedRoomUpdate(
                timeline: TimelineUpdate(events: [failed]),
              ),
            },
          ),
        ),
      ),
    );
  }

  /// Puts an unsent [message] back in the box, in front of anything typed
  /// since, so no text is lost; the cursor goes to the end.
  void _restore(String message) {
    final current = _text.text;
    final text = current.isEmpty ? message : '$message\n$current';
    _text.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }

  void _refused(String message) {
    if (!mounted) return;
    showAdaptiveDialog(
      context: context,
      builder: (context) => SendRefusedDialog(message: message),
    );
  }

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = L10n.of(context);
    return Container(
      margin: EdgeInsets.all(widget.padding),
      constraints: const BoxConstraints(
        maxWidth: FluffyThemes.maxTimelineWidth,
      ),
      padding: const EdgeInsets.fromLTRB(16, 12, 4, 4),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHigh,
        borderRadius: const BorderRadius.all(Radius.circular(24)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            spacing: 12,
            children: [
              Icon(
                Icons.shield_outlined,
                color: theme.colorScheme.onSurfaceVariant,
              ),
              Expanded(
                child: Text(
                  const ProtectedRefusal(
                    ProtectedRefusal.suspended,
                  ).message(l10n, viewer: _room.client.userID),
                  style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
                ),
              ),
            ],
          ),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _text,
                  minLines: 1,
                  maxLines: 8,
                  keyboardType: TextInputType.multiline,
                  inputFormatters: [
                    LengthLimitingTextInputFormatter(
                      SuspendedMessageComposer.maxChars,
                    ),
                  ],
                  decoration: InputDecoration(
                    hintText: l10n.writeAMessage,
                    border: InputBorder.none,
                    filled: false,
                  ),
                ),
              ),
              ValueListenableBuilder(
                valueListenable: _text,
                builder: (context, value, _) => IconButton(
                  tooltip: l10n.send,
                  onPressed: value.text.trim().isEmpty ? null : _send,
                  icon: const Icon(Icons.send_outlined),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
