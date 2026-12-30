import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/activity_sessions/activity_call_copy.dart';
import 'package:fluffychat/features/activity_sessions/activity_summary_analytics_model.dart';
import 'package:fluffychat/features/analytics/construct_type_enum.dart';
import 'package:fluffychat/features/analytics/construct_use_type_enum.dart';
import 'package:fluffychat/features/analytics/constructs_model.dart';

/// The call copy posted to the activity session (activities-by-call contract,
/// section 3): built only from this learner's OWN halves in the DM, shaped as
/// the voice message the dashboard and the client already play.
void main() {
  const me = '@me:x';
  const myDevice = 'MYDEV';
  const callKey = r'$call';
  const startedAt = 1700000000000;

  Map<String, dynamic> transcript({
    List<Map<String, Object?>> segments = const [],
    int captured = 2,
    int transcribed = 0,
    int lost = 0,
    int refusedUnsubscribed = 0,
    bool captureRefused = false,
    String? spokenBy,
    String deviceId = myDevice,
  }) => {
    'call_key': callKey,
    'segments': segments,
    'chunks_captured': captured,
    'chunks_transcribed': transcribed,
    'chunks_lost': lost,
    'chunks_refused_unsubscribed': refusedUnsubscribed,
    'capture_refused': captureRefused,
    'truncated': false,
    'segments_omitted': 0,
    'drain_complete': true,
    'lang_code': 'es',
    'device_id': deviceId,
    'spoken_by': ?spokenBy,
    'm.relates_to': {'rel_type': 'pangea.call_transcript', 'event_id': callKey},
  };

  final audio = <String, dynamic>{
    'call_key': callKey,
    'device_id': myDevice,
    'url': 'mxc://x/abc',
    'mimetype': 'audio/wav',
    'size': 320000,
    'duration_ms': 10000,
    'sample_rate': 16000,
    'channels': 1,
    'codec': 'pcm_s16le',
    'm.relates_to': {'rel_type': 'pangea.call_audio', 'event_id': callKey},
  };

  test('picks this device\'s own half: not a peer half carrying spoken_by, '
      'not another device, not another sender', () async {
    MatrixEvent event(String id, String sender, Map<String, dynamic> c) =>
        MatrixEvent(
          type: 'pangea.call_transcript',
          content: c,
          senderId: sender,
          eventId: id,
          originServerTs: DateTime(2026),
        );
    final chunk = [
      event(r'$peerHalf', me, transcript(spokenBy: '@friend:x')),
      event(r'$otherDevice', me, transcript(deviceId: 'OTHER')),
      event(r'$friendHalf', '@friend:x', transcript()),
      event(r'$mine', me, transcript()),
    ];
    final found = await findOwnCallHalf(
      fetch:
          ({required roomId, required eventId, required relType, from}) async =>
              (chunk: chunk, nextBatch: null),
      roomId: '!dm:x',
      callKey: callKey,
      relType: 'pangea.call_transcript',
      senderId: me,
      deviceId: myDevice,
    );
    expect(found?.eventId, r'$mine');
  });

  test('a recording and words make a voice message with the transcript '
      'where voice messages carry it, and timed segments', () {
    final content = ActivityCallCopy.build(
      callKey: callKey,
      startedAtMs: startedAt,
      transcript: transcript(
        transcribed: 2,
        segments: [
          {'text': 'Hola', 'at_ms': startedAt + 1500},
          {'text': 'que tal', 'at_ms': startedAt + 4000},
        ],
      ),
      transcriptEventId: r'$t',
      audio: audio,
      audioEventId: r'$a',
      deviceId: myDevice,
    );
    expect(content['msgtype'], 'm.audio');
    expect(content['body'], 'Call recording');
    expect(content['url'], 'mxc://x/abc');
    expect(content['info'], {
      'mimetype': 'audio/wav',
      'size': 320000,
      'duration': 10000,
    });
    expect(content['org.matrix.msc1767.audio'], {'duration': 10000});
    final stt = content['user_stt'] as Map<String, dynamic>;
    final first = (stt['results'] as List).first as Map;
    final text = (first['transcripts'] as List).first as Map;
    expect(text['transcript'], 'Hola que tal');
    final marker = content['pangea.activity_call'] as Map<String, dynamic>;
    expect(marker['call_key'], callKey);
    expect(marker['dm_audio_event_id'], r'$a');
    expect(marker['dm_transcript_event_id'], r'$t');
    expect(marker['started_at_ms'], startedAt);
    expect(marker['outcome'], 'transcript');
    expect(marker['segments'], [
      {'text': 'Hola', 'at_ms': 1500},
      {'text': 'que tal', 'at_ms': 4000},
    ]);
  });

  test('no words: the outcome says why, from the half\'s own fields', () {
    String outcome(Map<String, dynamic> t, {bool withAudio = true}) =>
        (ActivityCallCopy.build(
                  callKey: callKey,
                  startedAtMs: startedAt,
                  transcript: t,
                  transcriptEventId: r'$t',
                  audio: withAudio ? audio : null,
                  audioEventId: withAudio ? r'$a' : null,
                  deviceId: myDevice,
                )['pangea.activity_call']
                as Map)['outcome']
            as String;
    expect(
      outcome(transcript(lost: 2, refusedUnsubscribed: 2)),
      'not_subscribed',
    );
    expect(outcome(transcript(lost: 2)), 'stt_failed');
    expect(outcome(transcript()), 'no_speech');
    final notRecorded = ActivityCallCopy.build(
      callKey: callKey,
      startedAtMs: startedAt,
      transcript: transcript(captured: 0, transcribed: 0, captureRefused: true),
      transcriptEventId: r'$t',
      audio: null,
      audioEventId: null,
      deviceId: myDevice,
    );
    expect(notRecorded['msgtype'], 'm.text');
    expect(notRecorded['body'], 'Call recording unavailable');
    expect(notRecorded.containsKey('user_stt'), isFalse);
    expect(
      (notRecorded['pangea.activity_call'] as Map)['outcome'],
      'not_recorded',
    );
  });

  test('waits for both halves unless the transcript says no recording '
      'will come', () {
    expect(
      ActivityCallCopy.ready(
        transcript: transcript(),
        audio: null,
        audioExpired: false,
      ),
      isFalse,
    );
    expect(
      ActivityCallCopy.ready(
        transcript: null,
        audio: audio,
        audioExpired: false,
      ),
      isFalse,
    );
    expect(
      ActivityCallCopy.ready(
        transcript: transcript(),
        audio: audio,
        audioExpired: false,
      ),
      isTrue,
    );
    expect(
      ActivityCallCopy.ready(
        transcript: transcript(
          captured: 0,
          transcribed: 0,
          captureRefused: true,
        ),
        audio: null,
        audioExpired: false,
      ),
      isTrue,
    );
  });

  test('a long call keeps its full text in user_stt and trims only the timed '
      'segments to fit one event', () {
    final segments = [
      for (var i = 0; i < 400; i++)
        {'text': 'palabra$i ${'x' * 100}', 'at_ms': startedAt + i * 1000},
    ];
    final content = ActivityCallCopy.build(
      callKey: callKey,
      startedAtMs: startedAt,
      transcript: transcript(transcribed: 2, segments: segments),
      transcriptEventId: r'$t',
      audio: audio,
      audioEventId: r'$a',
      deviceId: myDevice,
    );
    final stt = content['user_stt'] as Map<String, dynamic>;
    final first = (stt['results'] as List).first as Map;
    final text = (first['transcripts'] as List).first as Map;
    expect(text['transcript'], segments.map((s) => s['text']).join(' '));
    final marker = content['pangea.activity_call'] as Map;
    expect((marker['segments'] as List).length, lessThan(segments.length));
    expect(marker['outcome'], 'transcript');
    expect(
      utf8.encode(jsonEncode(content)).length,
      lessThanOrEqualTo(ActivityCallCopy.maxContentBytes),
    );
  });

  test('the session count takes a call copy\'s words from the uses the call '
      'already credited, once, and credits nothing', () async {
    OneConstructUse use(
      String lemma,
      DateTime at,
      String eventId, {
      String roomId = '!dm:x',
    }) => OneConstructUse(
      useType: ConstructUseTypeEnum.pvc,
      lemma: lemma,
      constructType: ConstructTypeEnum.vocab,
      metadata: ConstructUseMetaData(
        roomId: roomId,
        timeStamp: at,
        eventId: eventId,
      ),
      category: 'noun',
      form: lemma,
      xp: 1,
    );
    final start = DateTime.fromMillisecondsSinceEpoch(startedAt);
    final credited = [
      use('hola', start.add(const Duration(seconds: 50)), r'$card'),
      use('cafe', start.add(const Duration(seconds: 50)), r'$card'),
      // Said in the DM before and long after the call: not its words.
      use('antes', start.subtract(const Duration(minutes: 5)), r'$older'),
      use('despues', start.add(const Duration(hours: 1)), r'$later'),
      // Credited during the call, but for something else in another room.
      use(
        'otro',
        start.add(const Duration(seconds: 30)),
        r'$elsewhere',
        roomId: '!other:x',
      ),
    ];
    var reads = 0;
    final analytics = ActivitySummaryAnalyticsModel();
    final copy = <String, dynamic>{
      'info': {'duration': 60000},
      'pangea.activity_call': {
        'call_key': callKey,
        'started_at_ms': startedAt,
        'segments': <Map<String, Object?>>[],
      },
    };
    await countOwnCallCopies(
      analytics,
      userId: me,
      // The same copy twice: its call is counted once.
      copies: [copy, copy],
      // The call's card: the event the DM call credited its words against.
      anchorsOf: (callKey) async => {r'$card'},
      creditedSince: (since) async {
        reads++;
        return credited
            .where((u) => !u.metadata.timeStamp.isBefore(since))
            .toList();
      },
    );
    // The second copy of the same call is known counted before any read.
    expect(reads, 1);
    expect(
      analytics.uniqueConstructCountForUser(me, ConstructTypeEnum.vocab),
      2,
    );
    // Each use once: counting the same call twice would double the XP.
    expect(analytics.xpForUser(me), 2);
  });

  test(
    'a bot call with turn messages and its copy counts each use once',
    () async {
      final start = DateTime.fromMillisecondsSinceEpoch(startedAt);
      // The learner's turn, credited when it was sent, and counted from the
      // turn message itself.
      final turnUse = OneConstructUse(
        useType: ConstructUseTypeEnum.pvc,
        lemma: 'cafe',
        constructType: ConstructTypeEnum.vocab,
        metadata: ConstructUseMetaData(
          roomId: '!session:x',
          timeStamp: start.add(const Duration(seconds: 10)),
          eventId: r'$turn0',
        ),
        category: 'noun',
        form: 'cafe',
        xp: 1,
      );
      final analytics = ActivitySummaryAnalyticsModel()
        ..addConstructs(me, [turnUse]);
      await countOwnCallCopies(
        analytics,
        userId: me,
        copies: [
          {
            'msgtype': 'm.audio',
            'info': {'duration': 60000},
            ActivityCallCopy.marker: {
              'call_key': 'rtc_1',
              'started_at_ms': startedAt,
              'segments': [
                {'text': 'Un cafe', 'at_ms': 10000, 'speaker': me},
              ],
              'outcome': ActivityCallCopy.spokenInTurns,
            },
          },
        ],
        anchorsOf: (callKey) async => const {},
        creditedSince: (since) async => [turnUse],
      );
      expect(analytics.xpForUser(me), 1);
    },
  );
  // An activity call credits its words under the session, where the
  // learner's typed messages are credited too. The count takes the call's
  // words once and never a typed message's again, whether the call is found
  // by its anchor or by its time span.
  test('a call credited under the session counts its words once and no typed '
      'message twice', () async {
    final start = DateTime.fromMillisecondsSinceEpoch(startedAt);
    OneConstructUse use(String lemma, String eventId) => OneConstructUse(
      useType: ConstructUseTypeEnum.pvc,
      lemma: lemma,
      constructType: ConstructTypeEnum.vocab,
      metadata: ConstructUseMetaData(
        roomId: '!session:x',
        timeStamp: start.add(const Duration(seconds: 20)),
        eventId: eventId,
      ),
      category: 'noun',
      form: lemma,
      xp: 1,
    );
    final credited = [
      use('hola', r'$card'),
      // Typed in the session during the call: counted with its message.
      use('gato', r'$typed'),
    ];
    final copy = <String, dynamic>{
      'info': {'duration': 60000},
      'pangea.activity_call': {
        'call_key': callKey,
        'started_at_ms': startedAt,
        'segments': <Map<String, Object?>>[],
      },
    };
    for (final anchors in [
      {r'$card'},
      // Not found: the call's time span is read instead.
      <String>{},
    ]) {
      final analytics = ActivitySummaryAnalyticsModel();
      await countOwnCallCopies(
        analytics,
        userId: me,
        copies: [copy],
        anchorsOf: (_) async => anchors,
        creditedSince: (_) async => credited,
        countedWithMessages: {r'$typed', r'$copy'},
      );
      expect(analytics.xpForUser(me), 1, reason: 'anchors: $anchors');
    }
  });

  // The merged full-call copy is the same call again: never counted as more
  // of the learner's speech, even when the call's uses are right there.
  test('the merged full-call copy adds nothing to the count', () async {
    final start = DateTime.fromMillisecondsSinceEpoch(startedAt);
    final use = OneConstructUse(
      useType: ConstructUseTypeEnum.pvc,
      lemma: 'hola',
      constructType: ConstructTypeEnum.vocab,
      metadata: ConstructUseMetaData(
        roomId: '!session:x',
        timeStamp: start.add(const Duration(seconds: 5)),
        eventId: r'$card',
      ),
      category: 'noun',
      form: 'hola',
      xp: 1,
    );
    final analytics = ActivitySummaryAnalyticsModel();
    await countOwnCallCopies(
      analytics,
      userId: me,
      copies: [
        {
          'msgtype': 'm.audio',
          'info': {'duration': 60000},
          ActivityCallCopy.marker: {
            'call_key': callKey,
            'kind': ActivityCallCopy.mergedKind,
            'dm_merged_event_id': r'$merged',
            'started_at_ms': startedAt,
          },
        },
      ],
      anchorsOf: (_) async => {r'$card'},
      creditedSince: (_) async => [use],
    );
    expect(analytics.xpForUser(me), 0);
  });
}
