import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_storage/get_storage.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/activity_sessions/activity_call_finisher.dart';
import 'package:fluffychat/features/activity_sessions/activity_call_records.dart';
import 'package:fluffychat/features/dosage/dosage_audio_buffer.dart';
import 'package:fluffychat/features/dosage/dosage_audio_category.dart';
import 'package:fluffychat/features/dosage/dosage_signal_identity.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';
import '../get_test_client.dart';

/// Between a Hard call and a finished seat (activities-by-call plan, section
/// 6, rules 1 to 3): copies for every answered call, the finish request only
/// after every copy is confirmed and again while the seat stays unfinished,
/// and never a seat write from the app.
class _Call extends ChangeNotifier {
  String? callKey;
  bool answered = false;
  bool over = false;
  String? finishReason;

  ActivityCallState get state => ActivityCallState(
    callKey: callKey,
    answered: answered,
    over: over,
    finishReason: finishReason,
  );

  void update(void Function(_Call c) change) {
    change(this);
    notifyListeners();
  }
}

void main() {
  late Client client;
  late DateTime clock;
  late List<({String room, String type, Map<String, Object?> content})> sent;
  late bool halvesInDm;
  late bool seatFinished;
  late int failSends;
  late int failCards;
  late List<String> txns;
  late int uploads;
  // The DM's merged recording of the call, by its sender; null: none yet.
  late String? mergedBy;
  // While set, a read of the DM for the call's merge waits on it.
  late Completer<void>? mergedRead;
  late int mergedReads;
  late int sentBeforeUpload;
  late bool failUpload;
  // How many passes reached the readiness check.
  late int passes;
  late InMemoryActivityCallStore store;
  late ActivityCallFinisher finisher;

  const session = '!session:x';
  const dm = '!dm:x';
  const callKey = r'$call';

  setUpAll(() async => client = await getTestClient());
  tearDownAll(() => client.dispose(closeDatabase: true));

  // The DM as the finisher reads it: this device's own halves once
  // [halvesInDm], and the call's merge once [mergedBy] is set.
  Future<({List<MatrixEvent> chunk, String? nextBatch})> dmFetch({
    required String roomId,
    required String eventId,
    required String relType,
    String? from,
  }) => (() async {
    if (relType == 'pangea.call_audio_merged') {
      mergedReads++;
      await mergedRead?.future;
      final by = mergedBy;
      return (
        chunk: [
          if (by != null)
            MatrixEvent(
              type: relType,
              content: {
                'call_key': callKey,
                'url': 'mxc://x/merged',
                'mimetype': 'audio/ogg',
                'size': 300,
                'duration_ms': 2000,
                'sample_rate': 16000,
                'channels': 1,
                'codec': 'opus',
                'merged_start_sfu_ms': 0,
                'source_event_ids': [r'$a', r'$b'],
                'complete': true,
              },
              senderId: by,
              eventId: r'$merged',
              originServerTs: clock,
            ),
        ],
        nextBatch: null,
      );
    }
    if (!halvesInDm) return (chunk: <MatrixEvent>[], nextBatch: null);
    final content = relType == 'pangea.call_audio'
        ? {
            'call_key': callKey,
            'device_id': client.deviceID,
            'url': 'mxc://x/a',
            'mimetype': 'audio/wav',
            'size': 100,
            'duration_ms': 1000,
            'sample_rate': 16000,
            'channels': 1,
            'codec': 'pcm_s16le',
          }
        : {
            'call_key': callKey,
            'device_id': client.deviceID,
            'segments': [
              {'text': 'Hola'},
            ],
            'chunks_captured': 1,
            'chunks_transcribed': 1,
            'chunks_lost': 0,
            'capture_refused': false,
            'truncated': false,
            'segments_omitted': 0,
            'drain_complete': true,
          };
    return (
      chunk: [
        MatrixEvent(
          type: relType,
          content: content,
          senderId: client.userID!,
          eventId: '\$$relType',
          originServerTs: clock,
        ),
      ],
      nextBatch: null,
    );
  })();

  setUp(() {
    clock = DateTime(2026, 12, 2, 10);
    sent = [];
    halvesInDm = false;
    seatFinished = false;
    failSends = 0;
    failCards = 0;
    txns = [];
    uploads = 0;
    mergedBy = null;
    mergedRead = null;
    mergedReads = 0;
    sentBeforeUpload = -1;
    failUpload = false;
    passes = 0;
    store = InMemoryActivityCallStore();
    finisher = ActivityCallFinisher(
      client: client,
      store: store,
      now: () => clock,
      ready: () async {
        passes++;
        return true;
      },
      sessionGone: (_) => false,
      seatFinished: (_) => seatFinished,
      send: (room, type, txn, content) async {
        txns.add(txn);
        if (type == PangeaEventTypes.call && failCards > 0) {
          failCards--;
          throw Exception('card refused');
        }
        if (failSends > 0) {
          failSends--;
          throw Exception('refused');
        }
        sent.add((room: room, type: type, content: content));
        return '\$sent${sent.length}';
      },
      uploadAnalytics: () async {
        uploads++;
        sentBeforeUpload = sent.length;
        if (failUpload) throw Exception('upload refused');
      },
      fetch: dmFetch,
    );
  });

  Future<_Call> startCall() async {
    final call = _Call();
    await finisher.watchCall(
      sessionRoomId: session,
      dmRoomId: dm,
      state: () => call.state,
      listen: (onChange) {
        call.addListener(onChange);
        return () => call.removeListener(onChange);
      },
    );
    return call;
  }

  Future<void> settle() async {
    await pumpEventQueue();
    await finisher.run();
    await pumpEventQueue();
  }

  List<String> sentTypes() => [for (final s in sent) s.type];

  test('hanging up yourself sends the finish request only after the call '
      'copy is confirmed, and again while the seat stays unfinished', () async {
    final call = await startCall();
    call.update((c) {
      c.answered = true;
      c.callKey = callKey;
    });
    call.update((c) {
      c.over = true;
      c.finishReason = 'hangup';
    });
    await settle();
    // The halves are not in the DM yet: nothing is sent, not even the finish.
    expect(sent, isEmpty);
    expect(finisher.isSaving(session), isTrue);

    halvesInDm = true;
    clock = clock.add(ActivityCallFinisher.copyRetryEvery);
    await settle();
    // The copy, then the call's card in the session, then the finish.
    expect(sentTypes(), [
      EventTypes.Message,
      PangeaEventTypes.call,
      ActivityCallFinisher.finishRequestType,
    ]);
    expect(sent[1].content['answered'], isTrue);
    expect(sent[1].content['call_key'], callKey);
    expect(sent[1].content['activity_room_id'], isNull);
    expect(sent.first.content['pangea.activity_call'], isNotNull);
    expect(sent.last.content, {'reason': 'hangup'});

    // Still unfinished a minute later: not yet sent again.
    clock = clock.add(const Duration(minutes: 1));
    await settle();
    expect(sent, hasLength(3));

    // Still unfinished past the resend window: sent again.
    clock = clock.add(ActivityCallFinisher.resendAfter);
    await settle();
    expect(sentTypes().last, ActivityCallFinisher.finishRequestType);
    expect(sent, hasLength(4));

    // Once a sync shows the seat finished, the intent is let go: the call's
    // merge is in the DM, made by the other learner, so this learner owes
    // the session no merged copy either. The record waits only for the
    // partner's copy, which credits the call's listening, and for no longer
    // than a merged copy is waited for.
    mergedBy = '@friend:x';
    clock = clock.add(ActivityCallFinisher.mergedCheckEvery);
    seatFinished = true;
    await settle();
    expect(await store.records(), hasLength(1));
    expect(await store.intents(), isEmpty);
    clock = clock.add(ActivityCallFinisher.mergedCopyGivenUpAfter);
    await settle();
    expect(await store.records(), isEmpty);
    clock = clock.add(ActivityCallFinisher.resendAfter * 2);
    await settle();
    expect(sent, hasLength(4));
  });

  // A learner usually closes the app after hanging up: the call's credit
  // goes up once its copy has landed, so the teacher sees the call then.
  test('an activity call uploads the analytics once its copy lands, once; a '
      'call nobody answered uploads nothing; a failed upload ends the call '
      'all the same', () async {
    final unanswered = await startCall();
    unanswered.update((c) => c.over = true);
    await settle();
    expect(uploads, 0);

    failUpload = true;
    final call = await startCall();
    call.update((c) {
      c.answered = true;
      c.callKey = callKey;
    });
    call.update((c) {
      c.over = true;
      c.finishReason = 'hangup';
    });
    await settle();
    // Not before the copy: the words may not be credited yet.
    expect(uploads, 0);

    halvesInDm = true;
    clock = clock.add(ActivityCallFinisher.copyRetryEvery);
    await settle();
    expect(sentTypes(), [
      EventTypes.Message,
      PangeaEventTypes.call,
      ActivityCallFinisher.finishRequestType,
    ]);
    expect(uploads, 1);
    // After the pass's sends: the copy, its card and the finish request.
    expect(sentBeforeUpload, 3);

    // Later passes (the finish request sent again) upload nothing more.
    clock = clock.add(ActivityCallFinisher.resendAfter * 2);
    await settle();
    await settle();
    expect(sentTypes().last, ActivityCallFinisher.finishRequestType);
    expect(uploads, 1);
  });

  // A teacher is in the session, not the learners' DM: the call's combined
  // recording reaches them as one more copy, posted by the learner whose
  // device made the merge, and never holding up the finish.
  test('the merged recording is copied once, by its maker, with the same media '
      'and its marker; finishing does not wait for it; a restart posts no '
      'second', () async {
    halvesInDm = true;
    final call = await startCall();
    call.update((c) {
      c.answered = true;
      c.callKey = callKey;
    });
    call.update((c) {
      c.over = true;
      c.finishReason = 'hangup';
    });
    await settle();
    // No merge yet: the copy, its card and the finish go out, nothing else.
    expect(sentTypes(), [
      EventTypes.Message,
      PangeaEventTypes.call,
      ActivityCallFinisher.finishRequestType,
    ]);
    // The seat finishes; the record stays for the merge.
    seatFinished = true;
    await settle();
    final waiting = await store.records();
    expect(waiting, hasLength(1));
    finisher.dispose();

    // The app restarts; the merge is in the DM now.
    mergedBy = client.userID;
    final txns = <String>[];
    ActivityCallFinisher restart(InMemoryActivityCallStore on) =>
        ActivityCallFinisher(
          client: client,
          store: on,
          now: () => clock,
          ready: () async => true,
          sessionGone: (_) => false,
          seatFinished: (_) => true,
          send: (room, type, txn, content) async {
            txns.add(txn);
            sent.add((room: room, type: type, content: content));
            return r'$mergedCopy';
          },
          fetch: dmFetch,
        );
    final first = restart(store);
    await first.run();
    first.dispose();
    expect(sent, hasLength(4));
    final merged = sent.last;
    expect(merged.room, session);
    expect(merged.type, EventTypes.Message);
    expect(merged.content['msgtype'], MessageTypes.Audio);
    expect(merged.content['body'], 'Full call recording');
    expect(merged.content['url'], 'mxc://x/merged');
    expect(merged.content['info'], {
      'mimetype': 'audio/ogg',
      'size': 300,
      'duration': 2000,
    });
    expect(merged.content['pangea.activity_call'], {
      'call_key': callKey,
      'kind': 'merged',
      'dm_merged_event_id': r'$merged',
      'started_at_ms': waiting.single.startedAtMs,
    });
    expect(merged.content.containsKey('user_stt'), isFalse);
    // Settled: another restart has nothing to post. The record itself is
    // kept only for the partner's copy (the call's listening).
    expect((await store.records()).single.mergedCopy, r'$mergedCopy');
    final second = restart(store);
    await second.run();
    second.dispose();
    expect(sent, hasLength(4));

    // A restart after the send but before its mark was saved sends it again
    // under the same transaction id, which the homeserver collapses.
    final unsaved = InMemoryActivityCallStore();
    await unsaved.putRecord(waiting.single);
    final third = restart(unsaved);
    await third.run();
    third.dispose();
    expect(txns, hasLength(2));
    expect(txns.last, txns.first);
  });

  // A learner with an older call still waiting for its merge finishes a new
  // activity: the slow read of that DM must not hold the new finish back.
  test('a hanging read for one call\'s merge does not hold up another '
      'session\'s finish request', () async {
    halvesInDm = true;
    final call = await startCall();
    call.update((c) {
      c.answered = true;
      c.callKey = callKey;
    });
    call.update((c) => c.over = true);
    await settle();
    expect(sentTypes(), [EventTypes.Message, PangeaEventTypes.call]);

    clock = clock.add(ActivityCallFinisher.mergedCheckEvery);
    final hang = mergedRead = Completer<void>();
    final before = mergedReads;
    await finisher.requestFinish('!other:x', reason: 'done');
    await pumpEventQueue();
    // The merge read started and is still hanging.
    expect(mergedReads, before + 1);
    expect(hang.isCompleted, isFalse);
    expect(
      [
        for (final e in sent)
          if (e.type == ActivityCallFinisher.finishRequestType) e.room,
      ],
      ['!other:x'],
    );

    hang.complete();
    await finisher.run();
  });

  test(
    'the other learner\'s merge is theirs to copy; no merge, no copy',
    () async {
      halvesInDm = true;
      final call = await startCall();
      call.update((c) {
        c.answered = true;
        c.callKey = callKey;
      });
      call.update((c) => c.over = true);
      await settle();
      clock = clock.add(ActivityCallFinisher.mergedCheckEvery);
      await settle();
      expect(sentTypes(), [EventTypes.Message, PangeaEventTypes.call]);

      mergedBy = '@friend:x';
      clock = clock.add(ActivityCallFinisher.mergedCheckEvery);
      await settle();
      expect(sentTypes(), [EventTypes.Message, PangeaEventTypes.call]);
      expect((await store.records()).single.mergedCopy, 'none');
    },
  );

  test(
    'a dropped call requests nothing, but its speech is still copied',
    () async {
      halvesInDm = true;
      final call = await startCall();
      call.update((c) {
        c.answered = true;
        c.callKey = callKey;
      });
      call.update((c) => c.over = true);
      await settle();
      expect(sentTypes(), [EventTypes.Message, PangeaEventTypes.call]);
      expect(finisher.isSaving(session), isFalse);
      // Nothing is being saved, so the goal header offers "I'm done!" as
      // before, beside the bar's Call again.
      expect(finisher.savingSince(session), isNull);
      expect(finisher.hadDroppedCall(session), isTrue);
    },
  );

  test('a call nobody answered deletes its record and sends nothing', () async {
    final call = await startCall();
    expect(await store.records(), hasLength(1));
    call.update((c) => c.over = true);
    await settle();
    expect(await store.records(), isEmpty);
    expect(sent, isEmpty);
  });

  test('a pass refreshes the token before it sends, and sends nothing when '
      'the session is refused', () async {
    final order = <String>[];
    var refuse = false;
    final own = ActivityCallFinisher(
      client: client,
      store: InMemoryActivityCallStore(),
      now: () => clock,
      ready: () async => true,
      sessionGone: (_) => false,
      seatFinished: (_) => false,
      freshToken: () async {
        order.add('token');
        if (refuse) throw Exception('session refused');
      },
      send: (room, type, txn, content) async {
        order.add('send');
        return r'$sent';
      },
      fetch:
          ({required roomId, required eventId, required relType, from}) async =>
              (chunk: <MatrixEvent>[], nextBatch: null),
    );
    addTearDown(own.dispose);

    refuse = true;
    await own.requestFinish(session, reason: 'done');
    await pumpEventQueue();
    await own.run();
    expect(order, isNot(contains('send')));
    expect(order, contains('token'));

    refuse = false;
    order.clear();
    await own.run();
    await pumpEventQueue();
    expect(order.first, 'token');
    expect(order, contains('send'));
    expect(order.indexOf('token'), lessThan(order.indexOf('send')));
  });

  test('"I\'m done" sends a finish request and never a seat write', () async {
    await finisher.requestFinish(session, reason: 'done');
    await settle();
    expect(sentTypes(), [ActivityCallFinisher.finishRequestType]);
    expect(sent.single.content, {'reason': 'done'});
  });

  test(
    'a copy goes out as soon as the halves are in the DM: an attempt that '
    'found them missing does not hold it back, a refused send does',
    () async {
      final call = await startCall();
      call.update((c) {
        c.answered = true;
        c.callKey = callKey;
      });
      call.update((c) {
        c.over = true;
        c.finishReason = 'hangup';
      });
      await settle();
      expect(sent, isEmpty);

      // The halves land a few seconds later; the next sync copies at once,
      // with no wait for the back-off, and the finish request follows.
      halvesInDm = true;
      failSends = 1;
      clock = clock.add(const Duration(seconds: 3));
      await settle();
      // The first send was refused: that, and only that, backs off.
      expect(sent, isEmpty);
      clock = clock.add(const Duration(seconds: 1));
      await settle();
      expect(sent, isEmpty);
      clock = clock.add(ActivityCallFinisher.copyRetryEvery);
      await settle();
      expect(sentTypes(), [
        EventTypes.Message,
        PangeaEventTypes.call,
        ActivityCallFinisher.finishRequestType,
      ]);
    },
  );

  test('halves arriving right after an attempt that found none are copied '
      'on the next pass without waiting', () async {
    final call = await startCall();
    call.update((c) {
      c.answered = true;
      c.callKey = callKey;
    });
    call.update((c) {
      c.over = true;
      c.finishReason = 'hangup';
    });
    await settle();
    expect(sent, isEmpty);
    halvesInDm = true;
    clock = clock.add(const Duration(seconds: 2));
    await settle();
    expect(sentTypes(), [
      EventTypes.Message,
      PangeaEventTypes.call,
      ActivityCallFinisher.finishRequestType,
    ]);
  });

  test('after a drop the learner sees it saving until their own copy is in, '
      'then Call again / I\'m done', () async {
    final call = await startCall();
    call.update((c) {
      c.answered = true;
      c.callKey = callKey;
    });
    call.update((c) => c.over = true);
    await settle();
    expect(finisher.isSaving(session), isTrue);
    expect(finisher.hadDroppedCall(session), isFalse);

    halvesInDm = true;
    clock = clock.add(const Duration(seconds: 2));
    await settle();
    expect(finisher.isSaving(session), isFalse);
    expect(finisher.hadDroppedCall(session), isTrue);
    expect(await store.intents(), isEmpty);
  });

  test('the session card is sent with one fixed transaction id per call, '
      'so a retry after a refused card is collapsed by the server', () async {
    halvesInDm = true;
    failCards = 1;
    final call = await startCall();
    call.update((c) {
      c.answered = true;
      c.callKey = callKey;
    });
    call.update((c) => c.over = true);
    await settle();
    clock = clock.add(ActivityCallFinisher.copyRetryEvery * 2);
    await settle();
    final cardTxns = [
      for (var i = 0; i < txns.length; i++)
        if (txns[i].contains('.card.')) txns[i],
    ];
    expect(cardTxns, hasLength(2), reason: 'refused, then sent again');
    expect(cardTxns.toSet(), hasLength(1));
    final copyTxns = {
      for (final t in txns)
        if (t.contains('.copy.')) t,
    };
    expect(copyTxns, hasLength(1), reason: 'the copy resent with its own id');
    expect(sentTypes(), [
      EventTypes.Message,
      EventTypes.Message,
      PangeaEventTypes.call,
    ]);
  });

  group('a friend call\'s listening', () {
    late DosageAudioBuffer buffer;
    setUpAll(() async {
      // The listening signal reads its flags through the app's config
      // storage, which needs a binding and a directory.
      TestWidgetsFlutterBinding.ensureInitialized();
      final dir = await Directory.systemTemp.createTemp('friend_listening');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'),
            (_) async => dir.path,
          );
      await GetStorage.init('env_override');
    });
    setUp(() {
      dotenv.testLoad(
        mergeWith: {
          'ANALYTICS_DUAL_WRITE_ENABLED': 'true',
          'DOSAGE_SIGNALS_ENABLED': 'true',
          'DOSAGE_VOICE_MESSAGES_ENABLED': 'true',
          'TEACHER_BFF_API': 'https://bff.test.example',
        },
      );
      buffer = DosageAudioBuffer();
      DosageAudioBuffer.debugPutAccount(client.userID!, buffer);
    });
    tearDown(() {
      DosageAudioBuffer.debugResetAccounts();
      dotenv.testLoad();
    });

    List<({String? room, int elapsedMs, String id})> listened() => [
      for (final e in buffer.bufferedEvents)
        if (e.category == DosageListeningCategory.callRecording)
          (room: e.roomId, elapsedMs: e.elapsedMs, id: e.playbackId),
    ];

    MatrixEvent copy(
      String eventId, {
      required String sender,
      String key = callKey,
      int? spokenMs,
      bool merged = false,
    }) => MatrixEvent(
      type: EventTypes.Message,
      content: {
        'msgtype': MessageTypes.Audio,
        'body': 'Call recording',
        'pangea.activity_call': {
          'call_key': key,
          'started_at_ms': 0,
          if (merged) 'kind': 'merged',
          'spoken_ms': ?spokenMs,
        },
      },
      senderId: sender,
      eventId: eventId,
      originServerTs: clock,
    );

    Future<void> sync(Map<String, List<MatrixEvent>> byRoom) async {
      client.onSync.add(
        SyncUpdate(
          nextBatch: 'next',
          rooms: RoomsUpdate(
            join: {
              for (final MapEntry(key: room, value: events) in byRoom.entries)
                room: JoinedRoomUpdate(
                  timeline: TimelineUpdate(events: events),
                ),
            },
          ),
        ),
      );
      await pumpEventQueue();
      await settle();
    }

    // A copied friend call on a finished seat, its merge made by the friend:
    // nothing is owed the session but the partner's listening.
    Future<void> copiedCall({bool seatFinishes = true}) async {
      halvesInDm = true;
      mergedBy = '@friend:x';
      final call = await startCall();
      call.update((c) {
        c.answered = true;
        c.callKey = callKey;
      });
      call.update((c) {
        c.over = true;
        c.finishReason = 'hangup';
      });
      await settle();
      expect(sentTypes().first, EventTypes.Message);
      seatFinished = seatFinishes;
      clock = clock.add(ActivityCallFinisher.mergedCheckEvery);
      await settle();
      finisher.start();
      addTearDown(finisher.dispose);
      await settle();
    }

    test('the partner\'s copy credits their spoken time once, with one '
        'derived id across syncs; the own copy, a merged copy, another '
        'call\'s copy and another room credit none; the record is kept until '
        'the partner\'s copy arrives', () async {
      await copiedCall();
      // Waiting for the partner's copy.
      expect(await store.records(), hasLength(1));

      await sync({
        session: [
          copy(r'$own', sender: client.userID!, spokenMs: 9000),
          copy(r'$merged', sender: '@friend:x', spokenMs: 9000, merged: true),
          copy(
            r'$otherCall',
            sender: '@friend:x',
            key: r'$other',
            spokenMs: 9000,
          ),
        ],
        dm: [copy(r'$inDm', sender: '@friend:x', spokenMs: 9000)],
      });
      expect(listened(), isEmpty);
      expect(await store.records(), hasLength(1));

      final partner = copy(
        r'$partnerCopy',
        sender: '@friend:x',
        spokenMs: 4200,
      );
      await sync({
        session: [partner],
      });
      await sync({
        session: [partner],
      });
      expect(listened(), [
        (
          room: session,
          elapsedMs: 4200,
          id: DosageSignalIdentity.uuidV4From(r'$partnerCopy'),
        ),
      ]);
      // Heard: the record is let go.
      expect(await store.records(), isEmpty);
    });

    test('a partner\'s copy without a spoken time credits nothing and still '
        'lets the record go', () async {
      await copiedCall();
      await sync({
        session: [copy(r'$partnerCopy', sender: '@friend:x')],
      });
      expect(listened(), isEmpty);
      expect(await store.records(), isEmpty);
    });

    test('a record waiting only for the partner\'s copy starts no pass on a '
        'sync without it; the partner\'s copy starts the one that lets it '
        'go', () async {
      await copiedCall();
      expect(await store.records(), hasLength(1));
      final before = passes;
      client.onSync.add(
        SyncUpdate(
          nextBatch: 'next',
          rooms: RoomsUpdate(
            join: {
              session: JoinedRoomUpdate(
                timeline: TimelineUpdate(
                  events: [copy(r'$own', sender: client.userID!)],
                ),
              ),
            },
          ),
        ),
      );
      client.onSync.add(SyncUpdate(nextBatch: 'next'));
      await pumpEventQueue();
      expect(passes, before);

      client.onSync.add(
        SyncUpdate(
          nextBatch: 'next',
          rooms: RoomsUpdate(
            join: {
              session: JoinedRoomUpdate(
                timeline: TimelineUpdate(
                  events: [
                    copy(r'$partnerCopy', sender: '@friend:x', spokenMs: 4200),
                  ],
                ),
              ),
            },
          ),
        ),
      );
      await pumpEventQueue();
      expect(passes, greaterThan(before));
      expect(listened(), hasLength(1));
      expect(await store.records(), isEmpty);
    });

    test('the partner\'s copy heard is saved with the record: after a restart '
        'it is not waited for again', () async {
      // Heard while the seat is still open, so the record stays for now; the
      // same copy delivered again while it stays is not credited twice: the
      // record's own heard mark, not a list of copies, says so.
      await copiedCall(seatFinishes: false);
      final partner = copy(
        r'$partnerCopy',
        sender: '@friend:x',
        spokenMs: 4200,
      );
      await sync({
        session: [partner],
      });
      await sync({
        session: [partner],
      });
      expect(listened(), hasLength(1));
      final held = (await store.records()).single;
      expect(held.partnerHeard, isTrue);
      // Saved as a field of the record; an older record without it is not
      // heard.
      expect(ActivityCallRecord.fromJson(held.toJson())!.partnerHeard, isTrue);
      expect(
        ActivityCallRecord.fromJson(
          held.toJson()..remove('partner_heard'),
        )!.partnerHeard,
        isFalse,
      );

      // The app restarts and the seat has finished meanwhile.
      final again = ActivityCallFinisher(
        client: client,
        store: store,
        now: () => clock,
        ready: () async => true,
        sessionGone: (_) => false,
        seatFinished: (_) => true,
        send: (room, type, txn, content) async => r'$x',
        fetch: dmFetch,
      );
      await again.run();
      again.dispose();
      expect(await store.records(), isEmpty);
      expect(listened(), hasLength(1));
    });

    test('the partner\'s copy arriving after the own copy\'s upload is '
        'uploaded at once, by one more upload', () async {
      await copiedCall();
      expect(uploads, 1);
      client.onSync.add(
        SyncUpdate(
          nextBatch: 'next',
          rooms: RoomsUpdate(
            join: {
              session: JoinedRoomUpdate(
                timeline: TimelineUpdate(
                  events: [
                    copy(r'$partnerCopy', sender: '@friend:x', spokenMs: 4200),
                  ],
                ),
              ),
            },
          ),
        ),
      );
      await pumpEventQueue();
      expect(listened(), hasLength(1));
      expect(uploads, 2);
    });

    test('a partner\'s copy that never comes is waited for no longer than '
        'the merged copy is', () async {
      await copiedCall();
      expect(await store.records(), hasLength(1));
      clock = clock.add(ActivityCallFinisher.mergedCopyGivenUpAfter);
      await settle();
      expect(await store.records(), isEmpty);
      expect(listened(), isEmpty);
    });
  });
}
