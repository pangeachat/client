import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:livekit_client/livekit_client.dart' show AudioTrack;

import 'package:fluffychat/features/bot_call/bot_call_controller.dart';
import 'package:fluffychat/features/bot_call/bot_call_repo.dart';
import 'package:fluffychat/features/bot_call/live_voice_engine.dart';

/// The bot call's turn-taking (PHASE3-DESIGN section 4): one reply asked for
/// per committed turn, turns and bot lines leave in conversation order, a
/// failed transcription does not hold what follows, and closing sends open
/// replies as cut.
class _FakeEngine extends LiveVoiceEngine {
  final events$ = StreamController<VoiceEvent>.broadcast(sync: true);
  final connection$ = StreamController<VoiceConnection>.broadcast(sync: true);
  int responsesAsked = 0;
  int commits = 0;

  @override
  Future<void> start(NegotiateVoiceCall negotiate) async {
    await negotiate('offer');
  }

  @override
  void send(Map<String, dynamic> event) {
    if (event['type'] == 'response.create') responsesAsked++;
    if (event['type'] == 'input_audio_buffer.commit') commits++;
  }

  void emit(String type, [Map<String, dynamic> data = const {}]) =>
      events$.add(VoiceEvent(type, {'type': type, ...data}));

  @override
  void setMuted(bool muted) {}

  @override
  Future<void> hangUp() async {}

  @override
  Stream<VoiceEvent> get events => events$.stream;

  @override
  Stream<VoiceConnection> get connection => connection$.stream;

  @override
  Future<double?> micLevel() async => null;

  @override
  Future<double?> botLevel() async => null;

  @override
  AudioTrack? get micTrack => null;

  @override
  AudioTrack? get botTrack => null;
}

/// Takes the grant, then fails to connect.
class _FailingEngine extends _FakeEngine {
  @override
  Future<void> start(NegotiateVoiceCall negotiate) async {
    await negotiate('offer');
    throw StateError('WebRTC setup failed');
  }
}

