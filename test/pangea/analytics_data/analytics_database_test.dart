import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:fluffychat/features/analytics/construct_identifier.dart';
import 'package:fluffychat/features/analytics/construct_type_enum.dart';
import 'package:fluffychat/features/analytics/construct_use_type_enum.dart';
import 'package:fluffychat/features/analytics/xp_values.dart';
import 'package:fluffychat/features/analytics_data/analytics_database.dart';
import 'package:fluffychat/features/analytics_data/analytics_history_load.dart';
import 'package:fluffychat/features/analytics_data/unfinished_upload.dart';
import 'package:fluffychat/features/dosage/dosage_audio_entry.dart';
import 'analytics_fixtures.dart';

/// Golden tests for [AnalyticsDatabase] read/write paths on an in-memory
/// sqflite database. Pins current behavior so later performance stages
/// (batched reads, cheaper XP recompute) can be proven behavior-preserving.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AnalyticsDatabase db;
  late ServerEventFactory events;

  setUpAll(() async {
    events = await ServerEventFactory.create();
  });

  setUp(() async {
    db = await freshDatabase();
  });

  tearDown(() async {
    await db.database?.close();
  });

  tearDownAll(() => events.dispose());

  ConstructIdentifier vocabId(String lemma, [String cat = 'noun']) =>
      ConstructIdentifier(
        lemma: lemma,
        type: ConstructTypeEnum.vocab,
        category: cat,
      );

  group('server analytics writes', () {
    test(
      'updateServerAnalytics stores raw uses and aggregates by construct',
      () async {
        await db.updateServerAnalytics([
          events.event([
            ...usesFor('casa', count: 3, xpEach: 5),
            ...usesFor(
              'Tense',
              count: 2,
              xpEach: 5,
              type: ConstructTypeEnum.morph,
              category: 'tense',
            ),
          ], ts: at(10)),
        ], testLang);

        final vocab = await db.getAggregatedConstructs(
          ConstructTypeEnum.vocab,
          testLang,
        );
        expect(vocab.length, 1);
        expect(vocab.single.lemma, 'casa');
        expect(vocab.single.points, 15);
        expect(vocab.single.numTotalUses, 3);

        final morph = await db.getAggregatedConstructs(
          ConstructTypeEnum.morph,
          testLang,
        );
        expect(morph.length, 1);
        expect(morph.single.category, 'tense');
        expect(morph.single.points, 10);

        expect(await db.getLastEventTimestamp(testLang), at(10));
        expect(await db.getLastUpdated(testLang), isNotNull);
      },
    );

    test(
      'a second event for the same construct merges into the aggregate',
      () async {
        await db.updateServerAnalytics([
          events.event(usesFor('casa', count: 2, xpEach: 5), ts: at(10)),
        ], testLang);
        await db.updateServerAnalytics([
          events.event(
            usesFor('casa', count: 2, xpEach: 5, startMinute: 20),
            ts: at(20),
          ),
        ], testLang);

        final vocab = await db.getAggregatedConstructs(
          ConstructTypeEnum.vocab,
          testLang,
        );
        expect(vocab.single.numTotalUses, 4);
        expect(vocab.single.points, 20);
        expect(vocab.single.uses.first.timeStamp, at(0));
        expect(vocab.single.uses.last.timeStamp, at(21));
        expect(await db.getLastEventTimestamp(testLang), at(20));
      },
    );

    test('an already-stored eventId is ignored', () async {
      final e = events.event(usesFor('casa', count: 2, xpEach: 5), ts: at(10));
      await db.updateServerAnalytics([e], testLang);
      await db.updateServerAnalytics([e], testLang);
      final vocab = await db.getAggregatedConstructs(
        ConstructTypeEnum.vocab,
        testLang,
      );
      expect(vocab.single.numTotalUses, 2);
    });

    // client#10367: history is read newest first, a page at a time.
    test('an event older than the last event timestamp is stored, and the '
        'timestamp stays at the newest', () async {
      await db.updateServerAnalytics([
        events.event(usesFor('casa', count: 1), ts: at(10)),
      ], testLang);
      await db.updateServerAnalytics([
        events.event(usesFor('perro', count: 1), ts: at(5)),
      ], testLang);
      final vocab = await db.getAggregatedConstructs(
        ConstructTypeEnum.vocab,
        testLang,
      );
      expect(vocab.map((c) => c.lemma), unorderedEquals(['casa', 'perro']));
      expect(await db.getLastEventTimestamp(testLang), at(10));
    });

    test('languages are isolated', () async {
      await db.updateServerAnalytics([
        events.event(usesFor('casa', count: 1), ts: at(10)),
      ], 'es');
      await db.updateServerAnalytics([
        events.event(usesFor('house', count: 1), ts: at(10)),
      ], 'en');
      expect(
        (await db.getAggregatedConstructs(
          ConstructTypeEnum.vocab,
          'es',
        )).map((c) => c.lemma),
        ['casa'],
      );
      expect(
        (await db.getAggregatedConstructs(
          ConstructTypeEnum.vocab,
          'en',
        )).map((c) => c.lemma),
        ['house'],
      );
    });

    test('case variants are separate storage keys', () async {
      await db.updateServerAnalytics([
        events.event([
          ...usesFor('Casa', count: 1),
          ...usesFor('casa', count: 1),
        ], ts: at(10)),
      ], testLang);
      final vocab = await db.getAggregatedConstructs(
        ConstructTypeEnum.vocab,
        testLang,
      );
      expect(vocab.length, 2);
    });
  });

  group('local analytics writes', () {
    test('updateLocalAnalytics stores raw uses and local aggregates', () async {
      await db.updateLocalAnalytics(
        usesFor('casa', count: 3, xpEach: 5),
        testLang,
      );
      final local = await db.getLocalUses(testLang);
      expect(local.length, 3);
      expect(await db.getLocalConstructCount(testLang), 1);

      final vocab = await db.getAggregatedConstructs(
        ConstructTypeEnum.vocab,
        testLang,
      );
      expect(vocab.single.points, 15);
    });

    test('server + local aggregates for the same key are merged', () async {
      await db.updateServerAnalytics([
        events.event(usesFor('casa', count: 2, xpEach: 5), ts: at(10)),
      ], testLang);
      await db.updateLocalAnalytics(
        usesFor('casa', count: 2, xpEach: 5, startMinute: 30),
        testLang,
      );
      final vocab = await db.getAggregatedConstructs(
        ConstructTypeEnum.vocab,
        testLang,
      );
      expect(vocab.single.numTotalUses, 4);
      expect(vocab.single.points, 20);
      expect(vocab.single.uses.last.timeStamp, at(31));
    });

    test('clearLocalConstructData with every batch key removes local uses and '
        'aggregates only', () async {
      await db.updateServerAnalytics([
        events.event(usesFor('casa', count: 2, xpEach: 5), ts: at(10)),
      ], testLang);
      await db.updateLocalAnalytics(usesFor('perro', count: 2), testLang);
      final batchKeys = (await db.getLocalUseBatches(testLang)).keys;
      await db.clearLocalConstructData(testLang, batchKeys: batchKeys);

      expect(await db.getLocalUses(testLang), isEmpty);
      final vocab = await db.getAggregatedConstructs(
        ConstructTypeEnum.vocab,
        testLang,
      );
      expect(vocab.map((c) => c.lemma), ['casa']);
    });

    test('clearLocalConstructData cuts a trimmed batch down to its unsent '
        'uses', () async {
      await db.updateLocalAnalytics(usesFor('perro', count: 3), testLang);
      final batch = (await db.getLocalUseBatches(testLang)).entries.single;

      await db.clearLocalConstructData(
        testLang,
        batchKeys: const [],
        trimmedBatches: {batch.key: batch.value.sublist(2)},
      );

      final remaining = await db.getLocalUseBatches(testLang);
      expect(remaining.keys, [batch.key]);
      expect(remaining[batch.key], hasLength(1));
      final vocab = await db.getAggregatedConstructs(
        ConstructTypeEnum.vocab,
        testLang,
      );
      expect(vocab.single.numTotalUses, 1);
    });

    test(
      'clearLocalConstructData keeps batches written after the flush snapshot '
      'and rebuilds their aggregates (#7720)',
      () async {
        await db.updateServerAnalytics([
          events.event(usesFor('casa', count: 2, xpEach: 5), ts: at(10)),
        ], testLang);
        await db.updateLocalAnalytics(usesFor('perro', count: 2), testLang);
        // The batches an in-flight upload would have snapshotted.
        final sentKeys = (await db.getLocalUseBatches(testLang)).keys.toList();
        // A batch recorded while that upload is in flight, plus another
        // language's batch — neither may be touched by the clear.
        await db.updateLocalAnalytics(
          usesFor('gato', count: 3, xpEach: 5, startMinute: 30),
          testLang,
        );
        await db.updateLocalAnalytics(usesFor('house', count: 1), 'en');

        await db.clearLocalConstructData(testLang, batchKeys: sentKeys);

        final localLemmas = (await db.getLocalUses(
          testLang,
        )).map((u) => u.lemma);
        expect(localLemmas, everyElement('gato'));
        expect(localLemmas.length, 3);

        final vocab = await db.getAggregatedConstructs(
          ConstructTypeEnum.vocab,
          testLang,
        );
        expect(vocab.map((c) => c.lemma).toSet(), {'casa', 'gato'});
        expect(vocab.firstWhere((c) => c.lemma == 'gato').points, 15);

        expect((await db.getLocalUses('en')).map((u) => u.lemma), ['house']);
        expect(
          (await db.getAggregatedConstructs(
            ConstructTypeEnum.vocab,
            'en',
          )).map((c) => c.lemma),
          ['house'],
        );
      },
    );

    test('an audio entry waits with the batches, duration intact, and leaves '
        'nothing once uploaded', () async {
      final entry = DosageAudioEntry.use(
        id: 'call:one',
        category: DosageAudioEntry.callCategory,
        durMs: 60000,
        ts: at(0),
      )!;

      await db.updateLocalAnalytics([entry], testLang);

      final batches = await db.getLocalUseBatches(testLang);
      expect(batches.values.single.single.toJson(), entry.toJson());

      await db.clearLocalConstructData(
        testLang,
        batchKeys: batches.keys.toList(),
      );

      expect(await db.getLocalUses(testLang), isEmpty);
      expect(
        await db.getAggregatedConstructs(ConstructTypeEnum.vocab, testLang),
        isEmpty,
      );
    });

    test('an unfinished upload is kept per language, through a refill from '
        'the server, until a clear removes it', () async {
      expect(await db.hasUnfinishedUpload(), isFalse);

      await db.saveUnfinishedUpload(testLang, UnfinishedUpload(at(1), {'\$a'}));
      await db.clearServerData();

      final stored = await db.getUnfinishedUpload(testLang);
      expect(stored?.startedAt, at(1));
      expect(stored?.settledEventIds, {'\$a'});
      expect(await db.getUnfinishedUpload('fr'), isNull);
      expect(await db.hasUnfinishedUpload(), isTrue);

      await db.clearLocalConstructData(
        testLang,
        batchKeys: [],
        unfinishedUpload: stored!.settling(['\$b']),
      );
      expect((await db.getUnfinishedUpload(testLang))?.settledEventIds, {
        '\$a',
        '\$b',
      });

      await db.clearLocalConstructData(testLang, batchKeys: []);
      expect(await db.hasUnfinishedUpload(), isFalse);
    });

    test('a clear that fails keeps the batches and the record of their upload, '
        'so the next upload still checks them', () async {
      await db.updateLocalAnalytics(usesFor('perro', count: 1), testLang);
      await db.saveUnfinishedUpload(testLang, UnfinishedUpload(at(1)));
      final keys = (await db.getLocalUseBatches(testLang)).keys;
      await db.database!.execute(
        'CREATE TRIGGER refuse BEFORE DELETE ON box_local_constructs '
        "BEGIN SELECT RAISE(ABORT, 'refused'); END",
      );

      await expectLater(
        db.clearLocalConstructData(testLang, batchKeys: keys),
        throwsA(isA<DatabaseException>()),
      );

      expect(await db.getLocalUseBatches(testLang), hasLength(1));
      expect((await db.getUnfinishedUpload(testLang))?.startedAt, at(1));
    });

    test('batches written back-to-back never share a storage key', () async {
      for (var i = 0; i < 10; i++) {
        await db.updateLocalAnalytics(usesFor('w$i', count: 1), testLang);
      }
      expect(await db.getLocalConstructCount(testLang), 10);
      expect((await db.getLocalUses(testLang)).length, 10);
    });

    test('getLocalUseBatches keys each batch to its own uses', () async {
      await db.updateLocalAnalytics(usesFor('perro', count: 2), testLang);
      await db.updateLocalAnalytics(
        usesFor('gato', count: 1, startMinute: 30),
        testLang,
      );
      final batches = await db.getLocalUseBatches(testLang);
      expect(batches.length, 2);
      expect(
        batches.values.map((uses) => uses.map((u) => u.lemma).toSet()).toList(),
        containsAll([
          {'perro'},
          {'gato'},
        ]),
      );
    });
  });

  group('getConstructUse(s)', () {
    test(
      'merges server + local for one id and returns empty for unknown',
      () async {
        await db.updateServerAnalytics([
          events.event(usesFor('casa', count: 2, xpEach: 5), ts: at(10)),
        ], testLang);
        await db.updateLocalAnalytics(
          usesFor('casa', count: 1, xpEach: 5, startMinute: 30),
          testLang,
        );

        final c = await db.getConstructUse([vocabId('casa')], testLang);
        expect(c.numTotalUses, 3);
        expect(c.points, 15);

        final none = await db.getConstructUse([vocabId('nada')], testLang);
        expect(none.numTotalUses, 0);
        expect(none.lemma, 'nada');
        expect(none.category, 'noun');
      },
    );

    test('grouped ids (case variants) merge into one construct', () async {
      await db.updateServerAnalytics([
        events.event([
          ...usesFor('Casa', count: 1, xpEach: 5),
          ...usesFor('casa', count: 1, xpEach: 5, startMinute: 5),
        ], ts: at(10)),
      ], testLang);
      final c = await db.getConstructUse([
        vocabId('Casa'),
        vocabId('casa'),
      ], testLang);
      expect(c.numTotalUses, 2);
      expect(c.lemma, 'Casa');
      expect(c.points, 10);
    });

    test(
      'getConstructUses: an empty group yields an empty construct for the key',
      () async {
        final result = await db.getConstructUses({
          vocabId('nada'): [],
        }, testLang);
        expect(result[vocabId('nada')]!.numTotalUses, 0);
        expect(result[vocabId('nada')]!.lemma, 'nada');
      },
    );

    test(
      'getConstructUses handles a large batch (> the 1000-key sql limit)',
      () async {
        final ids = List.generate(1200, (i) => vocabId('w$i'));
        await db.updateServerAnalytics([
          events.event([
            for (var i = 0; i < 1200; i += 3)
              ...usesFor('w$i', count: 1, xpEach: 5),
          ], ts: at(10)),
        ], testLang);
        final result = await db.getConstructUses({
          for (final id in ids) id: [id],
        }, testLang);
        expect(result.length, 1200);
        expect(result[vocabId('w0')]!.points, 5);
        expect(result[vocabId('w1')]!.points, 0);
        expect(result[vocabId('w1197')]!.points, 5);
      },
    );

    test('getConstructUses returns one entry per requested key', () async {
      await db.updateServerAnalytics([
        events.event([
          ...usesFor('casa', count: 2, xpEach: 5),
          ...usesFor('perro', count: 1, xpEach: 5),
        ], ts: at(10)),
      ], testLang);
      final result = await db.getConstructUses({
        vocabId('casa'): [vocabId('casa')],
        vocabId('perro'): [vocabId('perro')],
        vocabId('gato'): [vocabId('gato')],
      }, testLang);
      expect(result.length, 3);
      expect(result[vocabId('casa')]!.points, 10);
      expect(result[vocabId('perro')]!.points, 5);
      expect(result[vocabId('gato')]!.points, 0);
    });
  });

  group('getUses', () {
    Future<void> seed() async {
      // server: two events, oldest first
      await db.updateServerAnalytics([
        events.event(
          usesFor('casa', count: 3, xpEach: 5, roomId: '!a'),
          ts: at(10),
        ),
      ], testLang);
      await db.updateServerAnalytics([
        events.event(
          usesFor(
            'perro',
            count: 3,
            xpEach: 5,
            startMinute: 20,
            roomId: '!b',
            useType: ConstructUseTypeEnum.wa,
          ),
          ts: at(25),
        ),
      ], testLang);
      // local: newest
      await db.updateLocalAnalytics(
        usesFor('gato', count: 2, xpEach: 5, startMinute: 40, roomId: '!a'),
        testLang,
      );
    }

    test(
      'returns local uses first, then server uses newest event first',
      () async {
        await seed();
        final uses = await db.getUses(testLang);
        expect(uses.map((u) => u.lemma).toList(), [
          'gato', 'gato', // local, newest first
          'perro', 'perro', 'perro', // newest server event
          'casa', 'casa', 'casa',
        ]);
        expect(uses[0].timeStamp, at(41));
        expect(uses[2].timeStamp, at(22));
      },
    );

    test('count truncates', () async {
      await seed();
      final uses = await db.getUses(testLang, count: 4);
      expect(uses.length, 4);
      expect(uses.map((u) => u.lemma).toList(), [
        'gato',
        'gato',
        'perro',
        'perro',
      ]);
    });

    test('roomId filters', () async {
      await seed();
      final uses = await db.getUses(testLang, roomId: '!a');
      expect(uses.map((u) => u.lemma).toSet(), {'gato', 'casa'});
      expect(uses.length, 5);
    });

    test('types filters', () async {
      await seed();
      final uses = await db.getUses(testLang, types: [ConstructUseTypeEnum.wa]);
      expect(uses.map((u) => u.lemma).toSet(), {'perro'});
    });

    test('since excludes older uses', () async {
      await seed();
      final uses = await db.getUses(testLang, since: at(21));
      // gato (40,41), perro (21,22) — casa (0..2) and perro@20 excluded
      expect(uses.map((u) => u.timeStamp).toList(), [
        at(41),
        at(40),
        at(22),
        at(21),
      ]);
    });

    test('since at epoch returns everything', () async {
      await seed();
      final uses = await db.getUses(
        testLang,
        since: DateTime.fromMillisecondsSinceEpoch(0),
      );
      expect(uses.length, 8);
    });

    test('count across many server events stops at the right use', () async {
      // 150 one-use events > the 64-key read chunk; newest event first.
      for (var i = 0; i < 150; i++) {
        await db.updateServerAnalytics([
          events.event(usesFor('w$i', count: 1, startMinute: i), ts: at(i)),
        ], testLang);
      }
      final uses = await db.getUses(testLang, count: 70);
      expect(uses.length, 70);
      expect(uses.first.lemma, 'w149');
      expect(uses.last.lemma, 'w80');
      expect(
        uses.map((u) => u.timeStamp).toList(),
        List.generate(70, (i) => at(149 - i)),
      );

      final all = await db.getUses(testLang);
      expect(all.length, 150);
      expect(all.last.lemma, 'w0');
    });

    test('since keeps uses in an event whose server timestamp trails them '
        '(client clock ahead) inside the skew allowance', () async {
      // Event stamped at minute 0 by the server, but the client-stamped uses
      // inside it are at minute 30 and 31.
      await db.updateServerAnalytics([
        events.event(
          usesFor('adelantado', count: 2, startMinute: 30),
          ts: at(0),
        ),
      ], testLang);
      // A genuinely old event, well outside the allowance.
      await db.updateServerAnalytics([
        events.event(
          usesFor('viejo', count: 1, startMinute: 0),
          ts: at(60 * 24 * 3),
        ),
      ], testLang);
      final uses = await db.getUses(testLang, since: at(31));
      expect(uses.map((u) => u.lemma).toList(), ['adelantado']);
      expect(uses.single.timeStamp, at(31));

      // Far beyond the allowance: an event 2 days older than `since` is not
      // read at all, so its uses can never appear.
      final later = await db.getUses(testLang, since: at(60 * 24 * 2 + 30));
      expect(later, isEmpty);
    });

    test(
      'roomId / types filters give the same result as filtering afterwards',
      () async {
        await seed();
        final all = await db.getUses(testLang);
        final expected = all
            .where(
              (u) =>
                  u.metadata.roomId == '!a' &&
                  u.useType == ConstructUseTypeEnum.corPA,
            )
            .toList();
        final filtered = await db.getUses(
          testLang,
          roomId: '!a',
          types: [ConstructUseTypeEnum.corPA],
        );
        expect(
          filtered.map((u) => u.timeStamp),
          expected.map((u) => u.timeStamp),
        );
        expect(filtered, isNotEmpty);
      },
    );

    test('empty database returns empty', () async {
      expect(await db.getUses(testLang), isEmpty);
      expect(await db.getUses(testLang, count: 5, roomId: '!x'), isEmpty);
    });
  });

  group('derived stats', () {
    test('defaults, totalXP and offset', () async {
      final initial = await db.getDerivedStats(testLang);
      expect(initial.totalXP, 0);
      expect(initial.level, 1);

      await db.updateTotalXP(1000, testLang);
      expect((await db.getDerivedStats(testLang)).totalXP, 1000);

      await db.updateXPOffset(50, testLang);
      final s = await db.getDerivedStats(testLang);
      expect(s.totalXP, 1050);
      expect(s.offset, 50);

      // total update keeps offset
      await db.updateTotalXP(10, testLang);
      expect((await db.getDerivedStats(testLang)).totalXP, 60);
    });

    test('metadata keys round-trip', () async {
      await db.updateUserID(testUserId);
      await db.updateCurrentLanguage('es');
      await db.updateAnalyticsRoomId('!room');
      expect(await db.getUserID(), testUserId);
      expect(await db.getCurrentLanguage(), 'es');
      expect(await db.getAnalyticsRoomId(), '!room');
    });
  });

  group('getAggregateXPSums', () {
    /// The reference: uncapped per-row xp via full deserialization.
    Future<Map<String, int>> referenceSums(ConstructTypeEnum type) async {
      final out = <String, int>{};
      for (final c in await db.getAggregatedConstructs(type, testLang)) {
        out[c.id.storageKey] =
            (out[c.id.storageKey] ?? 0) + c.uses.fold(0, (t, u) => t + u.xp);
      }
      return out;
    }

    Map<String, int> byKey(List<({ConstructIdentifier id, int xp})> rows) {
      final out = <String, int>{};
      for (final r in rows) {
        out[r.id.storageKey] = (out[r.id.storageKey] ?? 0) + r.xp;
      }
      return out;
    }

    test('empty database yields no rows', () async {
      expect(
        await db.getAggregateXPSums(ConstructTypeEnum.vocab, testLang),
        isEmpty,
      );
    });

    test('matches full deserialization: negatives, over-cap, server+local, '
        'case variants, morphs, other language', () async {
      await db.updateServerAnalytics([
        events.event([
          ...usesFor('casa', count: 30, xpEach: 5), // 150 uncapped
          ...usesFor('Casa', count: 2, xpEach: 5), // case variant row
          ...usesFor('perro', count: 3, xpEach: 5),
          use(lemma: 'perro', ts: at(50), xp: -20), // negative
          ...usesFor(
            'Pres',
            count: 4,
            xpEach: 5,
            type: ConstructTypeEnum.morph,
            category: 'tense',
          ),
          use(
            lemma: 'Past',
            ts: at(1),
            xp: -3,
            type: ConstructTypeEnum.morph,
            category: 'tense',
          ),
        ], ts: at(60)),
      ], testLang);
      // local rows for an existing and a new key
      await db.updateLocalAnalytics([
        ...usesFor('casa', count: 2, xpEach: 5, startMinute: 100),
        ...usesFor('gato', count: 1, xpEach: 7, startMinute: 100),
      ], testLang);
      // another language must not leak in
      await db.updateServerAnalytics([
        events.event(usesFor('house', count: 4), ts: at(60)),
      ], 'en');

      for (final type in ConstructTypeEnum.values) {
        final rows = await db.getAggregateXPSums(type, testLang);
        expect(byKey(rows), await referenceSums(type), reason: type.name);
      }

      // spot-check the raw values themselves
      final vocab = byKey(
        await db.getAggregateXPSums(ConstructTypeEnum.vocab, testLang),
      );
      expect(vocab[vocabId('casa').storageKey], 160); // 150 server + 10 local
      expect(vocab[vocabId('Casa').storageKey], 10);
      expect(vocab[vocabId('perro').storageKey], -5);
      expect(vocab[vocabId('gato').storageKey], 7);
      expect(vocab.containsKey(vocabId('house').storageKey), isFalse);
      // server and local rows for casa are separate rows
      final casaRows = (await db.getAggregateXPSums(
        ConstructTypeEnum.vocab,
        testLang,
      )).where((r) => r.id.storageKey == vocabId('casa').storageKey);
      expect(casaRows.length, 2);
    });

    test('matches full deserialization for uses stored without xp', () async {
      await db.updateServerAnalytics([
        events.event([
          for (final useType in ConstructUseTypeEnum.values)
            use(lemma: useType.name, useType: useType, ts: at(1)),
        ], ts: at(60)),
      ], testLang);
      // The app fills in a missing xp before it stores a use, so take it out
      // of the stored rows.
      const table = 'box_aggregated_server_vocab_constructs';
      final sqlite = db.database!;
      for (final row in await sqlite.query(table)) {
        final value = jsonDecode(row['v'] as String);
        for (final use in value['uses']) {
          use.remove('xp');
        }
        await sqlite.update(
          table,
          {'v': jsonEncode(value)},
          where: 'k = ?',
          whereArgs: [row['k']],
        );
      }
      db = await AnalyticsDatabase.init(
        'analytics_test',
        database: sqlite,
        sqfliteFactory: databaseFactoryFfi,
      );

      final sums = byKey(
        await db.getAggregateXPSums(ConstructTypeEnum.vocab, testLang),
      );
      expect(sums, await referenceSums(ConstructTypeEnum.vocab));
      expect(sums[vocabId('incWL').storageKey], -2);
      expect(sums[vocabId('wa').storageKey], 3);
    });
  });

  group('getAggregateIds', () {
    /// Reference: identifiers of the rows getAggregatedConstructs yields, in
    /// its order, keeping only rows with uses.
    Future<List<ConstructIdentifier>> reference(ConstructTypeEnum type) async =>
        [
          for (final c in await db.getAggregatedConstructs(type, testLang))
            if (c.numTotalUses > 0) c.id,
        ];

    test('empty database yields nothing', () async {
      expect(
        await db.getAggregateIds(ConstructTypeEnum.vocab, testLang),
        isEmpty,
      );
    });

    test('same ids, same order as the full read; server+local collapse; '
        'local-only appended; other language excluded', () async {
      await db.updateServerAnalytics([
        events.event([
          ...usesFor('casa', count: 2),
          ...usesFor('Casa', count: 1),
          ...usesFor('perro', count: 1),
          ...usesFor(
            'Pres',
            count: 2,
            type: ConstructTypeEnum.morph,
            category: 'tense',
          ),
        ], ts: at(10)),
      ], testLang);
      await db.updateLocalAnalytics([
        ...usesFor('casa', count: 1, startMinute: 50), // also on server
        ...usesFor('gato', count: 1, startMinute: 50), // local only
      ], testLang);
      await db.updateServerAnalytics([
        events.event(usesFor('house', count: 1), ts: at(10)),
      ], 'en');

      for (final type in ConstructTypeEnum.values) {
        final ids = await db.getAggregateIds(type, testLang);
        expect(ids, await reference(type), reason: type.name);
      }
      final vocab = await db.getAggregateIds(ConstructTypeEnum.vocab, testLang);
      expect(vocab.map((i) => i.lemma).toSet(), {
        'casa',
        'Casa',
        'perro',
        'gato',
      });
      expect(
        vocab.last.lemma,
        'gato',
      ); // local-only rows come after server rows
      expect(vocab.where((i) => i.lemma == 'casa').length, 1);
    });
  });

  group('recompute-equivalent fold', () {
    test('sum of capped points across aggregates', () async {
      await db.updateServerAnalytics([
        events.event([
          ...usesFor('casa', count: 30, xpEach: 5), // capped → 100
          ...usesFor('perro', count: 3, xpEach: 5), // 15
          ...usesFor(
            'Pres',
            count: 4,
            xpEach: 5,
            type: ConstructTypeEnum.morph,
            category: 'tense',
          ), // 20
        ], ts: at(60)),
      ], testLang);
      final vocab = await db.getAggregatedConstructs(
        ConstructTypeEnum.vocab,
        testLang,
      );
      final morph = await db.getAggregatedConstructs(
        ConstructTypeEnum.morph,
        testLang,
      );
      final total = [...vocab, ...morph].fold(0, (t, c) => t + c.points);
      expect(total, kXpForFlower + 15 + 20);
    });
  });

  group('history load (client#10367, client#10364)', () {
    Future<List<String>> lemmas(AnalyticsDatabase db) async => [
      for (final construct in await db.getAggregatedConstructs(
        ConstructTypeEnum.vocab,
        testLang,
      ))
        construct.lemma,
    ];

    test('a page and the place to read on from are stored together', () async {
      expect(await db.getHistoryLoad(testLang), isNull);

      await db.updateServerAnalytics(
        [events.event(usesFor('casa', count: 1), ts: at(10))],
        testLang,
        historyLoad: const AnalyticsHistoryLoad(
          complete: false,
          predatesRecord: false,
          resumeFrom: 'older',
        ),
      );

      final load = await db.getHistoryLoad(testLang);
      expect(load?.complete, isFalse);
      expect(load?.resumeFrom, 'older');
    });

    test('a page of events the store already holds still moves the place to '
        'read on from', () async {
      final event = events.event(usesFor('casa', count: 1), ts: at(10));
      await db.updateServerAnalytics([event], testLang);

      await db.updateServerAnalytics(
        [event],
        testLang,
        historyLoad: const AnalyticsHistoryLoad(
          complete: false,
          predatesRecord: true,
          resumeFrom: 'older',
        ),
      );

      expect((await db.getHistoryLoad(testLang))?.resumeFrom, 'older');
      expect(
        (await db.getAggregatedConstructs(
          ConstructTypeEnum.vocab,
          testLang,
        )).single.numTotalUses,
        1,
      );
    });

    test('a record stored before the time owed was kept still reads', () {
      final load = AnalyticsHistoryLoad.fromJsonString(
        '{"complete":true,"resume_from":null,"predates_record":false}',
      );

      expect(load.complete, isTrue);
      expect(load.newerOwedSince, isNull);
    });

    test('the time owed is stored as an instant', () {
      final load = AnalyticsHistoryLoad.fromJsonString(
        const AnalyticsHistoryLoad.finished()
            .owingNewerSince(at(9).toLocal())
            .toJsonString(),
      );

      expect(load.newerOwedSince, at(9));
    });

    test('clearing the server data clears the record with it', () async {
      await db.saveHistoryLoad(testLang, const AnalyticsHistoryLoad.finished());

      await db.clearServerData();

      expect(await db.getHistoryLoad(testLang), isNull);
    });

    test('a write that fails partway stores none of its events, and the '
        'retry gives what an uninterrupted load gives', () async {
      final first = events.event(usesFor('casa', count: 1), ts: at(10));
      final second = events.event(usesFor('perro', count: 30), ts: at(20));
      await db.updateServerAnalytics([first], testLang);

      // The last table written: the events and totals go in before it fails.
      await db.database!.execute('DROP TABLE box_last_event_timestamp');
      await expectLater(
        db.updateServerAnalytics([second], testLang),
        throwsA(isA<DatabaseException>()),
      );

      expect(await lemmas(db), ['casa']);
      expect((await db.getUses(testLang)).map((use) => use.lemma).toSet(), {
        'casa',
      }, reason: 'uses stored without their totals would have no XP limit');

      await db.database!.execute(
        'CREATE TABLE box_last_event_timestamp '
        '(k TEXT PRIMARY KEY NOT NULL, v TEXT)',
      );
      await db.updateServerAnalytics([second], testLang);

      final uninterrupted = await freshDatabase(name: 'uninterrupted');
      addTearDown(() => uninterrupted.database?.close());
      await uninterrupted.updateServerAnalytics([first, second], testLang);
      expect(
        await db.getAggregateXPSums(ConstructTypeEnum.vocab, testLang),
        unorderedEquals(
          await uninterrupted.getAggregateXPSums(
            ConstructTypeEnum.vocab,
            testLang,
          ),
        ),
      );
    });

    test('a store with uses and no per-word totals is repaired, and keeps the '
        'uses that have not uploaded', () async {
      await db.updateServerAnalytics([
        events.event([
          ...usesFor('casa', count: 30),
          ...usesFor(
            'Tense',
            count: 2,
            type: ConstructTypeEnum.morph,
            category: 'tense',
          ),
        ], ts: at(40)),
      ], testLang);
      await db.updateLocalAnalytics(
        usesFor('gato', count: 1, startMinute: 50),
        testLang,
      );
      final vocabBefore = await db.getAggregateXPSums(
        ConstructTypeEnum.vocab,
        testLang,
      );
      final morphBefore = await db.getAggregateXPSums(
        ConstructTypeEnum.morph,
        testLang,
      );
      // What a load cut short left behind before client#10364.
      await db.database!.delete('box_aggregated_server_vocab_constructs');
      await db.database!.delete('box_aggregated_server_morph_constructs');
      db.clearQuickAccessCaches();
      expect(await lemmas(db), ['gato']);

      await db.rebuildServerAggregates(testLang);

      expect(
        await db.getAggregateXPSums(ConstructTypeEnum.vocab, testLang),
        unorderedEquals(vocabBefore),
      );
      expect(
        await db.getAggregateXPSums(ConstructTypeEnum.morph, testLang),
        unorderedEquals(morphBefore),
      );
      expect((await db.getLocalUses(testLang)).map((use) => use.lemma), [
        'gato',
      ]);
      expect((await db.getHistoryLoad(testLang))?.complete, isTrue);
    });
  });

  /// A raw write that fails must reach the caller. `addAnalytics` credits a
  /// use once and only once, so a write it is told succeeded is never retried
  /// — the uses would be neither uploaded nor recoverable (#8537).
  ///
  /// Each test drops only the raw table, leaving the aggregate tables intact,
  /// so the failure is isolated to the raw write. The preceding successful
  /// call warms the box key cache, which keeps the drop off the read path.
  group('raw write failures surface to the caller', () {
    test('updateLocalAnalytics rethrows a failed raw local write', () async {
      await db.updateLocalAnalytics(usesFor('casa', count: 1), testLang);

      await db.database!.execute('DROP TABLE box_local_constructs');

      await expectLater(
        db.updateLocalAnalytics(usesFor('perro', count: 1), testLang),
        throwsA(isA<DatabaseException>()),
      );
    });

    test('updateServerAnalytics rethrows a failed raw server write', () async {
      await db.updateServerAnalytics([
        events.event(usesFor('casa', count: 1), ts: at(10)),
      ], testLang);

      await db.database!.execute('DROP TABLE box_server_constructs');

      await expectLater(
        db.updateServerAnalytics([
          events.event(usesFor('perro', count: 1), ts: at(20)),
        ], testLang),
        throwsA(isA<DatabaseException>()),
      );
    });
  });

  test('a read that overlaps a load of server events never leaves the old '
      'totals for the next load to build on', () async {
    final words = [for (var i = 0; i < 30; i++) 'w$i'];
    load(int minute, String id) => [
      events.event(
        [for (final w in words) ...usesFor(w, count: 1, startMinute: minute)],
        ts: at(minute + 5),
        eventId: id,
      ),
    ];
    final ids = {
      for (final w in [...words, 'missing']) vocabId(w): [vocabId(w)],
    };

    // The read starts a different number of turns into the load each run.
    for (var run = 0; run < 60; run++) {
      final store = await freshDatabase(name: 'overlap_$run');
      await store.updateServerAnalytics(load(0, '\$a_$run'), testLang);
      store.clearQuickAccessCaches();

      final loading = store.updateServerAnalytics(
        load(20, '\$b_$run'),
        testLang,
      );
      for (var turn = 0; turn < run % 20; turn++) {
        await Future<void>.delayed(Duration.zero);
      }
      await store.getConstructUses(ids, testLang);
      await loading;

      await store.updateServerAnalytics(load(40, '\$c_$run'), testLang);
      store.clearQuickAccessCaches();
      final stored = await store.getConstructUse([vocabId('w0')], testLang);
      expect(stored.numTotalUses, 3, reason: 'run $run');
      await store.database?.close();
    }
  });

  /// Lets a read start a different number of turns into [write] each run.
  Future<void> overlap(
    int run,
    Future<void> write,
    Future<void> Function() read,
  ) async {
    for (var turn = 0; turn < run % 20; turn++) {
      await Future<void>.delayed(Duration.zero);
    }
    await read();
    await write;
  }

  test('a read of the word list that overlaps a load of server events '
      'never leaves the list without the new words', () async {
    for (var run = 0; run < 60; run++) {
      final store = await freshDatabase(name: 'overlap_keys_$run');
      await store.updateServerAnalytics([
        events.event(usesFor('casa', count: 1), ts: at(5)),
      ], testLang);
      store.clearQuickAccessCaches();

      await overlap(
        run,
        store.updateServerAnalytics([
          events.event([
            for (var i = 0; i < 30; i++) ...usesFor('w$i', count: 1),
          ], ts: at(25)),
        ], testLang),
        () => store.getAggregateXPSums(ConstructTypeEnum.vocab, testLang),
      );

      expect(
        await store.getAggregateXPSums(ConstructTypeEnum.vocab, testLang),
        hasLength(31),
        reason: 'run $run',
      );
      await store.database?.close();
    }
  });

  test('a read that overlaps a rebuild of the totals never leaves the old '
      'totals for the next load to build on', () async {
    final ids = {
      vocabId('casa'): [vocabId('casa')],
    };
    for (var run = 0; run < 60; run++) {
      final store = await freshDatabase(name: 'overlap_rebuild_$run');
      await store.updateServerAnalytics([
        events.event(usesFor('casa', count: 1), ts: at(5)),
      ], testLang);
      // A page of a history load: stored without its totals.
      await store.updateServerAnalytics(
        [events.event(usesFor('casa', count: 1, startMinute: 20), ts: at(25))],
        testLang,
        buildTotals: false,
      );
      store.clearQuickAccessCaches();

      await overlap(
        run,
        store.rebuildServerAggregates(testLang),
        () => store.getConstructUses(ids, testLang),
      );

      await store.updateServerAnalytics([
        events.event(usesFor('casa', count: 1, startMinute: 40), ts: at(45)),
      ], testLang);
      store.clearQuickAccessCaches();
      final stored = await store.getConstructUse([vocabId('casa')], testLang);
      expect(stored.numTotalUses, 3, reason: 'run $run');
      await store.database?.close();
    }
  });

  test('a read that overlaps a clear never brings back the uses the clear '
      'trimmed from a batch', () async {
    for (var run = 0; run < 60; run++) {
      final store = await freshDatabase(name: 'overlap_clear_$run');
      await store.updateLocalAnalytics(usesFor('perro', count: 3), testLang);
      final batch = (await store.getLocalUseBatches(testLang)).entries.single;
      store.clearQuickAccessCaches();
      // The key list cached, so the overlapping read goes straight to the
      // batch.
      await store.getLocalUseLanguages();

      await overlap(
        run,
        store.clearLocalConstructData(
          testLang,
          batchKeys: const [],
          trimmedBatches: {batch.key: batch.value.sublist(2)},
        ),
        () => store.getLocalUseBatches(testLang),
      );

      final remaining = await store.getLocalUseBatches(testLang);
      expect(remaining[batch.key], hasLength(1), reason: 'run $run');
      await store.database?.close();
    }
  });
}
