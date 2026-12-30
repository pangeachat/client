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

/// The tokens one bot call used, summed over every `response.done` that
/// carried a `usage` (replies, hints, repeats, the wrap-up), for the cost
/// table. Text out already includes reasoning, so reasoning is not added.
class BotCallUsage {
  int replies = 0;
  int textIn = 0;
  int textInCached = 0;
  int audioIn = 0;
  int audioInCached = 0;
  int textOut = 0;
  int audioOut = 0;

  bool get isEmpty =>
      textIn == 0 &&
      textInCached == 0 &&
      audioIn == 0 &&
      audioInCached == 0 &&
      textOut == 0 &&
      audioOut == 0;

  /// Adds one `response.usage`. Anything that is not a map is skipped, and a
  /// missing or non-integer count counts as 0, so a malformed usage never
  /// throws.
  void add(Object? usage) {
    if (usage is! Map) return;
    replies++;
    final input = usage['input_token_details'];
    final cached = input is Map ? input['cached_tokens_details'] : null;
    final output = usage['output_token_details'];
    textIn += _count(input, 'text_tokens');
    audioIn += _count(input, 'audio_tokens');
    textInCached += _count(cached, 'text_tokens');
    audioInCached += _count(cached, 'audio_tokens');
    textOut += _count(output, 'text_tokens');
    audioOut += _count(output, 'audio_tokens');
  }

  static int _count(Object? details, String key) {
    final value = details is Map ? details[key] : null;
    return value is int && value > 0 ? value : 0;
  }

  /// The request body. The server refuses impossible numbers, so the call
  /// length and reply count are held to its bounds and a cached count to its
  /// input count.
  Map<String, Object?> body({required String callId, required int seconds}) => {
    'call_id': callId,
    'seconds': seconds.clamp(0, 3600),
    'replies': replies.clamp(0, 1000),
    'text_in': textIn,
    'text_in_cached': textInCached > textIn ? textIn : textInCached,
    'audio_in': audioIn,
    'audio_in_cached': audioInCached > audioIn ? audioIn : audioInCached,
    'text_out': textOut,
    'audio_out': audioOut,
  };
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
  static LanguageLevelTypeEnum? learnerCefr() {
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
          cefr: learnerCefr(),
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

  /// `POST /choreo/activity/bot-call/usage`: what an ended call used. Throws
  /// on failure; the caller logs it.
  static Future<void> postUsage(Map<String, Object?> body) async {
    final requests = Requests(
      accessToken: MatrixState.pangeaController.userController.accessToken,
    );
    await requests.post(
      url: PApiUrls.activityBotCallUsage,
      enrichBody: false,
      body: body,
    );
  }
}
