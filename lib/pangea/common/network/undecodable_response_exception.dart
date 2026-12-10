import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:sentry_flutter/sentry_flutter.dart' show SentryLevel;

import 'package:fluffychat/pangea/common/network/pangea_http_exception.dart';
import 'package:fluffychat/pangea/common/utils/self_describing_error.dart';

/// A response whose status said success but whose body is not JSON — in
/// production, an `activity_session_previews` body that stopped partway
/// through a string (CLIENT-F7E, #9912).
///
/// The server does not produce this: Synapse encodes the whole body before it
/// writes a byte. The body is cut in transit, and a browser can hand the cut
/// body over as a normal response. Safari does so for a gzip stream that ends
/// early but cleanly, which is how the homeserver's proxy sends these.
///
/// Before this type the failure was a bare [FormatException] whose message was
/// the JavaScript parser's, saying nothing about which call or how much of the
/// body arrived. Like [PangeaHttpException], this carries what makes the
/// report diagnosable and never the body, which holds learner content
/// (repos-and-error-handling.instructions.md).
class UndecodableResponseException implements SelfDescribingError {
  final int statusCode;
  final String method;

  /// Normalized as [PangeaHttpException.normalizePath] does, so reports group
  /// per endpoint.
  final String path;

  /// Bytes received, after the browser undid any content encoding.
  final int bodyLength;

  /// The `Content-Length` the server declared, when it sent one the client
  /// could read. Shorter than [bodyLength] is expected for a compressed
  /// response; longer means the body was cut.
  final int? declaredLength;

  const UndecodableResponseException({
    required this.statusCode,
    required this.method,
    required this.path,
    required this.bodyLength,
    this.declaredLength,
  });

  /// The JSON value in [body], or this exception when [body] is not UTF-8 or
  /// not JSON. For the Synapse module calls, which read the response
  /// themselves instead of going through `Requests`.
  ///
  /// [request] is taken from the caller for the reason
  /// [PangeaHttpException.fromStreamedResponse] gives; [body] because the
  /// caller has already drained [response]'s stream.
  static dynamic decodeJson(
    http.BaseRequest request,
    http.StreamedResponse response,
    List<int> body,
  ) {
    try {
      return jsonDecode(utf8.decode(body));
    } on FormatException catch (_, s) {
      Error.throwWithStackTrace(
        UndecodableResponseException(
          statusCode: response.statusCode,
          method: request.method,
          path: PangeaHttpException.normalizePath(request.url),
          bodyLength: body.length,
          declaredLength: int.tryParse(
            response.headers['content-length'] ?? '',
          ),
        ),
        s,
      );
    }
  }

  /// Namespaces [fingerprint], as [PangeaHttpException.fingerprintNamespace]
  /// does for an HTTP failure.
  static const String fingerprintNamespace = 'pangea-undecodable';

  /// The Sentry grouping key: one issue per endpoint. Every one of these is
  /// raised through the same frame in [decodeJson], so stack-trace grouping
  /// would put every endpoint in one issue (the #8469 problem).
  List<String> get fingerprint => [fingerprintNamespace, method, path];

  /// What the report says about the response. The lengths differ per event,
  /// so they ride as data and stay out of [toString], which is the title.
  @override
  SentryLevel? get reportLevel => null;

  @override
  Map<String, dynamic> get reportData => {
    'status': statusCode,
    'body_length': bodyLength,
    'declared_length': declaredLength,
  };

  @override
  String toString() =>
      'UndecodableResponseException: $statusCode $method $path';
}
