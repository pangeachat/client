import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'recording_fakes.dart';

void main() {
  late FakeServer server;

  setUp(() => server = FakeServer());

  Uint8List sound(int length, int value) =>
      Uint8List(length)..fillRange(0, length, value);

  test('sound given before the server is ready is sent first, in order, in '
      'messages the server takes', () async {
    final live = server.transcript()
      ..add(sound(60000, 1))
      ..add(sound(60000, 2));
    final connecting = live.connect();
    live.add(sound(10, 3));
    await pumpEventQueue();
    expect(server.sounds, isEmpty);

    server.sayReady();
    expect(await connecting, isTrue);
    live.add(sound(10, 4));

    expect(server.sounds.map((s) => s.length), [64000, 56010, 10]);
    expect(server.sounds.expand((s) => s), [
      ...sound(60000, 1),
      ...sound(60000, 2),
      ...sound(10, 3),
      ...sound(10, 4),
    ]);
  });

  test('a partial replaces the last one and a settled segment stays', () async {
    final live = server.transcript();
    final connecting = live.connect();
    await pumpEventQueue();
    server.sayReady();
    await connecting;

    server
      ..partial('hol')
      ..partial('hola');
    await pumpEventQueue();
    expect(live.liveText, 'hola');
    expect(live.settledText, isEmpty);

    server
      ..settle('hola')
      ..partial('mun');
    await pumpEventQueue();
    expect(live.liveText, 'hola mun');
    expect(live.text, 'hola');
  });

  test('finish waits for the words still on their way', () async {
    server.lastWords = ['mundo'];
    final live = server.transcript();
    final connecting = live.connect();
    await pumpEventQueue();
    server.sayReady();
    await connecting;
    server.settle('hola');

    await live.finish();
    expect(live.text, 'hola mundo');
    expect(server.sink.isClosed, isTrue);
  });

  test('finish gives up on a server that never closes', () async {
    server.closesOnStop = false;
    final live = server.transcript(
      finishTimeout: const Duration(milliseconds: 20),
    );
    final connecting = live.connect();
    await pumpEventQueue();
    server.sayReady();
    await connecting;
    await live.finish();
    expect(server.sink.isClosed, isTrue);
  });

  test('a server that does not answer is given up on', () async {
    final live = server.transcript(
      connectTimeout: const Duration(milliseconds: 20),
    );
    expect(await live.connect(), isFalse);
    expect(server.sink.isClosed, isTrue);
  });

  test('says once that the connection was lost, but not when it was '
      'finished', () async {
    var lost = 0;
    Future<void> ready(FakeServer server, Future<bool> connecting) async {
      await pumpEventQueue();
      server.sayReady();
      await connecting;
    }

    final live = server.transcript()..onLost = () => lost++;
    await ready(server, live.connect());
    server.hangUp();
    await pumpEventQueue();
    expect(lost, 1);

    final other = FakeServer();
    final finished = other.transcript()..onLost = () => lost++;
    await ready(other, finished.connect());
    await finished.finish();
    expect(lost, 1);
  });
}
