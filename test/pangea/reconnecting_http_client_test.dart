import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'package:fluffychat/pangea/common/utils/suspension_gate.dart';
import 'package:fluffychat/utils/reconnecting_http_client.dart';

/// A loopback server that can stand in for a connection the OS closed while
/// the app was suspended: a request that arrives on a connection it has
/// already answered on is dropped without an answer, which the client reads
/// as "Connection closed before full header was received" (CLIENT-EMW).
class _LoopbackServer {
  _LoopbackServer._(this._server) {
    _server.listen(_handle);
  }

  static Future<_LoopbackServer> start() async =>
      _LoopbackServer._(await HttpServer.bind(InternetAddress.loopbackIPv4, 0));

  final HttpServer _server;

  /// The client port of each request, in order: one port per connection.
  final List<int> requestPorts = [];

  /// Whether a request on an already-used connection is dropped unanswered.
  bool dropReusedConnections = false;

  /// Whether every request is dropped unanswered, held ones included.
  bool dropAll = false;

  /// While set, answers wait for it.
  Completer<void>? holdAnswers;

  Uri get url => Uri.parse('http://127.0.0.1:${_server.port}/');

  Future<void> _handle(HttpRequest request) async {
    final port = request.connectionInfo!.remotePort;
    final reused = requestPorts.contains(port);
    requestPorts.add(port);
    await request.drain<void>();
    await holdAnswers?.future;
    if (dropAll || (dropReusedConnections && reused)) {
      final socket = await request.response.detachSocket(writeHeaders: false);
      socket.destroy();
      return;
    }
    request.response.write('ok');
    await request.response.close();
  }

  Future<void> close() => _server.close(force: true);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _LoopbackServer server;
  late ReconnectingHttpClient client;

  setUp(() async {
    // The test binding answers every request itself; these need real ones.
    HttpOverrides.global = null;
    server = await _LoopbackServer.start();
    client = ReconnectingHttpClient(HttpClient.new);
  });

  tearDown(() async {
    client.close();
    await server.close();
  });

  group('a read on a connection that died while the app was suspended', () {
    test('is sent once more, on a fresh connection', () async {
      expect((await client.get(server.url)).statusCode, 200);
      server.dropReusedConnections = true;

      final response = await client.get(server.url);

      expect(response.statusCode, 200);
      expect(server.requestPorts, hasLength(3));
      expect(
        server.requestPorts[1],
        server.requestPorts[0],
        reason: 'the read first went out on the pooled connection',
      );
      expect(
        server.requestPorts[2],
        isNot(server.requestPorts[0]),
        reason: 'and was sent again on a new one',
      );
    });

    test('is sent at most twice', () async {
      server.dropAll = true;

      await expectLater(
        client.get(server.url),
        throwsA(isA<http.ClientException>()),
      );
      expect(server.requestPorts, hasLength(2));
    });
  });

  test('a chat sync is not sent again, because the SDK restarts it', () async {
    server.dropAll = true;

    await expectLater(
      client.get(server.url.resolve('/_matrix/client/v3/sync?since=s1')),
      throwsA(isA<http.ClientException>()),
    );
    expect(server.requestPorts, hasLength(1));
  });

  test('a read that was slow to fail is not sent again, so a dead network '
      'does not take twice as long to show', () async {
    final impatient = ReconnectingHttpClient(
      HttpClient.new,
      staleFailsWithin: const Duration(milliseconds: 20),
    );
    addTearDown(impatient.close);
    server
      ..dropAll = true
      ..holdAnswers = Completer();
    Timer(const Duration(milliseconds: 100), server.holdAnswers!.complete);

    await expectLater(
      impatient.get(server.url),
      throwsA(isA<http.ClientException>()),
    );
    expect(server.requestPorts, hasLength(1));
  });

  group('when the app leaves the foreground', () {
    final gate = SuspensionGate.instance;

    setUp(() {
      gate.resetForTest();
      gate.opensIn = (state) =>
          SuspensionGate.isOpenIn(state, iOS: true, android: false);
      // As MatrixState does.
      gate.open.addListener(ReconnectingHttpClient.dropAllConnections);
    });

    tearDown(() {
      gate.open.removeListener(ReconnectingHttpClient.dropAllConnections);
      gate.resetForTest();
    });

    test('a read it cut off is sent again once the app is back', () async {
      server.holdAnswers = Completer();
      final read = client.get(server.url);
      await Future<void>.delayed(const Duration(milliseconds: 50));

      gate.didChangeAppLifecycleState(AppLifecycleState.paused);
      server.dropAll = true;
      server.holdAnswers!.complete();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(
        server.requestPorts,
        hasLength(1),
        reason: 'not in the background',
      );

      server.dropAll = false;
      gate.didChangeAppLifecycleState(AppLifecycleState.resumed);
      expect((await read).statusCode, 200);
      expect(server.requestPorts, hasLength(2));
    });

    test('a read that starts in the background, such as a push\'s event, is '
        'still sent again at once', () async {
      gate.didChangeAppLifecycleState(AppLifecycleState.paused);
      await client.get(server.url);
      server.dropReusedConnections = true;

      expect((await client.get(server.url)).statusCode, 200);
      expect(server.requestPorts, hasLength(3));
    });
  });

  test('a write on a dead connection is not sent again', () async {
    expect((await client.get(server.url)).statusCode, 200);
    server.dropReusedConnections = true;

    await expectLater(
      client.post(server.url, body: 'state'),
      throwsA(isA<http.ClientException>()),
      reason: 'repeating a write could overwrite a change made in between',
    );
    expect(server.requestPorts, hasLength(2));
  });

  group('dropping the pooled connections', () {
    test('sends the next request on a new connection', () async {
      await client.get(server.url);

      ReconnectingHttpClient.dropAllConnections();
      await client.get(server.url);

      expect(server.requestPorts, hasLength(2));
      expect(server.requestPorts[1], isNot(server.requestPorts[0]));
    });

    test('lets a request in flight finish', () async {
      server.holdAnswers = Completer();
      final inFlight = client.get(server.url);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(server.requestPorts, hasLength(1), reason: 'the request is out');

      ReconnectingHttpClient.dropAllConnections();
      server.holdAnswers!.complete();

      final response = await inFlight;
      expect(response.statusCode, 200);
      expect(response.body, 'ok');
    });

    // A learner who taps send and leaves the app at once: the message's
    // connection may still be opening when the app leaves the foreground.
    test('lets a write that is still connecting go through', () async {
      final dialled = Completer<void>();
      final connected = Completer<void>();
      final sender = ReconnectingHttpClient(
        () => HttpClient()
          ..connectionFactory = (uri, _, _) async {
            dialled.complete();
            return ConnectionTask.fromSocket(
              connected.future.then((_) => Socket.connect(uri.host, uri.port)),
              () => connected.completeError(
                const SocketException('Connection attempt cancelled'),
              ),
            );
          },
      );
      addTearDown(sender.close);

      final sent = sender.put(server.url, body: 'hola');
      await dialled.future;
      await pumpEventQueue();
      ReconnectingHttpClient.dropAllConnections();
      if (!connected.isCompleted) connected.complete();

      expect((await sent).statusCode, 200);
    });

    test('leaves a closed client alone', () async {
      final closed = ReconnectingHttpClient(HttpClient.new)..close();

      expect(ReconnectingHttpClient.dropAllConnections, returnsNormally);
      await expectLater(
        closed.get(server.url),
        throwsA(anything),
        reason: 'a closed client stays closed',
      );
    });
  });
}
