import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';
import 'package:http/retry.dart';

/// An HTTP client whose pooled connections can be dropped. A phone closes an
/// app's sockets while it is suspended, and the first request after the wake
/// fails on one still pooled ("Bad file descriptor", "Connection closed before
/// full header was received"; #9885). A read that fails that way is sent once
/// more, on a fresh connection.
class ReconnectingHttpClient extends http.BaseClient {
  ReconnectingHttpClient(this._newConnections)
    : _connections = _newConnections() {
    _live.add(_self);
  }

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

  late final http.Client _sentTwiceOnDeadConnection = RetryClient(
    _CurrentConnections(this),
    retries: 1,
    when: (_) => false,
    whenError: (error, _) => isDeadConnection(error),
    delay: (_) => Duration.zero,
    onRetry: (_, _, _) => dropConnections(),
  );

  /// Drops the pooled connections of every client, when the app moves in or
  /// out of the foreground on a phone.
  static void dropAllConnections() {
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
      _repeatableMethods.contains(request.method)
      ? _sentTwiceOnDeadConnection.send(request)
      : _sendOnce(request);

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
