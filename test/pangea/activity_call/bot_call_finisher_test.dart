import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/activity_sessions/activity_call_finisher.dart';
import 'package:fluffychat/features/activity_sessions/activity_call_records.dart';
import 'package:fluffychat/features/bot_call/bot_call_controller.dart';
import 'package:fluffychat/features/bot_call/bot_call_recording.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';
import 'package:fluffychat/routes/chat/events/models/tokens_event_content_model.dart';
import '../get_test_client.dart';

/// A bot call's record in the finisher (Phase 3 design, section 4 and K3):
/// its queue and recording field hold the finish, and a turn is credited at
/// most once whatever is resent.
void main() {
  late Client client;
  late DateTime clock;
  late List<({String type, String txn, Map<String, Object?> content})> sent;
  late List<String> attempts;
  late int failSends;
  late int credits;
  late int uploads;
  late int sentBeforeUpload;
  late InMemoryActivityCallStore store;
  late List<String> uploadedMimetypes;

  const session = '!session:x';
  const callId = 'rtc_1';

  setUpAll(() async => client = await getTestClient());
  tearDownAll(() => client.dispose(closeDatabase: true));

  ActivityCallFinisher finisherOn(InMemoryActivityCallStore store) =>
      ActivityCallFinisher(
        client: client,
        store: store,
        now: () => clock,
        ready: () async => true,
        sessionGone: (_) => false,
        seatFinished: (_) => false,
        send: (room, type, txn, content) async {
          attempts.add(txn);
          if (failSends > 0) {
            failSends--;
            throw Exception('network');
          }
          // The homeserver collapses a resend of one transaction id.
          final i = sent.indexWhere((e) => e.txn == txn);
          if (i >= 0) return '\$sent${i + 1}';
          sent.add((type: type, txn: txn, content: content));
          return '\$sent${sent.length}';
        },
        tokenize: (text) async =>
            PangeaMessageTokens(tokens: const [], detections: const []),
        credit:
            ({
              required roomId,
              required eventId,
              required text,
              required tokens,
            }) async => credits++,
        upload: (bytes, {required mimetype}) async {
          uploadedMimetypes.add(mimetype);
          return Uri.parse('mxc://x/rec');
        },
        botUserId: () => '@bot:x',
        uploadAnalytics: () async {
          uploads++;
          sentBeforeUpload = sent.length;
          throw Exception('upload refused');
        },
      );

  setUp(() {
    clock = DateTime(2026, 12, 3, 10);
    sent = [];
    attempts = [];
    failSends = 0;
    credits = 0;
    uploads = 0;
    sentBeforeUpload = -1;
    store = InMemoryActivityCallStore();
    uploadedMimetypes = [];
  });

  test('finish waits for the queue and the recording field', () async {
    final finisher = finisherOn(store);
    final id = (await finisher.beginBotCall(
      sessionRoomId: session,
      callId: callId,
    ))!;
    failSends = 100;
    // Stamped on the recording's clock, which the file starts at 1000.
    await finisher.botCallItem(
      id,
      const BotCallLine(0, 'Hola', cut: false, atMs: 1500),
    );
    await finisher.botCallItem(
      id,
      const BotCallTurn(0, 'Hola, que tal', atMs: 4000),
    );
    await finisher.botCallEnded(id, BotCallEnd.hangUp);
    await finisher.run();
    expect(sent, isEmpty);
    expect(finisher.isSaving(session), isTrue);

    // The queue goes out; the recording is still coming: no finish yet.
    failSends = 0;
    clock = clock.add(ActivityCallFinisher.copyRetryEvery * 2);
    await finisher.run();
    expect(sent.map((e) => e.txn), [
      'botcall.$callId.c0',
      'botcall.$callId.t0',
    ]);
    expect(sent[0].type, ActivityCallFinisher.botCallLineType);
    expect(sent[0].content, {'call_id': callId, 'line': 0, 'text': 'Hola'});
    expect(sent[1].type, EventTypes.Message);
    expect(sent[1].content['body'], 'Hola, que tal');
    expect(sent[1].content['tokens_sent'], isNotNull);

    // The recording lands: its copy, then the finish request.
    finisher.botRecordingDone(
      id,
      BotCallRecordingResult(
        wav: Uint8List(44),
        mimetype: 'audio/ogg',
        durationMs: 1500,
        sampleRate: 16000,
        startMs: 1000,
      ),
    );
    await finisher.run();
    expect(sent.map((e) => e.type), [
      ActivityCallFinisher.botCallLineType,
      EventTypes.Message,
      EventTypes.Message,
      // The call's card in the session, right after the copy it stands for.
      PangeaEventTypes.call,
      ActivityCallFinisher.finishRequestType,
    ]);
    expect(sent[3].txn, 'botcall.$callId.rec.card');
    expect(sent[3].content['call_key'], callId);
    expect(sent[3].content['answered'], isTrue);
    final copy = sent[2].content;
    expect(sent[2].txn, 'botcall.$callId.rec');
    expect(copy['msgtype'], MessageTypes.Audio);
    expect(copy['url'], 'mxc://x/rec');
    // Uploaded and described as the file it is (Ogg Opus here).
    expect(uploadedMimetypes, ['audio/ogg']);
    expect((copy['info'] as Map)['mimetype'], 'audio/ogg');
    expect(copy['pangea.activity_call'], {
      'call_key': callId,
      'started_at_ms': clock
          .subtract(ActivityCallFinisher.copyRetryEvery * 2)
          .millisecondsSinceEpoch,
      // The call's lines in order, each at its place in the recording and
      // named by its speaker, for the playback view.
      'segments': [
        {'text': 'Hola', 'at_ms': 500, 'speaker': '@bot:x'},
        {'text': 'Hola, que tal', 'at_ms': 3000, 'speaker': client.userID},
      ],
      'outcome': 'spoken_in_turns',
    });
    expect(sent[4].content, {'reason': 'hangup'});
    finisher.dispose();
  });

  // A learner usually closes the app after hanging up: the turns' credit
  // goes up once the call's last send is settled, so the teacher sees the
  // call then. The upload here always fails: the ending goes on regardless.
  test('a bot call uploads the analytics once, after its last send, and a '
      'failed upload does not stop the ending', () async {
    final finisher = finisherOn(store);
    final id = (await finisher.beginBotCall(
      sessionRoomId: session,
      callId: callId,
    ))!;
    await finisher.botCallItem(id, const BotCallTurn(0, 'Hola', atMs: 1500));
    await finisher.botCallEnded(id, BotCallEnd.hangUp);
    await finisher.run();
    expect(credits, 1);
    // The recording is still coming: not yet.
    expect(uploads, 0);

    finisher.botRecordingDone(
      id,
      BotCallRecordingResult(
        wav: Uint8List(44),
        mimetype: 'audio/ogg',
        durationMs: 1500,
        sampleRate: 16000,
        startMs: 1000,
      ),
    );
    await finisher.run();
    expect(sent.map((e) => e.type), [
      EventTypes.Message,
      EventTypes.Message,
      PangeaEventTypes.call,
      ActivityCallFinisher.finishRequestType,
    ]);
    expect(uploads, 1);
    // After every send of the pass: the turn, the copy, its card and the
    // finish request.
    expect(sentBeforeUpload, 4);

    clock = clock.add(ActivityCallFinisher.resendAfter * 2);
    await finisher.run();
    await finisher.run();
    expect(uploads, 1);
    finisher.dispose();
  });

  test('a resend with the same transaction id is not credited again', () async {
    // In one run: a send that failed is retried with the same id and the
    // turn is credited once.
    final finisher = finisherOn(store);
    final id = (await finisher.beginBotCall(
      sessionRoomId: session,
      callId: callId,
    ))!;
    failSends = 1;
    await finisher.botCallItem(id, const BotCallTurn(0, 'Hola'));
    await finisher.run();
    clock = clock.add(ActivityCallFinisher.copyRetryEvery * 2);
    await finisher.run();
    await finisher.run();
    expect(attempts, ['botcall.$callId.t0', 'botcall.$callId.t0']);
    expect(credits, 1);
    finisher.dispose();

    // After a restart: a turn prepared by the earlier run and never marked
    // sent is resent with its id and not credited; one marked sent is not
    // resent.
    final restarted = InMemoryActivityCallStore();
    await restarted.putRecord(
      ActivityCallRecord(
        owner: client.userID!,
        sessionRoomId: session,
        dmRoomId: '',
        startedAtMs: 1,
        callKey: 'rtc_2',
        answered: true,
        bot: BotCallRecordState(
          callId: 'rtc_2',
          recording: BotCallRecordState.none,
          items: [
            const BotCallQueued(
              kind: BotCallQueued.turn,
              n: 0,
              text: 'Hola',
              tokens: {},
              prepared: true,
              eventId: r'$earlier',
            ),
            BotCallQueued(
              kind: BotCallQueued.turn,
              n: 1,
              text: 'Bien',
              tokens: PangeaMessageTokens(
                tokens: const [],
                detections: const [],
              ).toJson(),
              prepared: true,
            ),
          ],
        ),
      ),
    );
    attempts.clear();
    final again = finisherOn(restarted);
    again.start();
    await again.run();
    expect(attempts, ['botcall.rtc_2.t1']);
    expect(credits, 1);
    again.dispose();
  });
}
