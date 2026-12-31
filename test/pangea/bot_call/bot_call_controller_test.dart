import 'dart:async';
import 'dart:io';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:livekit_client/livekit_client.dart' show AudioTrack;

import 'package:fluffychat/features/bot_call/bot_call_controller.dart';
import 'package:fluffychat/features/bot_call/bot_call_prompts.dart';
import 'package:fluffychat/features/bot_call/bot_call_repo.dart';
import 'package:fluffychat/features/bot_call/live_voice_engine.dart';
import '../sentry_capture_harness.dart';

/// The bot call's turn-taking (PHASE3-DESIGN section 4): one reply asked for
/// per committed turn, turns and bot lines leave in conversation order, a
/// failed transcription does not hold what follows, and closing sends open
/// replies as cut.
class _FakeEngine extends LiveVoiceEngine {
  final events$ = StreamController<VoiceEvent>.broadcast(sync: true);
  final connection$ = StreamController<VoiceConnection>.broadcast(sync: true);
  int responsesAsked = 0;
  int commits = 0;
  final sentEvents = <Map<String, dynamic>>[];

  /// The microphone levels [micLevel] reads, in turn; null when none left.
  final levels = <double>[];

  @override
  Future<void> start(NegotiateVoiceCall negotiate) async {
    await negotiate('offer');
  }

  @override
  void send(Map<String, dynamic> event) {
    sentEvents.add(event);
    if (event['type'] == 'response.create') responsesAsked++;
    if (event['type'] == 'input_audio_buffer.commit') commits++;
  }

  void emit(String type, [Map<String, dynamic> data = const {}]) =>
      events$.add(VoiceEvent(type, {'type': type, ...data}));

  @override
  void setMuted(bool muted) {}

  bool hungUp = false;

  @override
  Future<void> hangUp() async => hungUp = true;

  @override
  Stream<VoiceEvent> get events => events$.stream;

  @override
  Stream<VoiceConnection> get connection => connection$.stream;

