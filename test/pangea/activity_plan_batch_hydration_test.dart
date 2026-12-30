import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_storage/get_storage.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:fluffychat/features/activity_sessions/activity_plan_fetch_request.dart';
import 'package:fluffychat/features/activity_sessions/activity_plan_repo.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'fake_pangea_controller.dart';

/// Hydration travels in ONE request per screen.
///
/// A course screen shows one activity per session room and used to fetch one
/// plan per room, which is what made a single screen cost dozens of round trips
/// (devops postmortem 2026-08-04, action A5). The queue now drains into
/// `POST /v2/activity/batch`.
///
/// The properties worth defending are the ones a naive batching would quietly
/// drop: a removed activity must still be recorded as removed, a failed read
/// must stay retryable rather than be taken as a verdict, and known-dead ids
/// must not travel at all.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final tempDir = Directory.systemTemp.createTempSync('plan_batch_test');
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        (methodCall) async => tempDir.path,
      );

  var clock = DateTime(2026, 9, 13, 12);
  final repo = ActivityPlanRepo.instance;

  setUpAll(() async {
    MatrixState.pangeaController = FakePangeaController(
      accessToken: 'test-token',
    );
    dotenv.testLoad(mergeWith: {'CHOREO_API': 'https://choreo.test'});
    await GetStorage.init('env_override');
    await GetStorage.init('activity_plan_storage');
  });

  setUp(() {
    clock = DateTime(2026, 9, 13, 12);
    ActivityPlanRepo.now = () => clock;
    repo.resetForTesting();
  });

  tearDownAll(() => ActivityPlanRepo.now = DateTime.now);

  Future<void> settle() =>
      Future<void>.delayed(const Duration(milliseconds: 20));

  Map<String, dynamic> planBody(String id) => {
    'activity_id': id,
    'roles': [
      {'role_id': 'r1', 'name': 'Cliente'},
    ],
  };

  /// Runs [body] against a mock backend, recording every request that left.
  Future<List<http.Request>> capture(
    Future<http.Response> Function(http.Request) handler,
    Future<void> Function() body,
  ) async {
    final seen = <http.Request>[];
    await http.runWithClient(body, () {
      return MockClient((request) {
        seen.add(request);
        return handler(request);
      });
    });
    return seen;
  }

  Future<http.Response> batchOf({
    List<String> found = const [],
    List<String> removed = const [],
    List<String> unavailable = const [],
  }) async => http.Response(
    jsonEncode({
      'activities': {
        for (final id in found)
          id: {'plan': planBody(id), 'l1': 'en', 'version_id': 'v1'},
      },
      'removed': removed,
      'unavailable': unavailable,
    }),
    200,
  );

  group('one screen is one request', () {
    test('a queued backlog drains into a single batch call', () async {
      final ids = [for (var i = 0; i < 12; i++) 'batch-$i'];

      final requests = await capture((_) => batchOf(found: ids), () async {
        for (final id in ids) {
          repo.ensure(id, l1: 'en');
        }
        await settle();
      });

      expect(
        requests.length,
        1,
        reason: '12 activities used to cost 12 round trips',
      );
      expect(requests.single.method, 'POST');
      expect(requests.single.url.path, endsWith('/v2/activity/batch'));

      final sent = jsonDecode(requests.single.body) as Map<String, dynamic>;
      expect((sent['activity_ids'] as List).length, 12);
      expect(sent['l1'], 'en');
    });

    test('every plan in the batch lands in the cache', () async {
      final ids = ['land-a', 'land-b', 'land-c'];

      await capture((_) => batchOf(found: ids), () async {
        for (final id in ids) {
          repo.ensure(id, l1: 'en');
        }
        await settle();
      });

      for (final id in ids) {
        expect(
          repo.cachedPlan(id, l1: 'en')?.activityId,
          id,
          reason: 'a batched read must populate the cache the single read does',
        );
      }
    });

    test('a pinned version rides along per activity', () async {
      final requests = await capture(
        (_) => batchOf(found: ['pin-a']),
        () async {
          repo.ensure('pin-a', l1: 'en', version: 'v' * 32);
          repo.ensure('pin-b', l1: 'en');
          await settle();
        },
      );

      final sent = jsonDecode(requests.single.body) as Map<String, dynamic>;
      expect(sent['versions'], {'pin-a': 'v' * 32});
    });
  });

  group('one activity cannot speak for another', () {
    test('a removed id is recorded, its batch-mates are not', () async {
      final requests = await capture(
        (_) => batchOf(found: ['keep-1'], removed: ['gone-1']),
        () async {
          repo.ensure('keep-1', l1: 'en');
          repo.ensure('gone-1', l1: 'en');
          await settle();
        },
      );
      expect(requests.length, 1);

      expect(await repo.isConfirmedRemoved('gone-1'), isTrue);
      expect(await repo.isConfirmedRemoved('keep-1'), isFalse);
      expect(repo.cachedPlan('keep-1', l1: 'en'), isNotNull);
    });

    test('an unavailable id is retryable, never recorded as removed', () async {
      // Both outcomes render as "no plan". Treating a failed read as a verdict
      // would let a backend outage mark a live catalog as deleted.
      await capture(
        (_) => batchOf(found: ['ok-1'], unavailable: ['flaky-1']),
        () async {
          repo.ensure('ok-1', l1: 'en');
          repo.ensure('flaky-1', l1: 'en');
          await settle();
        },
      );

      expect(await repo.isConfirmedRemoved('flaky-1'), isFalse);
    });
  });

  group('a plan whose translation is on its way', () {
    http.Response answer(http.Request request, {required bool pending}) {
      final sent = jsonDecode(request.body) as Map<String, dynamic>;
      return http.Response(
        jsonEncode({
          'activities': {
            for (final id in (sent['activity_ids'] as List).cast<String>())
              id: {
                'plan': {
                  ...planBody(id),
                  'title': pending ? 'At the market' : 'En el mercado',
                },
                'l1': 'es',
                'version_id': 'v1',
                'translation_pending': pending,
              },
          },
        }),
        200,
      );
    }

    test('is shown at once and read again, many in one request', () async {
      var pending = true;
      final requests = await capture(
        (request) async => answer(request, pending: pending),
        () async {
          for (final id in ['wait-1', 'wait-2', 'wait-3']) {
            repo.ensure(id, l1: 'es');
          }
          await settle();
          expect(repo.cachedPlan('wait-1', l1: 'es')?.title, 'At the market');

          // Not before a translation can have been made.
          repo.readAwaitedAgain();
          await settle();

          pending = false;
          clock = clock.add(const Duration(seconds: 4));
          repo.readAwaitedAgain();
          await settle();
        },
      );
      expect(requests, hasLength(2));
      for (final request in requests) {
        final sent = jsonDecode(request.body) as Map<String, dynamic>;
        expect(sent['activity_ids'], ['wait-1', 'wait-2', 'wait-3']);
        expect(sent['defer_translation'], isTrue);
      }
      expect(repo.cachedPlan('wait-3', l1: 'es')?.title, 'En el mercado');
    });

    test(
      'keeps the translation when the original\'s media lands late',
      () async {
        var reads = 0;
        final media = <Completer<void>>[];
        await capture(
          (request) async {
            if (!request.url.path.contains('/activity/')) {
              final gate = Completer<void>();
              media.add(gate);
              await gate.future;
              return http.Response(
                jsonEncode({
                  'docs': <Object>[],
                  'totalDocs': 0,
                  'limit': 1,
                  'page': 1,
                  'totalPages': 1,
                  'hasNextPage': false,
                  'hasPrevPage': false,
                }),
                200,
              );
            }
            final pending = reads++ == 0;
            return http.Response(
              jsonEncode({
                'plan': {
                  ...planBody('media-1'),
                  'title': pending ? 'At the market' : 'En el mercado',
                  'media': [
                    {'block_type': 'image', 'upload_id': 'late-upload'},
                  ],
                },
                'l1': 'es',
                'version_id': 'v1',
                'translation_pending': pending,
              }),
              200,
            );
          },
          () async {
            final original = repo.lookup('media-1', l1: 'es');
            await settle();
            final translation = repo.lookup(
              'media-1',
              l1: 'es',
              forceRefresh: true,
            );
            await settle();
            expect(media, hasLength(2));
            media.last.complete();
            await translation;
            media.first.complete();
            await original;
          },
        );
        expect(repo.cachedPlan('media-1', l1: 'es')?.title, 'En el mercado');
      },
    );

    test('is given up on after a few reads', () async {
      final requests = await capture(
        (request) async => answer(request, pending: true),
        () async {
          repo.ensure('never-1', l1: 'es');
          await settle();
          for (var i = 0; i < 12; i++) {
            clock = clock.add(const Duration(seconds: 15));
            repo.readAwaitedAgain();
            await settle();
          }
        },
      );
      expect(requests, hasLength(1 + 8));
      expect(repo.cachedPlan('never-1', l1: 'es')?.title, 'At the market');
    });

    test('given up on, is followed again when a refresh finds it still on its '
        'way, once per session', () async {
      var pending = true;
      Future<void> readFor(int times) async {
        for (var i = 0; i < times; i++) {
          clock = clock.add(const Duration(seconds: 15));
          repo.readAwaitedAgain();
          await settle();
        }
      }

      final requests = await capture(
        (request) async => answer(request, pending: pending),
        () async {
          repo.ensure('again-1', l1: 'es');
          await settle();
          await readFor(12);

          // What a card asks for once the listing has the translation.
          repo.ensure('again-1', l1: 'es', revalidate: true);
          await settle();
          expect(repo.cachedPlan('again-1', l1: 'es')?.title, 'At the market');
          expect(repo.ensure('again-1', l1: 'es', revalidate: true), isFalse);

          await readFor(2);
          pending = false;
          await readFor(12);
        },
      );
      expect(repo.cachedPlan('again-1', l1: 'es')?.title, 'En el mercado');
      expect(requests, hasLength(1 + 8 + 1 + 3));
    });

    test('is not read again once the learner signs out', () async {
      final requests = await capture(
        (request) async => answer(request, pending: true),
        () async {
          repo.ensure('left-1', l1: 'es');
          await settle();
          repo.onSignOut();
          clock = clock.add(const Duration(seconds: 15));
          repo.readAwaitedAgain();
          await settle();
        },
      );
      expect(requests, hasLength(1));
    });

    test(
      'a batch still being prepared is not sent after signing out',
      () async {
        final requests = await capture(
          (request) async => answer(request, pending: true),
          () async {
            repo.ensure('prep-1', l1: 'es');
            // The queue has been taken, nothing has gone out.
            scheduleMicrotask(repo.onSignOut);
            await settle();
            expect(
              repo.ensure('prep-1', l1: 'es'),
              isTrue,
              reason: 'the next account asks for itself, without a wait',
            );
            await settle();
          },
        );
        expect(requests, hasLength(1));
      },
    );

    test('a read waiting on a batch is not sent after signing out', () async {
      final gate = Completer<void>();
      final requests = await capture(
        (request) async {
          await gate.future;
          return answer(request, pending: true);
        },
        () async {
          repo.ensure('join-1', l1: 'es');
          await settle();
          final waiting = repo.lookup('join-1', l1: 'es', forceRefresh: true);
          await settle();
          repo.onSignOut();
          gate.complete();
          expect((await waiting).status, ActivityPlanLookupStatus.failed);
        },
      );
      expect(requests, hasLength(1));
    });

    test('an answer that lands after signing out starts nothing', () async {
      final gate = Completer<void>();
      final requests = await capture(
        (request) async {
          await gate.future;
          return answer(request, pending: true);
        },
        () async {
          repo.ensure('late-1', l1: 'es');
          await settle();
          repo.onSignOut();
          gate.complete();
          await settle();
          clock = clock.add(const Duration(seconds: 15));
          repo.readAwaitedAgain();
          await settle();
        },
      );
      expect(requests, hasLength(1));
      expect(repo.cachedPlan('late-1', l1: 'es'), isNull);
    });

    test('a long backlog goes out one request at a time', () async {
      final sizes = <int>[];
      await capture(
        (request) async {
          final sent = jsonDecode(request.body) as Map<String, dynamic>;
          sizes.add((sent['activity_ids'] as List).length);
          return answer(request, pending: true);
        },
        () async {
          for (var i = 0; i < 30; i++) {
            repo.ensure('long-$i', l1: 'es');
          }
          await settle();
          await settle();
          expect(sizes.reduce((a, b) => a + b), 30);
          sizes.clear();
          clock = clock.add(const Duration(seconds: 4));
          repo.readAwaitedAgain();
          await settle();
          expect(sizes, [18]);
          clock = clock.add(const Duration(seconds: 14));
          repo.readAwaitedAgain();
          await settle();
        },
      );
      expect(sizes, [18, 12], reason: 'the ones not yet read again go next');
    });

    test('a single read asks for the original too', () async {
      final requests = await capture(
        (request) async => http.Response(
          jsonEncode({'plan': planBody('one-1'), 'version_id': 'v1'}),
          200,
        ),
        () async => repo.lookup('one-1', l1: 'es'),
      );
      expect(requests.single.url.queryParameters['defer_translation'], 'true');
    });
  });

  group('known-dead ids never travel', () {
    test('a confirmed-removed id is dropped before the request', () async {
      await capture((_) => batchOf(removed: ['dead-1']), () async {
        repo.ensure('dead-1', l1: 'en');
        await settle();
      });
      expect(await repo.isConfirmedRemoved('dead-1'), isTrue);

      // Past the attempt cooldown, so only the removed verdict can suppress it.
      clock = clock.add(const Duration(seconds: 61));

      final later = await capture((_) => batchOf(found: ['live-1']), () async {
        repo.ensure('dead-1', l1: 'en');
        repo.ensure('live-1', l1: 'en');
        await settle();
      });

      final sent = jsonDecode(later.single.body) as Map<String, dynamic>;
      expect(
        sent['activity_ids'],
        ['live-1'],
        reason:
            'asking again for an id the backend already called gone is the '
            'CLIENT-EB0 loop — batching must not reopen it',
      );
    });
  });

  group('what a batch must not conflate', () {
    test('one activity at two versions is split across requests', () async {
      // The wire format keys pinned versions by activity id, so the same
      // activity at two versions cannot both be expressed — and the one plan
      // that came back would be cached under BOTH version keys, scoring a
      // learner against a version they were never pinned to.
      final requests = await capture((_) => batchOf(found: ['dual']), () async {
        repo.ensure('dual', l1: 'en', version: 'a' * 32);
        repo.ensure('dual', l1: 'en', version: 'b' * 32);
        await settle();
        await settle();
      });

      for (final r in requests) {
        final ids =
            ((jsonDecode(r.body) as Map<String, dynamic>)['activity_ids']
                    as List)
                .cast<String>();
        expect(
          ids.length,
          ids.toSet().length,
          reason: 'an activity may appear at most once per request',
        );
      }
      expect(requests.length, greaterThan(1));
    });

    test('a cached plan is not re-fetched', () async {
      await capture((_) => batchOf(found: ['warm-1']), () async {
        repo.ensure('warm-1', l1: 'en');
        await settle();
      });
      expect(repo.cachedPlan('warm-1', l1: 'en'), isNotNull);

      // A fresh session: the resolved-plan map is empty but the TTL cache is
      // not, which is exactly the cold-start shape.
      final next = ActivityPlanRepo.forTesting();
      clock = clock.add(const Duration(seconds: 61));
      final requests = await capture(
        (_) => batchOf(found: ['warm-1']),
        () async {
          next.ensure('warm-1', l1: 'en');
          await settle();
        },
      );

      expect(
        requests,
        isEmpty,
        reason: 'spending allowance to receive a plan already on disk',
      );
      expect(next.cachedPlan('warm-1', l1: 'en'), isNotNull);
    });

    test('a direct read joins an in-flight batch instead of racing it', () async {
      final requests = await capture(
        (_) => batchOf(found: ['join-1']),
        () async {
          repo.ensure('join-1', l1: 'en');
          // Opening the activity while its card is still hydrating.
          final direct = repo.lookup('join-1', l1: 'en');
          await settle();
          final result = await direct;
          expect(result.status, ActivityPlanLookupStatus.found);
        },
      );

      expect(
        requests.length,
        1,
        reason:
            'a second request for the same plan spends the allowance twice and '
            'exposes the direct read to a throttle the batch already survived',
      );
    });
  });

  group('the rules the batch advertises', () {
    test('a queue larger than one batch is split at the cap', () async {
      final ids = [for (var i = 0; i < 51; i++) 'cap-$i'];

      final requests = await capture((_) => batchOf(found: ids), () async {
        for (final id in ids) {
          repo.ensure(id, l1: 'en');
        }
        await settle();
        await settle();
      });

      final sentIds = <String>[];
      for (final r in requests) {
        final batch =
            ((jsonDecode(r.body) as Map<String, dynamic>)['activity_ids']
                    as List)
                .cast<String>();
        expect(
          batch.length,
          lessThanOrEqualTo(50),
          reason: 'the backend rejects an oversized batch as a 422',
        );
        sentIds.addAll(batch);
      }
      expect(sentIds.length, sentIds.toSet().length);
    });

    test('in-flight work is bounded by activities, not by requests', () async {
      // Each activity in a batch costs the allowance what it would have cost
      // alone, so counting batches would bound nothing that matters: six
      // batches of 50 is 300 activities from one frame, past the whole minute's
      // allowance, while reading as a tighter bound than the per-read one it
      // replaced.
      final gate = Completer<void>();
      final ids = [for (var i = 0; i < 120; i++) 'flood-$i'];
      final sent = <String>[];

      await http.runWithClient(
        () async {
          for (final id in ids) {
            repo.ensure(id, l1: 'en');
          }
          await settle();

          expect(
            sent.length,
            lessThanOrEqualTo(50),
            reason:
                '120 keys offered at once must not all be in flight before a '
                'single response has come back',
          );

          gate.complete();
          await settle();
        },
        () {
          return MockClient((request) async {
            sent.addAll(
              ((jsonDecode(request.body)
                          as Map<String, dynamic>)['activity_ids']
                      as List)
                  .cast<String>(),
            );
            await gate.future;
            return batchOf(found: ids);
          });
        },
      );

      expect(sent, isNotEmpty);
    });

    test('a cache hit does not renew the plan\'s freshness', () async {
      // Restamping content that came off disk unchanged would extend its TTL
      // without anyone re-reading it, so a stale plan could outlive its hour
      // indefinitely across frequent restarts. Asserted on the persisted
      // timestamp because the TTL is measured against real wall-clock, which
      // the repo's clock seam does not drive.
      await capture((_) => batchOf(found: ['ttl-1']), () async {
        repo.ensure('ttl-1', l1: 'en');
        await settle();
      });

      final box = GetStorage('activity_plan_storage');
      final key = ActivityPlanFetchRequest(
        activityId: 'ttl-1',
        l1: 'en',
      ).storageKey;
      final stamped = (box.read(key) as Map)['timestamp'] as int;

      // A fresh session serves it from disk rather than the network.
      final next = ActivityPlanRepo.forTesting();
      final requests = await capture(
        (_) => batchOf(found: ['ttl-1']),
        () async {
          next.ensure('ttl-1', l1: 'en');
          await settle();
        },
      );
      expect(requests, isEmpty, reason: 'precondition: served from cache');

      expect(
        (box.read(key) as Map)['timestamp'],
        stamped,
        reason: 'only a network response earns a new timestamp',
      );
    });

    test('a batch never exceeds the free in-flight capacity', () async {
      // Taking a full batch while activities are still hydrating would put more
      // in flight than the bound allows — the bound this loop exists to hold.
      final gate = Completer<void>();
      final sent = <String>[];

      await http.runWithClient(
        () async {
          // One full batch goes out; the rest of the frame's keys wait.
          for (var i = 0; i < 40; i++) {
            repo.ensure('cap-a-$i', l1: 'en');
          }
          await settle();
          final firstWave = sent.length;
          expect(firstWave, lessThanOrEqualTo(18));

          // A second frame piles on while the first wave is still in flight.
          for (var i = 0; i < 40; i++) {
            repo.ensure('cap-b-$i', l1: 'en');
          }
          await settle();
          expect(
            sent.length,
            firstWave,
            reason:
                'every slot is occupied, so nothing more may go out until one '
                'of those activities finishes',
          );

          gate.complete();
          await settle();
        },
        () {
          return MockClient((request) async {
            sent.addAll(
              ((jsonDecode(request.body)
                          as Map<String, dynamic>)['activity_ids']
                      as List)
                  .cast<String>(),
            );
            await gate.future;
            return batchOf();
          });
        },
      );
    });

    test('an unsatisfied key does not fall back to its own request', () async {
      // The prefetch fills the cache and the ordinary read serves from it. A
      // key the batch did not satisfy has no cache entry, so reading it would
      // send a request of its own — the fan-out this path exists to remove,
      // arriving by the back door on exactly the degraded responses where it
      // hurts most.
      final requests = await capture(
        (_) => batchOf(found: ['got-1'], unavailable: ['missed-1', 'missed-2']),
        () async {
          repo.ensure('got-1', l1: 'en');
          repo.ensure('missed-1', l1: 'en');
          repo.ensure('missed-2', l1: 'en');
          await settle();
          await settle();
        },
      );

      expect(
        requests.length,
        1,
        reason: 'two unsatisfied keys must not become two more requests',
      );
      expect(repo.cachedPlan('got-1', l1: 'en'), isNotNull);
    });

    test(
      'a cached activity does not wait on someone else\'s network read',
      () async {
        // A batch registers every key it was given, but the prefetch asks only
        // for the ones it could not already answer. Joining before checking the
        // cache would make a cached activity wait out an unrelated key's request
        // — up to the full timeout — to return something it had all along.
        await capture((_) => batchOf(found: ['ready-1']), () async {
          repo.ensure('ready-1', l1: 'en');
          await settle();
          await settle();
        });
        expect(repo.cachedPlan('ready-1', l1: 'en'), isNotNull);

        // A COLD instance: the TTL cache holds 'ready-1' but nothing is
        // resolved in memory, which is what makes `ensure` offer it to a
        // batch at all — a resolved plan is declined before it ever queues.
        final cold = ActivityPlanRepo.forTesting();
        final gate = Completer<void>();
        await http.runWithClient(
          () async {
            // 'slow-1' goes to the network; 'ready-1' is already cached.
            cold.ensure('slow-1', l1: 'en');
            cold.ensure('ready-1', l1: 'en');
            await settle();

            final served = await cold
                .lookup('ready-1', l1: 'en')
                .timeout(
                  const Duration(seconds: 2),
                  onTimeout: () =>
                      throw StateError('a cached read waited on the network'),
                );
            expect(served.status, ActivityPlanLookupStatus.found);

            gate.complete();
            await settle();
          },
          () {
            return MockClient((request) async {
              await gate.future;
              return batchOf(found: ['slow-1']);
            });
          },
        );
      },
    );

    test('a failed batch is shared, not re-asked by every joiner', () async {
      // Falling through to a fetch would send one request per joining caller at
      // the exact moment the backend is already failing.
      final gate = Completer<void>();
      var requests = 0;

      await http.runWithClient(
        () async {
          for (var i = 0; i < 5; i++) {
            repo.ensure('down-$i', l1: 'en');
          }
          await settle();

          final joiners = [
            for (var i = 0; i < 5; i++) repo.lookup('down-$i', l1: 'en'),
          ];
          gate.complete();
          final results = await Future.wait(joiners);

          for (final r in results) {
            expect(r.status, ActivityPlanLookupStatus.failed);
            expect(
              r.status,
              isNot(ActivityPlanLookupStatus.removed),
              reason:
                  'a failed read is not a verdict that the activity is gone',
            );
          }
          await settle();
        },
        () {
          return MockClient((request) async {
            requests++;
            await gate.future;
            return batchOf(
              unavailable: [for (var i = 0; i < 5; i++) 'down-$i'],
            );
          });
        },
      );

      expect(
        requests,
        1,
        reason: 'five joiners on a failed batch must not become five requests',
      );
    });

    test('an unmappable body is recorded, not skipped in silence', () async {
      // The body came back but will not map, so the cache policy rejects it.
      // Without recording that, a caller already awaiting the batch finds no
      // outcome and sends its own request for the same unmappable plan.
      final requests = await capture(
        (_) async {
          return http.Response(
            jsonEncode({
              'activities': {
                // No `roles` — `shouldCache` refuses a body whose mapping throws.
                'bad-1': {
                  'plan': {'activity_id': 'bad-1', 'roles': 'not-a-list'},
                  'l1': 'en',
                  'version_id': 'v1',
                },
              },
              'removed': <String>[],
              'unavailable': <String>[],
            }),
            200,
          );
        },
        () async {
          repo.ensure('bad-1', l1: 'en');
          await settle();
          final joined = await repo.lookup('bad-1', l1: 'en');
          expect(joined.status, ActivityPlanLookupStatus.failed);
          await settle();
        },
      );

      expect(
        requests.length,
        1,
        reason: 'a rejected body must not become a second request for it',
      );
      expect(
        await repo.isConfirmedRemoved('bad-1'),
        isFalse,
        reason: 'unmappable is not a verdict that the activity is gone',
      );
    });

    test('a cache-served hydration releases the attempt park', () async {
      // `ensure` parks a key before it queues. The network path clears that on
      // success; the cache path must too. A plan with less than the cooldown
      // left on its TTL hydrates fine from cache, but a park left in place
      // means that when the entry does expire, `ensure` refuses to reload it
      // for the rest of the minute and the card simply empties.
      await capture((_) => batchOf(found: ['park-1']), () async {
        repo.ensure('park-1', l1: 'en');
        await settle();
        await settle();
      });

      // A cold instance hydrates the same key from disk — the cache path.
      final cold = ActivityPlanRepo.forTesting();
      await capture((_) => batchOf(found: ['park-1']), () async {
        cold.ensure('park-1', l1: 'en');
        await settle();
        await settle();
      });
      expect(cold.cachedPlan('park-1', l1: 'en'), isNotNull);

      // Stand in for the entry expiring: drop it, then let `cachedPlan` clear
      // the resolved copy so `ensure` is deciding on the park alone.
      final request = ActivityPlanFetchRequest(activityId: 'park-1', l1: 'en');
      await cold.invalidate(request);
      expect(cold.cachedPlan('park-1', l1: 'en'), isNull);

      expect(
        cold.ensure('park-1', l1: 'en'),
        isTrue,
        reason:
            'the cache hydration succeeded, so nothing should still be holding '
            'this key back from reloading once its plan is gone',
      );
    });

    test('a failed batch does not block a direct read forever', () async {
      // `ensure` clears the memo when a surface re-offers a key, but the
      // activity start page only ever calls `lookup` — it is never re-offered
      // anything. Without an expiry, reopening that activity after
      // connectivity came back would keep returning the old failure.
      await capture((_) => batchOf(unavailable: ['stuck-1']), () async {
        repo.ensure('stuck-1', l1: 'en');
        await settle();
        await settle();
      });

      final duringCooldown = await repo.lookup('stuck-1', l1: 'en');
      expect(duringCooldown.status, ActivityPlanLookupStatus.failed);

      clock = clock.add(const Duration(seconds: 61));
      // A direct read goes to the SINGLE endpoint, so it needs the single
      // response shape — the batch body would not map.
      final requests = await capture(
        (request) async {
          if (request.method == 'POST') return batchOf(found: ['stuck-1']);
          return http.Response(
            jsonEncode({
              'plan': planBody('stuck-1'),
              'l1': 'en',
              'version_id': 'v1',
            }),
            200,
          );
        },
        () async {
          final after = await repo.lookup('stuck-1', l1: 'en');
          expect(
            after.status,
            ActivityPlanLookupStatus.found,
            reason: 'a transient failure must stay retryable',
          );
        },
      );
      expect(requests, hasLength(1));
    });

    test(
      'a cached member is resolved without waiting for the request',
      () async {
        // Surfaces read through `cachedPlan`, which returns the raw plan with
        // unresolved media until resolution runs. Deferring a cached key behind
        // an unrelated key's request leaves placeholder images on screen for as
        // long as that request takes.
        await capture((_) => batchOf(found: ['warm-media']), () async {
          repo.ensure('warm-media', l1: 'en');
          await settle();
          await settle();
        });

        final cold = ActivityPlanRepo.forTesting();
        final gate = Completer<void>();

        await http.runWithClient(
          () async {
            cold.ensure('warm-media', l1: 'en');
            cold.ensure('cold-one', l1: 'en');
            await settle();

            // `cachedPlan` falls back to the RAW plan, so non-null proves
            // nothing — the raw path re-maps a fresh object on every call, while
            // a resolved plan is stored and handed back as the same instance.
            // Identity is what separates "media resolved" from "still a
            // placeholder".
            final first = cold.cachedPlan('warm-media', l1: 'en');
            final second = cold.cachedPlan('warm-media', l1: 'en');
            expect(first, isNotNull);
            expect(
              identical(first, second),
              isTrue,
              reason:
                  'the cached member must be RESOLVED while the other key is '
                  'still on the wire, not left raw with placeholder media',
            );

            gate.complete();
            await settle();
          },
          () {
            return MockClient((request) async {
              await gate.future;
              return batchOf(found: ['cold-one']);
            });
          },
        );
      },
    );

    test('an armed pause declines the read and leaves no park behind', () async {
      // NOTE the boundary of this test: arming the pause up front means `ensure`
      // declines before anything queues. The related case — the pause arming
      // DURING preparation, after `_pump` has already checked it — is a race
      // between a sibling read's 429 and this batch's own disk reads, and is
      // not constructible deterministically here; the park release for that
      // path is verified by inspection only.
      repo.rateLimitedForTesting(const Duration(seconds: 5));

      final requests = await capture(
        (_) => batchOf(found: ['paused-a']),
        () async {
          repo.ensure('paused-a', l1: 'en');
          await settle();
          await settle();
        },
      );
      expect(requests, isEmpty, reason: 'the pause stops the request');

      clock = clock.add(const Duration(seconds: 6));
      expect(
        repo.ensure('paused-a', l1: 'en'),
        isTrue,
        reason:
            'the pause lapsed and this key never reached the network, so '
            'nothing should still be holding it back',
      );
    });

    // NOTE: this exercises the interleaving and asserts both keys land, but it
    // is NOT a deadlock guard — the circular wait it relates to is a race (once
    // the direct read caches the key, the batch's read answers from cache and
    // never joins), so it does not reproduce deterministically. The fix for it
    // is verified by inspection: a single read already in flight is awaited
    // directly, which cannot wait on the batch.
    test('a batch and a concurrent single read both land', () async {
      // An uncached key already being read singly is registered in the batch's
      // in-flight map, so reading it through the normal path would wait on this
      // batch while the batch waits on that read. Nothing completing the GET
      // breaks that circle, and the batch never releases its slots.
      final gate = Completer<void>();

      await http
          .runWithClient(
            () async {
              // A direct read starts first and is still on the wire.
              final direct = repo.lookup('circ-1', l1: 'en');
              await Future<void>.delayed(const Duration(milliseconds: 5));
              // Now the same key is offered to a batch alongside another.
              repo.ensure('circ-1', l1: 'en');
              repo.ensure('circ-2', l1: 'en');
              await settle();
              gate.complete();
              await direct;
              await settle();
            },
            () {
              return MockClient((request) async {
                await gate.future;
                if (request.method == 'POST') return batchOf(found: ['circ-2']);
                return http.Response(
                  jsonEncode({
                    'plan': planBody('circ-1'),
                    'l1': 'en',
                    'version_id': 'v1',
                  }),
                  200,
                );
              });
            },
          )
          .timeout(
            const Duration(seconds: 5),
            onTimeout: () => throw StateError('hydration deadlocked'),
          );

      // Asserted on the key ONLY the batch can deliver. `circ-1` arrives via the
      // direct read either way, so it cannot tell a completed batch from a
      // deadlocked one.
      await settle();
      expect(
        repo.cachedPlan('circ-2', l1: 'en'),
        isNotNull,
        reason:
            'the batch must have completed, not stalled waiting on a read '
            'that was waiting on it',
      );
    });

    test('a pause arming mid-preparation drops the request and the parks', () async {
      // The gap the sibling test could not reach. `_pump` checks the pause, then
      // preparation awaits the removed-verdict cache — a real async gap. Arming
      // the pause in a microtask queued behind the pump's lands inside that gap,
      // which is the window a sibling read's 429 would arrive in.
      final sent = <String>[];

      await http.runWithClient(
        () async {
          repo.ensure('midprep-1', l1: 'en');
          scheduleMicrotask(
            () => repo.rateLimitedForTesting(const Duration(seconds: 5)),
          );
          await settle();
        },
        () {
          return MockClient((request) async {
            sent.add(request.url.path);
            return batchOf(found: ['midprep-1']);
          });
        },
      );

      expect(
        sent,
        isEmpty,
        reason: 'the server had said stop before this request left',
      );

      clock = clock.add(const Duration(seconds: 6));
      expect(
        repo.ensure('midprep-1', l1: 'en'),
        isTrue,
        reason:
            'the key never reached the network, so nothing should still be '
            'holding it back once the pause lapses',
      );
    });

    test('a refresh does not travel with first reads', () async {
      // A card with no plan yet must not wait behind a refresh.
      final requests = await capture(
        (_) => batchOf(found: ['solo-1', 'plain-1', 'plain-2']),
        () async {
          repo.ensure('plain-1', l1: 'en');
          repo.ensure('solo-1', l1: 'en', revalidate: true);
          repo.ensure('plain-2', l1: 'en');
          await settle();
          await settle();
        },
      );

      final withSolo = requests.where(
        (r) =>
            ((jsonDecode(r.body) as Map<String, dynamic>)['activity_ids']
                    as List)
                .contains('solo-1'),
      );
      expect(withSolo, hasLength(1));
      expect(
        ((jsonDecode(withSolo.single.body)
                    as Map<String, dynamic>)['activity_ids']
                as List)
            .length,
        1,
      );
    });

    test(
      'an unavailable id is asked for again once its cooldown lapses',
      () async {
        await capture((_) => batchOf(unavailable: ['retry-me']), () async {
          repo.ensure('retry-me', l1: 'en');
          await settle();
        });
        expect(await repo.isConfirmedRemoved('retry-me'), isFalse);

        clock = clock.add(const Duration(seconds: 61));
        final later = await capture(
          (_) => batchOf(found: ['retry-me']),
          () async {
            repo.ensure('retry-me', l1: 'en');
            await settle();
          },
        );

        expect(
          ((jsonDecode(later.single.body)
                  as Map<String, dynamic>)['activity_ids']
              as List),
          contains('retry-me'),
          reason: 'a failed read is transient — the id must stay eligible',
        );
      },
    );
  });

  group('a batch carries one display language', () {
    test('a differing l1 is cut into its own request', () async {
      final requests = await capture(
        (_) => batchOf(found: ['en-1', 'en-2', 'fr-1']),
        () async {
          repo.ensure('en-1', l1: 'en');
          repo.ensure('en-2', l1: 'en');
          repo.ensure('fr-1', l1: 'fr');
          await settle();
        },
      );

      final langs = requests
          .map((r) => (jsonDecode(r.body) as Map<String, dynamic>)['l1'])
          .toList();
      expect(langs, containsAll(['en', 'fr']));
      for (final r in requests) {
        final body = jsonDecode(r.body) as Map<String, dynamic>;
        final ids = (body['activity_ids'] as List).cast<String>();
        expect(
          ids.every((id) => id.startsWith(body['l1'] as String)),
          isTrue,
          reason: 'a batch applies one l1 to every activity in it',
        );
      }
    });
  });
}
