import 'dart:async';

import 'package:flutter/foundation.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/routes/chat/calls/session_call_player_slot.dart';

class _Player {
  final String name;
  bool disposed = false;
  String? source;
  _Player(this.name);
}

/// The session call viewer's hold on the app's one player: a download that
/// finishes after the viewer moved to another recording disposes only its
/// own stale player, and the selected one still plays.
void main() {
  late _Player? shared;
  late ValueNotifier<String?> ownership;
  late bool alive;
  late int made;

  SessionCallPlayerSlot<_Player> slot() => SessionCallPlayerSlot<_Player>(
    readShared: () => shared,
    writeShared: (p) => shared = p,
    ownership: ownership,
    create: () => _Player('p${made++}'),
    pause: (p) async {},
    dispose: (p) async => p.disposed = true,
    isAlive: () => alive,
    onCreated: (_) {},
  );

  setUp(() {
    shared = null;
    ownership = ValueNotifier(null);
    alive = true;
    made = 0;
  });

  test('A finishing after B was selected leaves B playing', () async {
    final s = slot();
    final downloadA = Completer<String>();
    final loadA = s.load(
      'A',
      download: () => downloadA.future,
      setSource: (p, f) async => p.source = f,
    );
    await pumpEventQueue();
    final a = shared!;

    await s.load(
      'B',
      download: () async => 'b.wav',
      setSource: (p, f) async => p.source = f,
    );
    final b = shared!;
    expect(s.own('B'), same(b));

    downloadA.complete('a.wav');
    await loadA;

    expect(shared, same(b), reason: 'the selected player keeps the slot');
    expect(ownership.value, 'B');
    expect(b.disposed, isFalse);
    expect(b.source, 'b.wav');
    expect(a.disposed, isTrue);
    expect(a.source, isNull, reason: 'the stale player loads nothing');
    expect(s.own('B'), same(b));
  });

  test('closing releases the held player; a download landing after close '
      'loads nothing and leaves no player behind', () async {
    final s = slot();
    final download = Completer<String>();
    final load = s.load(
      'A',
      download: () => download.future,
      setSource: (p, f) async => p.source = f,
    );
    await pumpEventQueue();
    final a = shared!;
    alive = false;
    s.release();
    expect(shared, isNull);
    expect(ownership.value, isNull);
    download.complete('a.wav');
    await load;
    expect(a.disposed, isTrue);
    expect(a.source, isNull);
    expect(shared, isNull);
  });
}
