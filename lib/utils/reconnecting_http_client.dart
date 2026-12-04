import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';
import 'package:http/retry.dart';

import 'package:fluffychat/pangea/common/utils/suspension_gate.dart';

/// An HTTP client whose pooled connections can be dropped. A phone closes an
/// app's sockets while it is suspended, and the first request after the wake
/// fails on one still pooled ("Bad file descriptor", "Connection closed before
/// full header was received"; #9885). A read that fails that way is sent once
/// more, on a fresh connection.
class ReconnectingHttpClient extends http.BaseClient {
  ReconnectingHttpClient(
    this._newConnections, {
    this.staleFailsWithin = const Duration(seconds: 5),
  }) : _connections = _newConnections() {
    _live.add(_self);
  }

  /// How soon a read on a dead pooled connection fails. A slower failure is the
  /// network's, and repeating it would only take twice as long to show.
  final Duration staleFailsWithin;

  final HttpClient Function() _newConnections;
  HttpClient _connections;

  /// Every client not yet closed, for [dropAllConnections]. Held weakly: the
  /// Matrix SDK's timeout wrapper never closes the client it is given, so a
  /// discarded account's client would otherwise stay here for good.
  static final Set<WeakReference<ReconnectingHttpClient>> _live = {};

  late final WeakReference<ReconnectingHttpClient> _self = WeakReference(this);

  /// Methods safe to send twice. A write is not: repeating a state write could
  /// overwrite a change another member made in between.
  static const Set<String> _repeatableMethods = {'GET', 'HEAD'};

  /// Times the app moved in or out of the foreground on a phone. Stays at zero
  /// in a background isolate, which has no [SuspensionGate] to wait for.
  static int _moves = 0;

  /// Drops the pooled connections of every client, when the app moves in or
  /// out of the foreground on a phone.
  static void dropAllConnections() {
    _moves++;
    for (final client in _live.toList()) {
      final target = client.target;
      if (target == null) {
        _live.remove(client);
      } else {
        target.dropConnections();
      }
    }
  }

  /// New requests go out on new connections. The old ones are left to finish
  /// and time out: closing them would cancel a request that is still
  /// connecting, such as a message sent just before leaving the app.
  void dropConnections() => _connections = _newConnections();

  static bool isDeadConnection(Object error) =>
      error is http.ClientException || error is SocketException;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) =>
      _repeatableMethods.contains(request.method) && !_isChatSync(request)
      ? _sendTwiceOnDeadConnection(request)
      : _sendOnce(request);

  /// The Matrix SDK restarts its own sync. A copy would download the same
  /// catch-up again, and mark a learner whose phone is locked as online.
  static bool _isChatSync(http.BaseRequest request) =>
      request.url.path.endsWith('/sync');

  Future<http.StreamedResponse> _sendTwiceOnDeadConnection(
    http.BaseRequest request,
  ) {
    final movesAtSend = _moves;
    final sinceSend = Stopwatch()..start();
    return RetryClient(
      _CurrentConnections(this),
      retries: 1,
      when: (_) => false,
      whenError: (error, _) =>
          isDeadConnection(error) &&
          (_moves != movesAtSend || sinceSend.elapsed < staleFailsWithin),
      delay: (_) => Duration.zero,
      onRetry: (_, _, _) async {
        // Cut off as the app left: sent again now, it would be cut off too.
        if (_moves != movesAtSend) await SuspensionGate.instance.untilOpen();
        dropConnections();
      },
    ).send(request);
  }

  Future<http.StreamedResponse> _sendOnce(http.BaseRequest request) =>
      IOClient(_connections).send(request);

  @override
  void close() {
    _live.remove(_self);
    _connections.close(force: true);
  }
}

/// Sends on whichever connections [ReconnectingHttpClient] holds at the time,
/// so a request sent again goes out on the fresh ones.
class _CurrentConnections extends http.BaseClient {
  _CurrentConnections(this._client);

  final ReconnectingHttpClient _client;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) =>
      _client._sendOnce(request);
}
