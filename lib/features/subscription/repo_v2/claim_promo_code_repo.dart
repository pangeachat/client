import 'dart:convert';

import 'package:async/async.dart';
import 'package:http/http.dart' show Response;

import 'package:fluffychat/pangea/common/network/requests.dart';
import 'package:fluffychat/pangea/common/network/urls.dart';
import 'package:fluffychat/pangea/common/utils/base_repo.dart';
import 'package:fluffychat/pangea/common/utils/base_request.dart';
import 'package:fluffychat/pangea/common/utils/base_response.dart';
import 'package:fluffychat/pangea/common/utils/error_response_parser.dart';
import 'package:fluffychat/pangea/common/utils/memory_repo_cache.dart';

/// Why the choreographer refused a free-year claim. [alreadySubscribed] and
/// [codeUnavailable] are answers to show the learner, reported at info
/// ([PangeaHttpException.severityOf]); [failed] is a real failure.
enum ClaimPromoCodeRefusal {
  /// The account already has Pro; the code was not spent.
  alreadySubscribed,

  /// The code is invalid, expired, already used, or not a free-year code.
  codeUnavailable,

  /// Anything else: the claim is switched off, or a service failed.
  failed,
}

class ClaimPromoCodeException implements Exception {
  final ClaimPromoCodeRefusal refusal;
  final int? statusCode;

  /// When the account's current Pro ends, for
  /// [ClaimPromoCodeRefusal.alreadySubscribed].
  final DateTime? subscribedUntil;

  const ClaimPromoCodeException(
    this.refusal, {
    this.statusCode,
    this.subscribedUntil,
  });

  bool get isExpected => refusal != ClaimPromoCodeRefusal.failed;

  @override
  String toString() =>
      'ClaimPromoCodeException: ${refusal.name} (${statusCode ?? 'no status'})';
}

class ClaimPromoCodeErrorParser
    extends ErrorResponseParser<ClaimPromoCodeException> {
  @override
  ClaimPromoCodeException parse(Object error) {
    if (error is! Response) {
      return const ClaimPromoCodeException(ClaimPromoCodeRefusal.failed);
    }
    Map? detail;
    try {
      final body = jsonDecode(utf8.decode(error.bodyBytes));
      final d = body is Map ? body['detail'] : null;
      if (d is Map) detail = d;
    } catch (_) {
      // silent-ok: an unreadable body is classified by its status alone
      detail = null;
    }
    final code = detail?['code'];
    return switch ((error.statusCode, code)) {
      (409, 'already_subscribed') => ClaimPromoCodeException(
        ClaimPromoCodeRefusal.alreadySubscribed,
        statusCode: 409,
        subscribedUntil: DateTime.tryParse('${detail?['expiresAt'] ?? ''}'),
      ),
      (409, 'already_redeemed') || (422, _) => ClaimPromoCodeException(
        ClaimPromoCodeRefusal.codeUnavailable,
        statusCode: error.statusCode,
      ),
      _ => ClaimPromoCodeException(
        ClaimPromoCodeRefusal.failed,
        statusCode: error.statusCode,
      ),
    };
  }
}

class ClaimPromoCodeRequest extends BaseRequest {
  final String userID;
  final String code;

  ClaimPromoCodeRequest({required this.userID, required this.code});

  @override
  String get storageKey => "claim_promo_code_${userID}_$code";

  @override
  Map<String, dynamic> toJson() => {'code': code};

  /// The code stays out of error telemetry (#9281).
  @override
  Map<String, dynamic> toReportData() => {};
}

class ClaimPromoCodeResponse extends BaseResponse {
  final DateTime? expiresAt;

  const ClaimPromoCodeResponse({this.expiresAt});

  factory ClaimPromoCodeResponse.fromJson(Map<String, dynamic> json) =>
      ClaimPromoCodeResponse(
        expiresAt: DateTime.tryParse('${json['expiresAt'] ?? ''}'),
      );

  @override
  Map<String, dynamic> toJson() => {
    'status': 'granted',
    'expiresAt': expiresAt?.toIso8601String(),
  };
}

/// Claims a free-year code: the choreographer checks it, spends it and grants
/// Pro with no checkout. A repeated claim of the same code by the same account
/// finishes the first, so a retry is safe.
class ClaimPromoCodeRepo
    extends BaseRepo<ClaimPromoCodeRequest, ClaimPromoCodeResponse> {
  ClaimPromoCodeRepo._internal()
    : super(
        cache: MemoryRepoCache(),
        responseFromJson: ClaimPromoCodeResponse.fromJson,
        cacheDuration: const Duration(seconds: 10),
        timeout: const Duration(seconds: 20),
        errorResponseParser: ClaimPromoCodeErrorParser(),
      );

  static final ClaimPromoCodeRepo _instance = ClaimPromoCodeRepo._internal();
  static ClaimPromoCodeRepo get instance => _instance;

  @override
  Future<Response> fetch(Requests req, ClaimPromoCodeRequest request) =>
      req.post(
        url: PApiUrls.claimPromoCode,
        body: request.toJson(),
        enrichBody: false,
        errorResponseParser: errorResponseParser,
      );

  Future<Result<ClaimPromoCodeResponse>> claim(ClaimPromoCodeRequest request) =>
      get(request, forceRefresh: true);
}
