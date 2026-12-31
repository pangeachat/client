import 'dart:typed_data';

import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/protected_courses/protected_course_status_store.dart';
import 'package:fluffychat/features/support/report/support_report_details.dart';
import 'package:fluffychat/features/support/support_event_keys.dart';
import 'package:fluffychat/features/support/support_message_not_sent_exception.dart';
import 'package:fluffychat/pangea/common/config/environment.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/pangea/extensions/create_room_extension.dart';

extension SupportClientExtension on Client {
  bool get hasSupportDM => rooms.any((r) => r.isSupportDM);

  /// Whether this account can send support a report: signed in, not blocking
  /// Support, and not suspended (the server then takes only the plain text of
  /// the suspended message box).
  bool get canReportToSupport =>
      isLogged() &&
      !ignoredUsers.contains(Environment.supportUserId) &&
      !ProtectedCourseStatusStore.instance.isSuspended(userID);

  Future<String> startChatWithSupport() =>
      createPangeaDirectChat(Environment.supportUserId);

  /// Sends a report as one message in the support chat, opening that chat
  /// first if there is none, and returns the chat's id. Throws when the
  /// message did not reach the server, leaving nothing behind in the chat, so
  /// the user can send again.
  Future<String> sendSupportReport({
    required SupportReportDetails details,
    required String words,
    Uint8List? picture,
  }) async {
    final roomId = await startChatWithSupport();
    final room = getRoomById(roomId);
    if (room == null) {
      throw StateError('The support chat has not reached this device');
    }
    await room.sendSupportReport(
      details: details,
      words: words,
      picture: picture,
    );
    return roomId;
  }
}

extension SupportRoomExtension on Room {
  bool get isSupportDM =>
      isDirectChat && directChatMatrixID == Environment.supportUserId;

  static const String _pictureName = 'screenshot.png';

  Future<void> sendSupportReport({
    required SupportReportDetails details,
    required String words,
    Uint8List? picture,
  }) => _sendOrDiscard((txid) {
    final report = {SupportEventKeys.report: details.toJson()};
    if (picture == null) {
      return sendEvent({
        'msgtype': MessageTypes.Text,
        'body': words,
        ...report,
      }, txid: txid);
    }
    return sendFileEvent(
      MatrixImageFile(bytes: picture, name: _pictureName),
      txid: txid,
      // `body` beside a different `filename` is the picture's caption.
      extraContent: {'body': words, ...report},
    );
  });

  /// Sends [message] as the user's own, marked as asking for a person.
  Future<void> askForSupportPerson(String message) => _sendOrDiscard(
    (txid) => sendEvent({
      'msgtype': MessageTypes.Text,
      'body': message,
      SupportEventKeys.requestPerson: true,
    }, txid: txid),
  );

  /// Runs [send], and on a failure takes the unsent copy the SDK keeps in the
  /// timeline out again, so trying again does not show the message twice.
  Future<void> _sendOrDiscard(
    Future<String?> Function(String txid) send,
  ) async {
    final txid = client.generateUniqueTransactionId();
    try {
      // The SDK answers null for most failures and keeps the cause.
      if (await send(txid) == null) {
        final failure = lastSendEventFailure;
        throw failure != null && failure.txid == txid
            ? failure.error
            : const SupportMessageNotSentException(null);
      }
    } catch (e, s) {
      final unsent = await client.database.getEventById(txid, this);
      if (unsent != null && !unsent.status.isSent) await unsent.cancelSend();
      // One that is never reported stays itself, so that it still is not.
      if (e is SupportMessageNotSentException ||
          !ErrorHandler.shouldReport(e)) {
        rethrow;
      }
      Error.throwWithStackTrace(SupportMessageNotSentException(e), s);
    }
  }
}