void main() {
  late _FakeEngine engine;
  late List<BotCallItem> sent;
  late BotCallController controller;

  setUp(() async {
    BotCallRefund.reset();
    engine = _FakeEngine();
    sent = [];
    controller = BotCallController(
      engine: engine,
      requestCall: (offer, refund) async => const BotCallGrant(
        answerSdp: 'answer',
        callId: 'call_1',
        ledgerId: 'ledger_1',
        maxSeconds: 300,
      ),
      onItem: sent.add,
      onEnded: (_) {},
    );
    await controller.start();
  });

  // A reply the model gives: created, spoken, done.
  void reply(String id, String text, {String status = 'completed'}) {
    engine.emit('response.created', {
      'response': {'id': id},
    });
    engine.emit('response.output_audio_transcript.done', {
      'response_id': id,
      'transcript': text,
    });
    engine.emit('response.done', {
      'response': {'id': id, 'status': status},
    });
  }

  List<String> described() => [
    for (final item in sent)
      switch (item) {
        BotCallTurn(:final turn, :final body) => 't$turn:$body',
        BotCallLine(:final line, :final text, :final cut) =>
          'b$line:$text${cut ? ' (cut)' : ''}',
      },
  ];

  test('exactly one reply is asked for per committed turn, plus the opener, '
      'one at a time', () {
    engine.emit('session.created');
    expect(engine.responsesAsked, 1);
    engine.emit('input_audio_buffer.committed', {'item_id': 'i1'});
    // Still answering the opener: the turn's reply waits.
    expect(engine.responsesAsked, 1);
    reply('r0', 'Hola');
    expect(engine.responsesAsked, 2);
    // The same item reported again asks for nothing more.
    engine.emit('input_audio_buffer.committed', {'item_id': 'i1'});
    reply('r1', 'Que quieres?');
    expect(engine.responsesAsked, 2);
    engine.emit('input_audio_buffer.committed', {'item_id': 'i2'});
    expect(engine.responsesAsked, 3);
  });

  test('each reply leaves right behind the turn it answers, even when its '
      'transcript is late or the learner already spoke again', () {
    engine.emit('session.created');
    reply('r0', 'Hola');
    engine.emit('input_audio_buffer.committed', {'item_id': 'i1'});
    // The learner speaks again before the reply to the first turn starts.
    engine.emit('input_audio_buffer.committed', {'item_id': 'i2'});
    reply('r1', 'Que quieres?');
    // The reply is done, but its turn has no transcript yet: it waits.
    expect(described(), ['b0:Hola']);
    engine.emit('conversation.item.input_audio_transcription.completed', {
      'item_id': 'i2',
      'transcript': 'Con leche',
    });
    engine.emit('conversation.item.input_audio_transcription.completed', {
      'item_id': 'i1',
      'transcript': 'Un cafe',
    });
    expect(described(), [
      'b0:Hola',
      't0:Un cafe',
      'b1:Que quieres?',
      't1:Con leche',
    ]);
  });

  test('a failed transcription does not hold what follows', () {
    engine.emit('session.created');
    reply('r0', 'Hola');
    engine.emit('input_audio_buffer.committed', {'item_id': 'i1'});
    reply('r1', 'Perdon?');
    engine.emit('input_audio_buffer.committed', {'item_id': 'i2'});
    reply('r2', 'Claro');
    engine.emit('conversation.item.input_audio_transcription.completed', {
      'item_id': 'i2',
      'transcript': 'Un te',
    });
    expect(described(), ['b0:Hola']);
    engine.emit('conversation.item.input_audio_transcription.failed', {
      'item_id': 'i1',
    });
    expect(described(), ['b0:Hola', 'b1:Perdon?', 't1:Un te', 'b2:Claro']);
  });

  test('closing sends an open reply with its text so far, cut, and closes '
      'a turn still waiting for its words', () async {
    engine.emit('session.created');
    reply('r0', 'Hola');
    engine.emit('input_audio_buffer.committed', {'item_id': 'i1'});
    engine.emit('conversation.item.input_audio_transcription.completed', {
      'item_id': 'i1',
      'transcript': 'Un cafe',
    });
    engine.emit('response.created', {
      'response': {'id': 'r1'},
    });
    engine.emit('response.output_audio_transcript.delta', {
      'response_id': 'r1',
      'delta': 'Con le',
    });
    engine.emit('input_audio_buffer.committed', {'item_id': 'i2'});
    await controller.close(BotCallEnd.done);
    expect(described(), ['b0:Hola', 't0:Un cafe', 'b1:Con le (cut)']);
  });

  test('a granted call that fails to connect ends as a drop and is owed '
      'back', () async {
    BotCallRefund.reset();
    final ends = <BotCallEnd>[];
    final failing = BotCallController(
      engine: _FailingEngine(),
      requestCall: (offer, refund) async => const BotCallGrant(
        answerSdp: 'answer',
        callId: 'call_2',
        ledgerId: 'ledger_2',
        maxSeconds: 300,
      ),
      onItem: (_) {},
      onEnded: ends.add,
    );
    await expectLater(failing.start(), throwsStateError);
    expect(ends, [BotCallEnd.drop]);
    expect(BotCallRefund.take(), 'ledger_2');
  });

  // The bot call panel rebuilds its timer text from these ticks (through
  // BotCallSession, which forwards every controller change); voice levels
  // no longer notify anyone. This covers the controller half of that chain.
  test('a live call notifies once a second with no audio at all', () {
    fakeAsync((async) {
      final silent = _FakeEngine();
      final ticking = BotCallController(
        engine: silent,
        requestCall: (offer, refund) async => const BotCallGrant(
          answerSdp: 'answer',
          callId: 'call_2',
          ledgerId: 'ledger_3',
          maxSeconds: 300,
        ),
        onItem: (_) {},
        onEnded: (_) {},
      );
      unawaited(ticking.start());
      async.flushMicrotasks();
      silent.connection$.add(VoiceConnection.connected);
      var notified = 0;
      ticking.addListener(() => notified++);
      async.elapse(const Duration(seconds: 3));
      expect(notified, greaterThanOrEqualTo(3));
      unawaited(ticking.close(BotCallEnd.hangUp));
      async.flushMicrotasks();
      ticking.dispose();
      async.flushMicrotasks();
    });
  });
}
