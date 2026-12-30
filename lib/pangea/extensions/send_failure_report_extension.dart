import 'dart:async';

import 'package:http/http.dart' as http;
import 'package:matrix/matrix.dart';

extension SendFailureReport on Room {
  /// The SDK's `Exception: http error response (status 502, ...)`, which
  /// names the status and never the body.
  static final _unexpectedResponse = RegExp(
    r'^Exception: http error response \(status (\d+)',
  );

  /// Why the send with [txid] returned no event id, for a Sentry report.
  ///
  /// `sendEvent` returns null without the cause; the SDK keeps the last
  /// failed send's error on the room ([Room.lastSendEventFailure]). This
  /// reports its type, and the Matrix errcode or the HTTP status when there
  /// is one. Never the error's message, which can hold what the learner
  /// wrote (sentry.instructions.md, Capture conventions). `unrecorded` means
  /// the SDK kept no failure for this send.
  Map<String, Object?> sendFailureData(String? txid) {
    final failure = lastSendEventFailure;
    if (txid == null || failure == null || failure.txid != txid) {
      return {'sendError': 'unrecorded'};
    }
    return describe(failure.error);
  }

  /// [error] as [sendFailureData] describes it, for a send that threw.
  static Map<String, Object?> describe(Object error) {
    if (error is MatrixException) {
      return {'sendError': 'MatrixException', 'errcode': error.errcode};
    }
    if (error is TimeoutException) return {'sendError': 'TimeoutException'};
    if (error is http.ClientException) return {'sendError': 'ClientException'};
    final status = _unexpectedResponse.firstMatch(error.toString())?.group(1);
    if (status != null) {
      return {'sendError': 'http error response', 'status': int.parse(status)};
    }
    // The type name only; release web builds minify it.
    return {'sendError': error.runtimeType.toString()};
  }
}