  @override
  Future<double?> micLevel() async =>
      levels.isEmpty ? null : levels.removeAt(0);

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

// These calls answer a turn as soon as it is committed
// (`replyAfterQuiet: Duration.zero`), so they cover order and one reply per
// turn; the hold before a reply has its own tests, at the real two seconds.
void main() {
  late _FakeEngine engine;
  late List<BotCallItem> sent;
  late BotCallController controller;

  setUp(() async {
    BotCallRefund.reset();
    engine = _FakeEngine();
    sent = [];
    controller = BotCallController(
      replyAfterQuiet: Duration.zero,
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
    // Its audio plays to the end, as the server reports over WebRTC.
    engine.emit('output_audio_buffer.stopped', {'response_id': id});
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
      replyAfterQuiet: Duration.zero,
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
        replyAfterQuiet: Duration.zero,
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

  group('help during the call', () {
    Map<String, dynamic> lastCreate() =>
        engine.sentEvents.lastWhere((e) => e['type'] == 'response.create');

    // "Say that again" is the same line again: it is spoken, never posted
    // as a line of its own, and answers no turn.
    test(
      'a repeat says the last finished line again, never cuts one, and leaves '
      'nothing in the session',
      () {
        engine.connection$.add(VoiceConnection.connected);
        engine.emit('session.created', {
          'session': {'instructions': 'You are a waiter.'},
        });
        expect(controller.canRepeat, isFalse, reason: 'no line said yet');
        reply('r0', 'Hola, que desea?');
        expect(controller.canRepeat, isTrue);

        controller.repeatLastLine();
        final create = lastCreate();
        expect(create['event_id'], 'repeat_0');
        // A reader given only the line: the reader's instructions alone (no
        // scene), and the line as its whole context (no conversation).
        expect(create['response'], {
          'instructions': BotCallPrompts.reader,
          'input': BotCallPrompts.readerInput('Hola, que desea?'),
        });
        expect(create['response'].toString(), isNot(contains('waiter')));
        expect(controller.canRepeat, isFalse, reason: 'one repeat at a time');
        reply('rr', 'Hola, que desea?');
        expect(described(), ['b0:Hola, que desea?']);

        // The bot always finishes its line: while a line is said, a repeat
        // is not offered and asks for nothing; once it has played, the
        // repeat is of that finished line.
        engine.emit('input_audio_buffer.committed', {'item_id': 'i1'});
        engine.emit('conversation.item.input_audio_transcription.completed', {
          'item_id': 'i1',
          'transcript': 'Un cafe',
        });
        expect(controller.canRepeat, isFalse, reason: 'a reply is asked for');
        engine.emit('response.created', {
          'response': {'id': 'r1'},
        });
        engine.emit('response.output_audio_transcript.delta', {
          'response_id': 'r1',
          'delta': 'Con leche',
        });
        expect(controller.canRepeat, isFalse, reason: 'a line is being said');
        final asked = engine.responsesAsked;
        controller.repeatLastLine();
        expect(engine.responsesAsked, asked);
        expect(
          engine.sentEvents.where(
            (e) =>
                e['type'] == 'response.cancel' ||
                e['type'] == 'output_audio_buffer.clear',
          ),
          isEmpty,
        );
        engine.emit('response.output_audio_transcript.done', {
          'response_id': 'r1',
          'transcript': 'Con leche?',
        });
        engine.emit('response.done', {
          'response': {'id': 'r1', 'status': 'completed'},
        });
        expect(controller.canRepeat, isFalse, reason: 'still playing');
        engine.emit('output_audio_buffer.stopped', {'response_id': 'r1'});
        expect(controller.canRepeat, isTrue);
        controller.repeatLastLine();
        expect(engine.responsesAsked, asked + 1);
        expect(
          (lastCreate()['response'] as Map)['input'],
          BotCallPrompts.readerInput('Con leche?'),
        );
        reply('rr2', 'Con leche?');
        // The turn and its whole line, nothing for either repeat.
        expect(described(), [
          'b0:Hola, que desea?',
          't0:Un cafe',
          'b1:Con leche?',
        ]);
      },
    );

    // A hint is written beside the conversation: never spoken, never in the
    // session, gone once either side speaks. Its start is told apart from a
    // reply's by order (no reply is asked for until it starts), so it holds
    // whether or not the model echoes its metadata.
    test(
      'a hint shows until the next speech and is never sent or answered',
      () {
        engine.connection$.add(VoiceConnection.connected);
        engine.emit('session.created');
        reply('r0', 'Hola');
        final asked = engine.responsesAsked;

        controller.requestHint();
        final create = lastCreate();
        expect(create['response'], containsPair('conversation', 'none'));
        expect(create['response'], containsPair('output_modalities', ['text']));
        expect(controller.canHint, isFalse, reason: 'one at a time');
        // The learner finishes a turn meanwhile: its reply waits for the
        // hint's start, then is asked for.
        engine.emit('input_audio_buffer.committed', {'item_id': 'i1'});
        expect(engine.responsesAsked, asked + 1);
        engine.emit('response.created', {
          'response': {
            'id': 'h1',
            'metadata': {'kind': 'hint'},
          },
        });
        expect(engine.responsesAsked, asked + 2);
        engine.emit('response.output_text.done', {
          'response_id': 'h1',
          'text': 'Quiero un cafe, por favor.',
        });
        engine.emit('response.done', {
          'response': {'id': 'h1', 'status': 'completed'},
        });
        expect(controller.hint.value, 'Quiero un cafe, por favor.');
        expect(described(), ['b0:Hola']);

        // The learner speaks: the hint goes.
        engine.emit('input_audio_buffer.speech_started');
        expect(controller.hint.value, isNull);
        engine.emit('conversation.item.input_audio_transcription.completed', {
          'item_id': 'i1',
          'transcript': 'Un cafe',
        });
        reply('r1', 'Claro.');

        // Another, its metadata not echoed; the bot's next reply clears it.
        controller.requestHint();
        engine.emit('response.created', {
          'response': {'id': 'h2'},
        });
        engine.emit('response.output_text.done', {
          'response_id': 'h2',
          'text': 'Gracias.',
        });
        engine.emit('response.done', {
          'response': {'id': 'h2', 'status': 'completed'},
        });
        expect(controller.hint.value, 'Gracias.');
        engine.emit('input_audio_buffer.committed', {'item_id': 'i2'});
        engine.emit('conversation.item.input_audio_transcription.completed', {
          'item_id': 'i2',
          'transcript': 'Nada mas',
        });
        reply('r2', 'Adios.');
        expect(controller.hint.value, isNull);
        // Only turns and the bot's lines: no hint, every turn answered.
        expect(described(), [
          'b0:Hola',
          't0:Un cafe',
          'b1:Claro.',
          't1:Nada mas',
          'b2:Adios.',
        ]);
        expect(engine.responsesAsked, asked + 4);
      },
    );
  });

  // Nearly out of time, the next reply closes the scene: once.
  // Without the scene's instructions a reply's own would replace them, so
  // the wrap-up is skipped rather than lose the bot's role.
  for (final scene in ['Scene.', null]) {
    test('the wrap-up instruction goes with exactly one reply, once under 30 s '
        'are left (scene ${scene == null ? 'unknown' : 'known'})', () async {
      final clocked = _FakeEngine();
      var now = DateTime(2026, 12, 7, 12);
      final timed = BotCallController(
        replyAfterQuiet: Duration.zero,
        engine: clocked,
        requestCall: (offer, refund) async => const BotCallGrant(
          answerSdp: 'answer',
          callId: 'call_2',
          ledgerId: 'ledger_2',
          maxSeconds: 300,
        ),
        onItem: (_) {},
        onEnded: (_) {},
        now: () => now,
      );
      await timed.start();
      clocked.connection$.add(VoiceConnection.connected);
      clocked.emit('session.created', {
        if (scene != null) 'session': {'instructions': scene},
      });
      List<Map<String, dynamic>> creates() => [
        for (final e in clocked.sentEvents)
          if (e['type'] == 'response.create') e,
      ];
      void answer(String id) {
        clocked.emit('response.created', {
          'response': {'id': id},
        });
        clocked.emit('response.done', {
          'response': {'id': id, 'status': 'completed'},
        });
        clocked.emit('output_audio_buffer.stopped', {'response_id': id});
      }

      answer('r0');
      clocked.emit('input_audio_buffer.committed', {'item_id': 'i1'});
      answer('r1');
      now = now.add(const Duration(minutes: 4, seconds: 31));
      clocked.emit('input_audio_buffer.committed', {'item_id': 'i2'});
      answer('r2');
      clocked.emit('input_audio_buffer.committed', {'item_id': 'i3'});
      answer('r3');
      final instructed = [
        for (final c in creates()) (c['response'] as Map?)?['instructions'],
      ];
      expect(instructed, [
        null,
        null,
        scene == null
            ? isNull
            : allOf(startsWith('Scene.'), contains('close the scene')),
        null,
      ]);
      await timed.close(BotCallEnd.hangUp);
      timed.dispose();
    });
  }

  // Real speech over the bot stops it; a short sound does not. The bot's
  // line otherwise plays to its end before the next reply is asked for.
  group('talking over the bot', () {
    test('a turn begun before the line and committed during it does not cut '
        'the line and is answered once it has played', () {
      engine.connection$.add(VoiceConnection.connected);
      engine.emit('session.created');
      engine.emit('response.created', {
        'response': {'id': 'r0'},
      });
      engine.emit('input_audio_buffer.committed', {'item_id': 'i1'});
      engine.emit('conversation.item.input_audio_transcription.completed', {
        'item_id': 'i1',
        'transcript': 'No.',
      });
      engine.emit('response.output_audio_transcript.done', {
        'response_id': 'r0',
        'transcript': 'Hola, bienvenido a la casa.',
      });
      engine.emit('response.done', {
        'response': {'id': 'r0', 'status': 'completed'},
      });
      // Generated, still playing: no reply asked for, nothing cancelled.
      expect(engine.responsesAsked, 1);
      expect(
        engine.sentEvents.where(
          (e) =>
              e['type'] == 'response.cancel' ||
              e['type'] == 'output_audio_buffer.clear',
        ),
        isEmpty,
      );
      engine.emit('output_audio_buffer.stopped', {'response_id': 'r0'});
      expect(engine.responsesAsked, 2);
      expect(described(), ['b0:Hola, bienvenido a la casa.', 't0:No.']);
    });

    test('speech over the line that goes on past the threshold stops it, '
        'the line leaves cut, and the speech is a turn with one reply', () {
      fakeAsync((async) {
        final e = _FakeEngine();
        final items = <BotCallItem>[];
        final c = BotCallController(
          replyAfterQuiet: Duration.zero,
          engine: e,
          requestCall: (offer, refund) async => const BotCallGrant(
            answerSdp: 'answer',
            callId: 'call_7',
            ledgerId: 'ledger_7',
            maxSeconds: 300,
          ),
          onItem: items.add,
          onEnded: (_) {},
        );
        unawaited(c.start());
        async.flushMicrotasks();
        e.connection$.add(VoiceConnection.connected);
        e.emit('session.created');
        e.emit('response.created', {
          'response': {'id': 'r0'},
        });
        e.emit('response.output_audio_transcript.delta', {
          'response_id': 'r0',
          'delta': 'Hola, bienvenido a',
        });
        e.emit('input_audio_buffer.speech_started', {'item_id': 's1'});
        async.elapse(
          BotCallController.interruptAfter - const Duration(milliseconds: 1),
        );
        expect(
          e.sentEvents.where((x) => x['type'] == 'response.cancel'),
          isEmpty,
          reason: 'not yet',
        );
        async.elapse(const Duration(milliseconds: 2));
        expect(
          e.sentEvents
              .where(
                (x) =>
                    x['type'] == 'response.cancel' ||
                    x['type'] == 'output_audio_buffer.clear',
              )
              .toList(),
          [
            {'type': 'response.cancel', 'response_id': 'r0'},
            {'type': 'output_audio_buffer.clear'},
          ],
        );
        e.emit('response.done', {
          'response': {'id': 'r0', 'status': 'cancelled'},
        });
        e.emit('output_audio_buffer.cleared', {'response_id': 'r0'});
        e.emit('input_audio_buffer.speech_stopped', {'item_id': 's1'});
        e.emit('input_audio_buffer.committed', {'item_id': 's1'});
        e.emit('conversation.item.input_audio_transcription.completed', {
          'item_id': 's1',
          'transcript': 'Perdone, una pregunta',
        });
        // The opener, then exactly one reply, to the turn.
        expect(e.responsesAsked, 2);
        expect(
          e.sentEvents.where((x) => x['type'] == 'conversation.item.delete'),
          isEmpty,
        );
        expect(
          [
            for (final item in items)
              switch (item) {
                BotCallTurn(:final body) => 't:$body',
                BotCallLine(:final text, :final cut) =>
                  'b:$text${cut ? ' (cut)' : ''}',
              },
          ],
          ['b:Hola, bienvenido a (cut)', 't:Perdone, una pregunta'],
        );
        unawaited(c.close(BotCallEnd.hangUp));
        async.flushMicrotasks();
        c.dispose();
        async.flushMicrotasks();
      });
    });

    test('a short sound over the line does not stop it, starts no turn and '
        'is deleted from the conversation', () {
      fakeAsync((async) {
        final e = _FakeEngine();
        final items = <BotCallItem>[];
        final c = BotCallController(
          replyAfterQuiet: Duration.zero,
          engine: e,
          requestCall: (offer, refund) async => const BotCallGrant(
            answerSdp: 'answer',
            callId: 'call_8',
            ledgerId: 'ledger_8',
            maxSeconds: 300,
          ),
          onItem: items.add,
          onEnded: (_) {},
        );
        unawaited(c.start());
        async.flushMicrotasks();
        e.connection$.add(VoiceConnection.connected);
        e.emit('session.created');
        e.emit('response.created', {
          'response': {'id': 'r0'},
        });
        e.emit('input_audio_buffer.speech_started', {'item_id': 'mm'});
        async.elapse(const Duration(milliseconds: 300));
        e.emit('input_audio_buffer.speech_stopped', {'item_id': 'mm'});
        e.emit('input_audio_buffer.committed', {'item_id': 'mm'});
        async.elapse(BotCallController.interruptAfter);
        e.emit('response.output_audio_transcript.done', {
          'response_id': 'r0',
          'transcript': 'Hola.',
        });
        e.emit('response.done', {
          'response': {'id': 'r0', 'status': 'completed'},
        });
        e.emit('output_audio_buffer.stopped', {'response_id': 'r0'});
        expect(
          e.sentEvents.where(
            (x) =>
                x['type'] == 'response.cancel' ||
                x['type'] == 'output_audio_buffer.clear',
          ),
          isEmpty,
        );
        expect(e.responsesAsked, 1, reason: 'no reply to it');
        expect(
          e.sentEvents.where((x) => x['type'] == 'conversation.item.delete'),
          [
            {'type': 'conversation.item.delete', 'item_id': 'mm'},
          ],
        );
        expect(items, hasLength(1));
        expect((items.single as BotCallLine).cut, isFalse);
        unawaited(c.close(BotCallEnd.hangUp));
        async.flushMicrotasks();
        c.dispose();
        async.flushMicrotasks();
      });
    });

    test(
      'a line whose end is never reported counts as played after a bound',
      () {
        fakeAsync((async) {
          final quiet = _FakeEngine();
          final c = BotCallController(
            replyAfterQuiet: Duration.zero,
            engine: quiet,
            requestCall: (offer, refund) async => const BotCallGrant(
              answerSdp: 'answer',
              callId: 'call_5',
              ledgerId: 'ledger_5',
              maxSeconds: 300,
            ),
            onItem: (_) {},
            onEnded: (_) {},
          );
          unawaited(c.start());
          async.flushMicrotasks();
          quiet.connection$.add(VoiceConnection.connected);
          quiet.emit('session.created');
          quiet.emit('response.created', {
            'response': {'id': 'r0'},
          });
          quiet.emit('input_audio_buffer.committed', {'item_id': 'i1'});
          quiet.emit('response.output_audio_transcript.done', {
            'response_id': 'r0',
            'transcript': 'Hola.',
          });
          quiet.emit('response.done', {
            'response': {'id': 'r0', 'status': 'completed'},
          });
          async.elapse(
            BotCallController.playBoundFor('Hola.') -
                const Duration(milliseconds: 1),
          );
          expect(quiet.responsesAsked, 1);
          async.elapse(const Duration(milliseconds: 2));
          expect(quiet.responsesAsked, 2);
          unawaited(c.close(BotCallEnd.hangUp));
          async.flushMicrotasks();
          c.dispose();
          async.flushMicrotasks();
        });
      },
    );

    test('hanging up stops the bot at once, its line cut', () async {
      engine.connection$.add(VoiceConnection.connected);
      engine.emit('session.created');
      engine.emit('response.created', {
        'response': {'id': 'r0'},
      });
      engine.emit('response.output_audio_transcript.delta', {
        'response_id': 'r0',
        'delta': 'Hola, bienvenido',
      });
      // Generated in full, still playing when the learner hangs up.
      engine.emit('response.done', {
        'response': {'id': 'r0', 'status': 'completed'},
      });
      expect(described(), isEmpty, reason: 'it leaves once played');
      await controller.close(BotCallEnd.hangUp);
      expect(engine.hungUp, isTrue);
      expect(described(), ['b0:Hola, bienvenido (cut)']);
    });

    // The microphone always reaches the model, the bot's line or not: the
    // app decides what is an interruption.
    test('the microphone is never taken off the connection', () {
      final engine = File(
        'lib/features/bot_call/openai_realtime_webrtc_engine.dart',
      ).readAsStringSync();
      expect(engine.contains('replaceTrack'), isFalse);
    });
  });

  // A hint that never starts must not hold the learner's turn.
  test('a hint that never starts is given up on and replies flow; its late '
      'start is ignored', () {
    fakeAsync((async) {
      final e = _FakeEngine();
      final c = BotCallController(
        replyAfterQuiet: Duration.zero,
        engine: e,
        requestCall: (offer, refund) async => const BotCallGrant(
          answerSdp: 'answer',
          callId: 'call_6',
          ledgerId: 'ledger_6',
          maxSeconds: 300,
        ),
        onItem: (_) {},
        onEnded: (_) {},
      );
      unawaited(c.start());
      async.flushMicrotasks();
      e.connection$.add(VoiceConnection.connected);
      e.emit('session.created');
      e.emit('response.created', {
        'response': {'id': 'r0'},
      });
      e.emit('response.done', {
        'response': {'id': 'r0', 'status': 'completed'},
      });
      e.emit('output_audio_buffer.stopped', {'response_id': 'r0'});
      c.requestHint();
      e.emit('input_audio_buffer.committed', {'item_id': 'i1'});
      expect(e.responsesAsked, 2, reason: 'held while the hint starts');
      async.elapse(BotCallController.hintStartWithin);
      expect(c.hintPending, isFalse);
      expect(e.responsesAsked, 3, reason: 'the turn is answered');
      // The hint starts late, saying so: it takes no reply's place.
      e.emit('response.created', {
        'response': {
          'id': 'late',
          'metadata': {'kind': 'hint'},
        },
      });
      e.emit('response.created', {
        'response': {'id': 'r1'},
      });
      e.emit('response.output_audio_transcript.done', {
        'response_id': 'r1',
        'transcript': 'Claro.',
      });
      e.emit('response.done', {
        'response': {'id': 'r1', 'status': 'completed'},
      });
      expect(c.canRepeat, isFalse, reason: 'r1 is playing');
      e.emit('output_audio_buffer.stopped', {'response_id': 'r1'});
      expect(c.canRepeat, isTrue);
      unawaited(c.close(BotCallEnd.hangUp));
      async.flushMicrotasks();
      c.dispose();
      async.flushMicrotasks();
    });
  });

  // Run 30's opener, in the real order its events came (trace.json,
  // response resp_EsiLHeTackOQk8vz49Xox): one content part, its transcript
  // in deltas then done, four paragraphs. The line posted is all of it.
  test('a reply of several paragraphs is posted whole, as one line', () {
    const opener =
        'Alright, hello there. Welcome to Gallagher\'s. Here’s the '
        'menu—take a look at the boxty options.\n\nDo you want a '
        'vegetarian boxty?\n\nOur special is on the menu too, and the price '
        'is on there, but I can check if you’re not sure.\n\nWhen '
        'you’re ready, say your order—one boxty and one drink, '
        'yeah?';
    const id = 'resp_EsiLHeTackOQk8vz49Xox';
    engine.connection$.add(VoiceConnection.connected);
    engine.emit('session.created');
    engine.emit('session.updated');
    engine.emit('response.created', {
      'response': {
        'id': id,
        'status': 'in_progress',
        'metadata': null,
        'conversation_id': 'conv_EsiLGY1dhillUVg3rFlGO',
        'output_modalities': ['audio'],
      },
    });
    engine.emit('response.output_item.added');
    engine.emit('conversation.item.added');
    engine.emit('response.content_part.added');
    engine.emit('output_audio_buffer.started', {'response_id': id});
    // The transcript arrives in small deltas, blank lines among them.
    for (var i = 0; i < opener.length; i += 7) {
      engine.emit('response.output_audio_transcript.delta', {
        'response_id': id,
        'delta': opener.substring(
          i,
          i + 7 > opener.length ? opener.length : i + 7,
        ),
      });
    }
    engine.emit('response.output_audio.done');
    engine.emit('response.output_audio_transcript.done', {
      'response_id': id,
      'transcript': opener,
    });
    engine.emit('response.content_part.done');
    engine.emit('conversation.item.done');
    engine.emit('response.output_item.done');
    engine.emit('response.done', {
      'response': {
        'id': id,
        'status': 'completed',
        'metadata': null,
        'conversation_id': 'conv_EsiLGY1dhillUVg3rFlGO',
        'output_modalities': ['audio'],
      },
    });
    engine.emit('rate_limits.updated');
    engine.emit('output_audio_buffer.stopped', {'response_id': id});
    expect(sent, hasLength(1));
    expect((sent.single as BotCallLine).text, opener);
  });

  // The bot's spoken time is what the learner listened to: each line from
  // when its audio started to where it stopped, a line talked over to the
  // moment the app stopped it, a line
  // still playing at hang-up to the hang-up, and a reply that failed before
  // any audio not at all.
  test(
    'the bot\'s spoken time sums each line\'s audio to where it stopped',
    () async {
      final clocked = _FakeEngine();
      var ms = 0;
      final timed = BotCallController(
        replyAfterQuiet: Duration.zero,
        engine: clocked,
        requestCall: (offer, refund) async => const BotCallGrant(
          answerSdp: 'answer',
          callId: 'call_3',
          ledgerId: 'ledger_3',
          maxSeconds: 300,
        ),
        onItem: (_) {},
        onEnded: (_) {},
        nowMs: () => ms,
      );
      await timed.start();
      clocked.connection$.add(VoiceConnection.connected);
      clocked.emit('session.created');
      void line(String id, {required int created, required int started}) {
        ms = created;
        clocked.emit('response.created', {
          'response': {'id': id},
        });
        ms = started;
        clocked.emit('output_audio_buffer.started', {'response_id': id});
        clocked.emit('response.done', {
          'response': {'id': id, 'status': 'completed'},
        });
      }

      void turn(String item) {
        clocked.emit('input_audio_buffer.committed', {'item_id': item});
        clocked.emit('conversation.item.input_audio_transcription.completed', {
          'item_id': item,
          'transcript': 'Hola',
        });
      }

      // Played to its end: audio 1.2 s to 3.0 s.
      line('r0', created: 1000, started: 1200);
      ms = 3000;
      clocked.emit('output_audio_buffer.stopped', {'response_id': 'r0'});
      // Talked over: audio 4.2 s to 5.0 s, the moment the app stops it; the
      // server's answers to the stop come after and change nothing.
      turn('i1');
      line('r1', created: 4000, started: 4200);
      ms = 4300;
      clocked.emit('input_audio_buffer.speech_started', {'item_id': 'i2'});
      ms = 5000;
      await Future<void>.delayed(
        BotCallController.interruptAfter + const Duration(milliseconds: 100),
      );
      expect(
        clocked.sentEvents.map((e) => e['type']),
        contains('output_audio_buffer.clear'),
      );
      ms = 5200;
      clocked.emit('response.done', {
        'response': {'id': 'r1', 'status': 'cancelled'},
      });
      ms = 5500;
      clocked.emit('output_audio_buffer.cleared', {'response_id': 'r1'});
      // The speech that stopped it is a turn; its reply fails before any
      // audio: nothing.
      turn('i2');
      ms = 5600;
      clocked.emit('response.created', {
        'response': {'id': 'r2'},
      });
      ms = 5900;
      clocked.emit('response.done', {
        'response': {'id': 'r2', 'status': 'failed'},
      });
      // Still playing at hang-up: audio 6.2 s to 7.0 s.
      turn('i3');
      line('r3', created: 6000, started: 6200);
      ms = 7000;
      await timed.close(BotCallEnd.hangUp);
      // A late "cleared" for the line cut at hang-up changes nothing.
      ms = 9000;
      clocked.emit('output_audio_buffer.cleared', {'response_id': 'r3'});
      expect(timed.botSpokenTime, const Duration(milliseconds: 3400));
    },
  );

  // Run 32 (trace.json, t 16.5 to 21.1, response resp_EsjoxBxz48ihrysrG2pA6):
  // one response spoke TWO output items, each with its own transcript.done,
  // and the learner cut in while the first was still playing. Recorded
  // events in their real order; synthesised: the opener before it, the turn's
  // transcript text and the transcription's item id (both absent from the
  // trace). No deltas: the trace has none and this path needs none.
  test('a reply spoken as two items is posted whole, both parts in order', () {
    const id = 'resp_EsjoxBxz48ihrysrG2pA6';
    const first =
        'Nice, let’s get you set up for lunch. I’ll ask a quick question '
        'about the menu.';
    const second =
        'Here’s the menu—have a look and see which boxty you fancy. If you '
        'want a vegetarian one, that’s a good place to start.';
    engine.connection$.add(VoiceConnection.connected);
    engine.emit('session.created');
    reply('r0', 'Hello, welcome in.');
    engine.emit('input_audio_buffer.speech_stopped', {
      'item_id': 'item_EsjotOZawcCg9810TsW0x',
      'audio_end_ms': 15300,
    });
    engine.emit('input_audio_buffer.committed', {
      'item_id': 'item_EsjotOZawcCg9810TsW0x',
    });
    engine.emit('conversation.item.added', {
      'item': {'id': 'item_EsjotOZawcCg9810TsW0x', 'role': 'user'},
    });
    engine.emit('conversation.item.done', {
      'item': {'id': 'item_EsjotOZawcCg9810TsW0x', 'role': 'user'},
    });
    engine.emit('response.created', {
      'response': {
        'id': id,
        'status': 'in_progress',
        'metadata': null,
        'conversation_id': 'conv_EsjohRdE5HEVFnKf4V5PM',
        'output_modalities': ['audio'],
      },
    });
    engine.emit('conversation.item.input_audio_transcription.completed', {
      'item_id': 'item_EsjotOZawcCg9810TsW0x',
      'transcript': 'Hi, I would like some lunch.',
    });
    engine.emit('response.output_item.added');
    engine.emit('conversation.item.added', {
      'item': {'id': 'item_EsjoxQzElHDVvbrYiUBNj', 'role': 'assistant'},
    });
    engine.emit('response.content_part.added');
    engine.emit('output_audio_buffer.started', {'response_id': id});
    engine.emit('response.output_item.added');
    engine.emit('conversation.item.added', {
      'item': {'id': 'item_Esjoyl7x2mz8Tcup8QF6V', 'role': 'assistant'},
    });
    engine.emit('response.content_part.added');
    engine.emit('response.output_audio.done');
    engine.emit('response.output_audio_transcript.done', {
      'transcript': first,
      'item_id': 'item_EsjoxQzElHDVvbrYiUBNj',
      'response_id': id,
    });
    engine.emit('response.content_part.done');
    engine.emit('conversation.item.done');
    engine.emit('response.output_item.done');
    engine.emit('response.output_audio.done');
    engine.emit('response.output_audio_transcript.done', {
      'transcript': second,
      'item_id': 'item_Esjoyl7x2mz8Tcup8QF6V',
      'response_id': id,
    });
    engine.emit('response.content_part.done');
    engine.emit('conversation.item.done');
    engine.emit('response.output_item.done');
    engine.emit('response.done', {
      'response': {
        'id': id,
        'status': 'completed',
        'metadata': null,
        'conversation_id': 'conv_EsjohRdE5HEVFnKf4V5PM',
        'output_modalities': ['audio'],
      },
    });
    engine.emit('rate_limits.updated');
    engine.emit('input_audio_buffer.speech_started', {
      'item_id': 'item_Esjp1neLbj56hg61jR6MB',
      'audio_start_ms': 19308,
    });
    engine.emit('output_audio_buffer.cleared', {'response_id': id});
    final line = sent.whereType<BotCallLine>().last;
    expect(line.text, '$first $second');
    expect(line.cut, isTrue);
  });

  // What a call used goes to the cost table once it ends, summed over every
  // response, without ever holding up the end.
  group('usage', () {
    late _FakeEngine usageEngine;
    late List<Map<String, Object?>> posted;
    late List<BotCallEnd> ends;
    late DateTime clock;

    BotCallController usageController({
      _FakeEngine? on,
      Future<void> Function(Map<String, Object?> body)? post,
    }) {
      usageEngine = on ?? _FakeEngine();
      return BotCallController(
        replyAfterQuiet: Duration.zero,
        engine: usageEngine,
        requestCall: (offer, refund) async => const BotCallGrant(
          answerSdp: 'answer',
          callId: 'call_u',
          ledgerId: 'ledger_u',
          maxSeconds: 300,
        ),
        onItem: (_) {},
        onEnded: ends.add,
        now: () => clock,
        postUsage:
            post ??
            (body) async {
              posted.add(body);
            },
      );
    }

    // One response.done as the wire carries it (run 40), usage under
    // `response.usage`.
    Map<String, dynamic> usage({
      int textIn = 0,
      int audioIn = 0,
      int textCached = 0,
      int audioCached = 0,
      int textOut = 0,
      int audioOut = 0,
    }) => {
      'total_tokens': 1,
      'input_token_details': {
        'text_tokens': textIn,
        'audio_tokens': audioIn,
        'cached_tokens_details': {
          'text_tokens': textCached,
          'audio_tokens': audioCached,
        },
      },
      'output_token_details': {
        'text_tokens': textOut,
        'audio_tokens': audioOut,
        'reasoning_tokens': 56,
      },
    };

    setUp(() {
      posted = [];
      ends = [];
      clock = DateTime.utc(2026, 12, 8, 12);
    });

    test('every response, a hint and a malformed usage included, adds up to '
        'one post at the end', () async {
      final c = usageController();
      await c.start();
      usageEngine.connection$.add(VoiceConnection.connected);
      usageEngine.emit('session.created');
      usageEngine.emit('response.created', {
        'response': {'id': 'r0'},
      });
      usageEngine.emit('response.done', {
        'response': {
          'id': 'r0',
          'status': 'completed',
          'usage': usage(textIn: 449, textOut: 115, audioOut: 161),
        },
      });
      usageEngine.emit('output_audio_buffer.stopped', {'response_id': 'r0'});

      c.requestHint();
      usageEngine.emit('response.created', {
        'response': {
          'id': 'h1',
          'metadata': {'kind': 'hint'},
        },
      });
      usageEngine.emit('response.output_text.done', {
        'response_id': 'h1',
        'text': 'Quiero un cafe.',
      });
      usageEngine.emit('response.done', {
        'response': {
          'id': 'h1',
          'status': 'completed',
          'usage': usage(textIn: 472, audioIn: 37, textCached: 448, textOut: 9),
        },
      });

      // Malformed: a string where a count goes, and a usage that is not a
      // map; neither throws, and the second is not a reply that used tokens.
      usageEngine.emit('response.done', {
        'response': {
          'id': 'x1',
          'status': 'completed',
          'usage': {
            'input_token_details': {'text_tokens': 'many', 'audio_tokens': 5},
            'output_token_details': null,
          },
        },
      });
      usageEngine.emit('response.done', {
        'response': {'id': 'x2', 'status': 'failed', 'usage': 'none'},
      });
      expect(posted, isEmpty, reason: 'nothing is sent before the end');

      clock = clock.add(const Duration(seconds: 42));
      await c.close(BotCallEnd.hangUp);
      await c.close(BotCallEnd.drop);
      await pumpEventQueue();

      expect(posted, [
        {
          'call_id': 'call_u',
          'seconds': 42,
          'replies': 3,
          'text_in': 921,
          'text_in_cached': 448,
          'audio_in': 42,
          'audio_in_cached': 0,
          'text_out': 124,
          'audio_out': 161,
        },
      ]);
    });

    test('a failing post does not hold up or break the end', () async {
      final c = usageController(
        post: (_) => Future<void>.error(StateError('choreo is down')),
      );
      await c.start();
      usageEngine.connection$.add(VoiceConnection.connected);
      usageEngine.emit('response.done', {
        'response': {
          'id': 'r0',
          'status': 'completed',
          'usage': usage(textIn: 1),
        },
      });
      await c.close(BotCallEnd.hangUp);
      await pumpEventQueue();
      expect(ends, [BotCallEnd.hangUp]);
      expect(usageEngine.hungUp, isTrue);
    });

    test('a call that never connected posts nothing', () async {
      final c = usageController();
      await c.start();
      usageEngine.emit('response.done', {
        'response': {
          'id': 'r0',
          'status': 'completed',
          'usage': usage(textIn: 9),
        },
      });
      await c.close(BotCallEnd.hangUp);
      await pumpEventQueue();
      expect(ends, [BotCallEnd.drop]);
      expect(posted, isEmpty);
    });
  });

  group('voice model errors', () {
    late SentryCaptureHarness sentry;

    setUp(() async {
      sentry = SentryCaptureHarness();
      await sentry.init();
    });

    tearDown(() => sentry.close());

    // CLIENT-F9J: the reply finished while the cancel for it was on its way.
    test(
      'a cancel that arrived after its reply ended is not reported',
      () async {
        await sentry.expectNoReport(
          () => engine.emit('error', {
            'error': {'code': 'response_cancel_not_active'},
          }),
        );
      },
    );

    test('any other error the model reports is reported', () async {
      final event = await sentry.capture(
        () => engine.emit('error', {
          'error': {'code': 'server_error'},
        }),
      );
      expect('${event.throwable}', contains('Voice model error'));
    });
  });

  group('the reply waits for the learner to finish', () {
    // A connected call at the real two-second hold, its opener played out,
    // on a clock fake_async moves.
    void withCall(
      void Function(FakeAsync async, _FakeEngine e, List<BotCallItem> items)
      body, {
      bool openerPlayed = true,
    }) {
      fakeAsync((async) {
        final start = DateTime(2026, 12, 30);
        final e = _FakeEngine();
        final items = <BotCallItem>[];
        final c = BotCallController(
          engine: e,
          requestCall: (offer, refund) async => const BotCallGrant(
            answerSdp: 'answer',
            callId: 'call_h',
            ledgerId: 'ledger_h',
            maxSeconds: 300,
          ),
          onItem: items.add,
          onEnded: (_) {},
          now: () => start.add(async.elapsed),
        );
        unawaited(c.start());
        async.flushMicrotasks();
        e.connection$.add(VoiceConnection.connected);
        e.emit('session.created');
        if (openerPlayed) {
          e.emit('response.created', {
            'response': {'id': 'r0'},
          });
          e.emit('response.output_audio_transcript.done', {
            'response_id': 'r0',
            'transcript': 'Hola',
          });
          e.emit('response.done', {
            'response': {'id': 'r0', 'status': 'completed'},
          });
          e.emit('output_audio_buffer.stopped', {'response_id': 'r0'});
        }
        expect(e.responsesAsked, 1);
        body(async, e, items);
        unawaited(c.close(BotCallEnd.hangUp));
        async.flushMicrotasks();
        c.dispose();
        async.flushMicrotasks();
      });
    }

    test('a turn the model ends at a pause is answered only after two '
        'seconds of quiet', () {
      withCall((async, e, items) {
        e.emit('input_audio_buffer.speech_started', {'item_id': 'i1'});
        async.elapse(const Duration(seconds: 1));
        e.emit('input_audio_buffer.speech_stopped', {'item_id': 'i1'});
        // The model's detection ends the turn half a second into the pause.
        async.elapse(const Duration(milliseconds: 500));
        e.emit('input_audio_buffer.committed', {'item_id': 'i1'});
        async.elapse(const Duration(milliseconds: 1400));
        expect(e.responsesAsked, 1, reason: 'still within the two seconds');
        async.elapse(const Duration(milliseconds: 100));
        expect(e.responsesAsked, 2);
      });
    });

    test('speech resumed within the hold joins the same reply: one reply, '
        'after the learner finishes, behind both turns', () {
      withCall((async, e, items) {
        e.emit('input_audio_buffer.speech_started', {'item_id': 'i1'});
        e.emit('input_audio_buffer.speech_stopped', {'item_id': 'i1'});
        e.emit('input_audio_buffer.committed', {'item_id': 'i1'});
        e.emit('conversation.item.input_audio_transcription.completed', {
          'item_id': 'i1',
          'transcript': 'Quiero',
        });
        async.elapse(const Duration(milliseconds: 1500));
        // The learner goes on after a thinking pause.
        e.emit('input_audio_buffer.speech_started', {'item_id': 'i2'});
        async.elapse(const Duration(seconds: 2));
        expect(e.responsesAsked, 1, reason: 'still speaking');
        e.emit('input_audio_buffer.speech_stopped', {'item_id': 'i2'});
        e.emit('input_audio_buffer.committed', {'item_id': 'i2'});
        e.emit('conversation.item.input_audio_transcription.completed', {
          'item_id': 'i2',
          'transcript': 'un cafe, por favor',
        });
        async.elapse(const Duration(milliseconds: 1900));
        expect(e.responsesAsked, 1, reason: 'within two seconds of the end');
        async.elapse(const Duration(milliseconds: 100));
        expect(e.responsesAsked, 2);
        e.emit('response.created', {
          'response': {'id': 'r1'},
        });
        e.emit('response.output_audio_transcript.done', {
          'response_id': 'r1',
          'transcript': 'Claro',
        });
        e.emit('response.done', {
          'response': {'id': 'r1', 'status': 'completed'},
        });
        e.emit('output_audio_buffer.stopped', {'response_id': 'r1'});
        async.elapse(const Duration(seconds: 5));
        expect(e.responsesAsked, 2, reason: 'one reply for both turns');
        expect(
          [
            for (final item in items)
              switch (item) {
                BotCallTurn(:final turn, :final body) => 't$turn:$body',
                BotCallLine(:final line, :final text) => 'b$line:$text',
              },
          ],
          ['b0:Hola', 't0:Quiero', 't1:un cafe, por favor', 'b1:Claro'],
        );
      });
    });

    test('a turn the silence timer ends is answered at once: its quiet is '
        'already counted', () {
      withCall((async, e, items) {
        e.emit('input_audio_buffer.speech_started', {'item_id': 'i1'});
        e.levels.addAll([0.3, ...List.filled(25, 0.0)]);
        async.elapse(const Duration(milliseconds: 2200));
        expect(e.commits, 1);
        e.emit('input_audio_buffer.committed', {'item_id': 'i1'});
        expect(e.responsesAsked, 2);
      });
    });

    test('resumed speech the model commits as nothing still lets the held '
        'reply go', () {
      withCall((async, e, items) {
        e.emit('input_audio_buffer.speech_started', {'item_id': 'i1'});
        e.emit('input_audio_buffer.speech_stopped', {'item_id': 'i1'});
        e.emit('input_audio_buffer.committed', {'item_id': 'i1'});
        async.elapse(const Duration(seconds: 1));
        e.emit('input_audio_buffer.speech_started', {'item_id': 'i2'});
        e.levels.addAll(List.filled(25, 0.0));
        async.elapse(const Duration(milliseconds: 2200));
        expect(e.commits, 1);
        e.emit('error', {
          'error': {'code': 'input_audio_buffer_commit_empty'},
        });
        expect(e.responsesAsked, 2);
      });
    });

    test('a reply let go behind a playing line is taken back when the '
        'learner talks over that line, and goes once they finish', () {
      withCall(openerPlayed: false, (async, e, items) {
        // The learner starts before the opener plays and finishes during it.
        e.emit('input_audio_buffer.speech_started', {'item_id': 'i1'});
        e.emit('response.created', {
          'response': {'id': 'r0'},
        });
        e.emit('input_audio_buffer.speech_stopped', {'item_id': 'i1'});
        e.emit('input_audio_buffer.committed', {'item_id': 'i1'});
        // The hold ends while the opener still plays: the reply waits.
        async.elapse(const Duration(milliseconds: 2100));
        expect(e.responsesAsked, 1);
        // They talk over the opener, long enough to stop it.
        e.emit('input_audio_buffer.speech_started', {'item_id': 'i2'});
        async.elapse(
          BotCallController.interruptAfter + const Duration(milliseconds: 50),
        );
        e.emit('response.done', {
          'response': {'id': 'r0', 'status': 'cancelled'},
        });
        e.emit('output_audio_buffer.cleared', {'response_id': 'r0'});
        expect(e.responsesAsked, 1, reason: 'the learner is still speaking');
        e.emit('input_audio_buffer.speech_stopped', {'item_id': 'i2'});
        e.emit('input_audio_buffer.committed', {'item_id': 'i2'});
        async.elapse(const Duration(milliseconds: 1900));
        expect(e.responsesAsked, 1);
        async.elapse(const Duration(milliseconds: 100));
        expect(e.responsesAsked, 2);
        e.emit('response.created', {
          'response': {'id': 'r1'},
        });
        e.emit('response.done', {
          'response': {'id': 'r1', 'status': 'completed'},
        });
        e.emit('output_audio_buffer.stopped', {'response_id': 'r1'});
        async.elapse(const Duration(seconds: 5));
        expect(e.responsesAsked, 2, reason: 'one reply for both turns');
      });
    });

    test('a hold that ends while the connection is down waits for it to '
        'come back', () {
      withCall((async, e, items) {
        e.emit('input_audio_buffer.speech_started', {'item_id': 'i1'});
        e.emit('input_audio_buffer.speech_stopped', {'item_id': 'i1'});
        e.emit('input_audio_buffer.committed', {'item_id': 'i1'});
        e.connection$.add(VoiceConnection.interrupted);
        async.elapse(const Duration(milliseconds: 2500));
        expect(e.responsesAsked, 1);
        e.connection$.add(VoiceConnection.connected);
        expect(e.responsesAsked, 2);
      });
    });

    test('a reply already waiting behind a line is not asked for while the '
        'connection is down, and goes when it is back', () {
      withCall(openerPlayed: false, (async, e, items) {
        e.emit('input_audio_buffer.speech_started', {'item_id': 'i1'});
        e.emit('response.created', {
          'response': {'id': 'r0'},
        });
        e.emit('input_audio_buffer.speech_stopped', {'item_id': 'i1'});
        e.emit('input_audio_buffer.committed', {'item_id': 'i1'});
        async.elapse(const Duration(milliseconds: 2100));
        // Let go behind the opener; then the connection drops and the
        // opener's end arrives.
        e.connection$.add(VoiceConnection.interrupted);
        e.emit('response.done', {
          'response': {'id': 'r0', 'status': 'completed'},
        });
        e.emit('output_audio_buffer.stopped', {'response_id': 'r0'});
        expect(e.responsesAsked, 1);
        e.connection$.add(VoiceConnection.connected);
        expect(e.responsesAsked, 2);
      });
    });

    test('a late confirmation of the silence timer\'s commit does not end '
        'speech the learner started again meanwhile', () {
      withCall((async, e, items) {
        e.emit('input_audio_buffer.speech_started', {'item_id': 'i1'});
        e.levels.addAll([0.3, ...List.filled(21, 0.0)]);
        async.elapse(const Duration(milliseconds: 2200));
        expect(e.commits, 1);
        // They speak again before the commit is confirmed.
        e.emit('input_audio_buffer.speech_started', {'item_id': 'i2'});
        e.emit('input_audio_buffer.committed', {'item_id': 'i1'});
        e.levels.addAll(List.filled(30, 0.3));
        async.elapse(const Duration(seconds: 3));
        expect(e.responsesAsked, 1, reason: 'still speaking');
        e.emit('input_audio_buffer.speech_stopped', {'item_id': 'i2'});
        e.emit('input_audio_buffer.committed', {'item_id': 'i2'});
        async.elapse(const Duration(milliseconds: 1900));
        expect(e.responsesAsked, 1);
        async.elapse(const Duration(milliseconds: 100));
        expect(e.responsesAsked, 2);
      });
    });
  });
}
