import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'package:fluffychat/features/user/user_constants.dart';
import 'package:fluffychat/pangea/common/network/pangea_http_exception.dart';
import 'package:fluffychat/pangea/common/network/requests.dart';
import 'package:fluffychat/pangea/common/network/urls.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/routes/settings/settings_learning/language_level_type_enum.dart';
import 'package:fluffychat/widgets/matrix.dart';

/// What choreo granted for one bot call (PHASE3-DESIGN section 2).
class BotCallGrant {
  /// The voice model's SDP answer.
  final String answerSdp;

  /// The model's call id: the key of every event this call leaves.
  final String callId;

  /// This call's ledger row, sent back as a refund if the call drops.
  final String ledgerId;

  /// The longest the call may run.
  final int maxSeconds;

  const BotCallGrant({
    required this.answerSdp,
    required this.callId,
    required this.ledgerId,
    required this.maxSeconds,
  });

  static BotCallGrant? fromJson(Object? json) {
    if (json is! Map) return null;
    final answer = json['answer'];
    final sdp = answer is Map && answer['kind'] == 'webrtc_sdp'
        ? answer['sdp']
        : null;
    final callId = json['call_id'];
    final ledgerId = json['ledger_id'];
    final maxSeconds = json['max_seconds'];
    if (sdp is! String ||
        sdp.isEmpty ||
        callId is! String ||
        callId.isEmpty ||
        ledgerId is! String ||
        ledgerId.isEmpty ||
        maxSeconds is! int ||
        maxSeconds <= 0) {
      return null;
    }
    return BotCallGrant(
      answerSdp: sdp,
      callId: callId,
      ledgerId: ledgerId,
      maxSeconds: maxSeconds,
    );
  }
}

/// Why choreo would not grant a bot call; each has its own message.
enum BotCallRefusal {
  /// 401: no Pro.
  notSubscribed,

  /// 403: this activity can't be played with the bot.
  notThisActivity,

  /// 429: today's bot calls are used.
  dailyCap,

  /// Anything else: try again soon.
  unavailable,
}

class BotCallRefused implements Exception {
  final BotCallRefusal reason;
  const BotCallRefused(this.reason);

  @override
  String toString() => 'Bot call refused: ${reason.name}';
}

/// `POST /choreo/activity/bot-call`: this device's SDP offer for the voice
/// model's answer. The request carries exactly the contract's fields.
class BotCallRepo {
  /// The request body. [cefr] is the learner's level, so the bot speaks to
  /// it, written as writing assistance writes it; left out when unknown.
  @visibleForTesting
  static Map<String, Object?> body({
    required String sessionRoomId,
    required String offerSdp,
    String? refundLedgerId,
    LanguageLevelTypeEnum? cefr,
  }) => {
    'session_room_id': sessionRoomId,
    'offer': {'kind': 'webrtc_sdp', 'sdp': offerSdp},
    if (refundLedgerId != null) 'refund': {'ledger_id': refundLedgerId},
    UserConstants.cefrLevel: ?cefr?.string,
  };

  /// The learner's level from their settings, the one writing assistance
  /// sends; null when it cannot be read.
  static LanguageLevelTypeEnum? _learnerCefr() {
    try {
      return MatrixState.pangeaController.userController.userCefrLevel;
    } catch (e, s) {
      // silent-ok: the call goes on with the level unknown; logged.
      ErrorHandler.logError(e: e, s: s, data: {});
      return null;
    }
  }

  static Future<BotCallGrant> start({
    required String sessionRoomId,
    required String offerSdp,
    String? refundLedgerId,
  }) async {
    final requests = Requests(
      accessToken: MatrixState.pangeaController.userController.accessToken,
    );
    try {
      final response = await requests.post(
        url: PApiUrls.activityBotCall,
        enrichBody: false,
        body: body(
          sessionRoomId: sessionRoomId,
          offerSdp: offerSdp,
          refundLedgerId: refundLedgerId,
          cefr: _learnerCefr(),
        ),
      );
      final grant = BotCallGrant.fromJson(
        jsonDecode(utf8.decode(response.bodyBytes)),
      );
      if (grant == null) {
        throw StateError('The bot call grant could not be read');
      }
      return grant;
    } on PangeaHttpException catch (e, s) {
      final reason = switch (e.statusCode) {
        401 => BotCallRefusal.notSubscribed,
        403 => BotCallRefusal.notThisActivity,
        429 => BotCallRefusal.dailyCap,
        _ => BotCallRefusal.unavailable,
      };
      if (reason == BotCallRefusal.unavailable) {
        ErrorHandler.logError(e: e, s: s, data: {'status': e.statusCode});
      }
      throw BotCallRefused(reason);
    }
  }
}
