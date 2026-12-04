import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_storage/get_storage.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:fluffychat/features/activity_sessions/activity_plan_repo.dart';
import 'package:fluffychat/features/connection_status/filtered_network_controller.dart';
import 'package:fluffychat/features/connection_status/network_probe.dart';
import 'package:fluffychat/pangea/common/utils/suspension_gate.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'fake_pangea_controller.dart';

/// #9885: on a phone the OS suspends the app soon after it leaves the
/// foreground. Plan reads wait for it to come back instead of going out to
/// freeze, and a read the suspension cut off is read again once it is back,
/// so no surface is left on an error.
void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();

  final tempDir = Directory.systemTemp.createTempSync('plan_suspension_test');
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        (methodCall) async => tempDir.path,
      );

  final gate = SuspensionGate.instance;
  final filtered = FilteredNetworkController.instance;

  /// Stands in for [ActivityPlanRepo.planReadTimeout], so the tests wait it out
  /// on real time.
  const shortDeadline = Duration(milliseconds: 100);

  void moveTo(AppLifecycleState state) =>
      binding.handleAppLifecycleStateChanged(state);

  setUpAll(() async {
    MatrixState.pangeaController = FakePangeaController(
      accessToken: 'test-token',
    );
    dotenv.testLoad(mergeWith: {'CHOREO_API': 'https://choreo.test'});
    await GetStorage.init('env_override');
    await GetStorage.init('activity_plan_storage');
  });

  setUp(() {
    ActivityPlanRepo.now = DateTime.now;
    ActivityPlanRepo.instance.resetForTesting();
    moveTo(AppLifecycleState.resumed);
    gate.resetForTest();
    gate.opensIn = (state) =>
        SuspensionGate.isOpenIn(state, iOS: true, android: false);
    // A request that fails without an answer starts a block check.
    filtered.probe = (url) async => NetworkProbeResult.answered;
  });

  tearDown(() {
    moveTo(AppLifecycleState.resumed);
    gate.resetForTest();
    filtered.resetForTest();
  });

  Map<String, dynamic> planBody(String id) => {
    'activity_id': id,
    'roles': [
      {'role_id': 'r1', 'name': 'Cliente'},
    ],
  };

  http.Response singleRead(String id) => http.Response(
    jsonEncode({'plan': planBody(id), 'l1': 'en', 'version_id': 'v1'}),
    200,
  );

  http.Response batchRead(String id) => http.Response(
    jsonEncode({
      'activities': {
        id: {'plan': planBody(id), 'l1': 'en', 'version_id': 'v1'},
      },
      'removed': [],
      'unavailable': [],
    }),
    200,
  );

  Future<void> settle() =>
      Future<void>.delayed(const Duration(milliseconds: 30));

  group('while the app is in the background', () {
    test('a card\'s plan waits, and is read once the app is back', () async {
      final repo = ActivityPlanRepo.forTesting();
      final seen = <http.Request>[];

      await http.runWithClient(
        () async {
          moveTo(AppLifecycleState.paused);
          expect(repo.ensure('bg-card', l1: 'en'), isTrue);
          await settle();
          expect(seen, isEmpty, reason: 'nothing goes out to freeze');
          expect(repo.queuedCount, 1, reason: 'the card stays in the queue');

          moveTo(AppLifecycleState.resumed);
          await settle();
          expect(seen.single.url.path, endsWith('/v2/activity/batch'));
          expect(repo.cachedPlan('bg-card', l1: 'en'), isNotNull);
        },
        () => MockClient((request) async {
          seen.add(request);
          return batchRead('bg-card');
        }),
      );
    });

    test('a plan read waits for the app to come back', () async {
      final repo = ActivityPlanRepo.forTesting();
      final seen = <http.Request>[];

      await http.runWithClient(
        () async {
          moveTo(AppLifecycleState.paused);
          ActivityPlanLookup? result;
          unawaited(repo.lookup('bg-read', l1: 'en').then((r) => result = r));
          await settle();
          expect(seen, isEmpty);
          expect(result, isNull, reason: 'the page keeps its spinner');

          moveTo(AppLifecycleState.resumed);
          await settle();
          expect(seen, hasLength(1));
          expect(result?.status, ActivityPlanLookupStatus.found);
        },
        () => MockClient((request) async {
          seen.add(request);
          return singleRead('bg-read');
        }),
      );
    });

    test('a cached plan still shows at once', () async {
      final repo = ActivityPlanRepo.forTesting();
      await http.runWithClient(
        () => repo.lookup('cached', l1: 'en'),
        () => MockClient((request) async => singleRead('cached')),
      );
      moveTo(AppLifecycleState.paused);

      final result = await repo.lookup('cached', l1: 'en');

      expect(result.status, ActivityPlanLookupStatus.found);
    });
  });

  group('a read the suspension cut off', () {
    test('is read again once the app is back, so the page gets its plan '
        'instead of an error', () async {
      final repo = ActivityPlanRepo.forTesting(planReadTimeout: shortDeadline);
      final seen = <http.Request>[];

      await http.runWithClient(
        () async {
          ActivityPlanLookup? result;
          unawaited(repo.lookup('cut-read', l1: 'en').then((r) => result = r));
          await settle();
          expect(seen, hasLength(1), reason: 'the read went out');

          // The phone locks with the read in flight; its deadline runs out.
          moveTo(AppLifecycleState.paused);
          await Future<void>.delayed(shortDeadline * 2);
          expect(result, isNull, reason: 'no error view for the cut-off read');
          expect(
            seen,
            hasLength(1),
            reason: 'no second read in the background',
          );

          moveTo(AppLifecycleState.resumed);
          await settle();
          expect(seen, hasLength(2));
          expect(result?.status, ActivityPlanLookupStatus.found);
        },
        () => MockClient((request) {
          seen.add(request);
          return seen.length == 1
              ? Completer<http.Response>().future
              : Future.value(singleRead('cut-read'));
        }),
      );
    });

    test('still fails at the deadline when the app stayed in front', () async {
      final repo = ActivityPlanRepo.forTesting(planReadTimeout: shortDeadline);
      final seen = <http.Request>[];

      final result = await http.runWithClient(
        () => repo.lookup('dead-read', l1: 'en'),
        () => MockClient((request) {
          seen.add(request);
          return Completer<http.Response>().future;
        }),
      );

      expect(result.status, ActivityPlanLookupStatus.failed);
      expect(result.error, isA<TimeoutException>());
      expect(seen, hasLength(1));
    });

    test(
      'a batch is sent again once the app is back, and its plan lands',
      () async {
        final repo = ActivityPlanRepo.forTesting();
        final seen = <http.Request>[];
        final firstAnswer = Completer<http.Response>();

        await http.runWithClient(
          () async {
            repo.ensure('cut-batch', l1: 'en');
            await settle();
            expect(seen, hasLength(1));

            // The socket the OS closed under the suspended app fails on wake.
            moveTo(AppLifecycleState.paused);
            firstAnswer.completeError(
              http.ClientException('Bad file descriptor', seen.single.url),
            );
            await settle();
            expect(
              seen,
              hasLength(1),
              reason: 'not sent again in the background',
            );

            moveTo(AppLifecycleState.resumed);
            await settle();
            expect(seen, hasLength(2));
            expect(repo.cachedPlan('cut-batch', l1: 'en'), isNotNull);

            final read = await repo.lookup('cut-batch', l1: 'en');
            expect(
              read.status,
              ActivityPlanLookupStatus.found,
              reason: 'the cut-off batch left no failure behind for the page',
            );
            expect(seen, hasLength(2));
          },
          () => MockClient((request) {
            seen.add(request);
            return seen.length == 1
                ? firstAnswer.future
                : Future.value(batchRead('cut-batch'));
          }),
        );
      },
    );
  });
}
