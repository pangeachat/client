import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_storage/get_storage.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:fluffychat/features/activity_sessions/activity_plan_repo.dart';
import 'package:fluffychat/features/connection_status/connection_status_controller.dart';
import 'package:fluffychat/features/connection_status/device_offline_exception.dart';
import 'package:fluffychat/features/quests/repo/quest_repo.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'fake_pangea_controller.dart';

/// #9883: on a dead or half-open connection the activity start page spun for
/// the full minute-long request deadline before its error showed. A plan read
/// now fails after [ActivityPlanRepo.planReadTimeout], and at once when the
/// device is already known to be offline. A plan the device has cached still
/// shows either way.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final tempDir = Directory.systemTemp.createTempSync('plan_dead_conn_test');
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        (methodCall) async => tempDir.path,
      );

  final repo = ActivityPlanRepo.instance;

  /// Stands in for [ActivityPlanRepo.planReadTimeout], so the tests wait it out
  /// on real time.
  const shortDeadline = Duration(milliseconds: 100);
  final connection = ConnectionStatusController.instance;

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
    repo.resetForTesting();
    connection.resetForTest();
  });

  tearDown(connection.resetForTest);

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

  /// A server that never answers: the half-open connection of CLIENT-EAX.
  MockClient deadConnection(List<http.Request> seen) => MockClient((request) {
    seen.add(request);
    return Completer<http.Response>().future;
  });

  group('a dead connection', () {
    test('the plan read is held to 20 seconds, not the default minute', () {
      expect(ActivityPlanRepo.planReadTimeout, const Duration(seconds: 20));
      expect(
        repo.timeout,
        ActivityPlanRepo.planReadTimeout,
        reason: 'the deadline the start page waits out on a dead connection',
      );
    });

    test('fails a plan read at the plan-read deadline', () async {
      final cold = ActivityPlanRepo.forTesting(planReadTimeout: shortDeadline);
      final seen = <http.Request>[];
      final watch = Stopwatch()..start();

      final result = await http.runWithClient(
        () => cold.lookup('dead-1', l1: 'en'),
        () => deadConnection(seen),
      );

      expect(seen, hasLength(1), reason: 'the read did go out');
      expect(result.status, ActivityPlanLookupStatus.failed);
      expect(
        result.error,
        isA<TimeoutException>(),
        reason: 'a timeout, so the start page shows its error view',
      );
      expect(watch.elapsed, lessThan(shortDeadline * 20));
    });

    test(
      'a read that joins a hung batch waits no longer than its own',
      () async {
        final cold = ActivityPlanRepo.forTesting(
          planReadTimeout: shortDeadline,
        );
        final seen = <http.Request>[];
        final batchAnswer = Completer<http.Response>();

        await http.runWithClient(
          () async {
            // The card is still hydrating when the learner opens it.
            cold.ensure('joined-1', l1: 'en');
            await Future<void>.delayed(const Duration(milliseconds: 20));
            expect(
              seen.single.url.path,
              endsWith('/v2/activity/batch'),
              reason: 'the batch is in flight before the read starts',
            );

            final result = await cold.lookup('joined-1', l1: 'en');
            expect(
              seen,
              hasLength(1),
              reason: 'the read joined the batch instead of sending its own',
            );
            expect(result.status, ActivityPlanLookupStatus.failed);
            expect(result.error, isA<TimeoutException>());

            // The batch keeps its own, longer deadline: an answer that arrives
            // after the read gave up still lands, for the next read.
            batchAnswer.complete(
              http.Response(
                jsonEncode({
                  'activities': {
                    'joined-1': {
                      'plan': planBody('joined-1'),
                      'l1': 'en',
                      'version_id': 'v1',
                    },
                  },
                  'removed': [],
                  'unavailable': [],
                }),
                200,
              ),
            );
            await Future<void>.delayed(const Duration(milliseconds: 50));
            expect(cold.cachedPlan('joined-1', l1: 'en'), isNotNull);
          },
          () => MockClient((request) {
            seen.add(request);
            return batchAnswer.future;
          }),
        );
      },
    );
  });

  group('a device known to be offline', () {
    test('fails a plan read at once, without sending it', () async {
      connection.status.value = ConnectionStatus.offline;
      final seen = <http.Request>[];

      final result = await http.runWithClient(
        () => repo.lookup('offline-1', l1: 'en'),
        () => deadConnection(seen),
      );

      expect(result.status, ActivityPlanLookupStatus.failed);
      expect(result.error, isA<DeviceOfflineException>());
      expect(seen, isEmpty, reason: 'no server can answer an offline device');
    });

    test('still shows a plan it has cached', () async {
      await http.runWithClient(
        () => repo.lookup('cached-1', l1: 'en'),
        () => MockClient((request) async => singleRead('cached-1')),
      );
      connection.status.value = ConnectionStatus.offline;
      final seen = <http.Request>[];

      final result = await http.runWithClient(
        () => repo.lookup('cached-1', l1: 'en'),
        () => deadConnection(seen),
      );

      expect(result.status, ActivityPlanLookupStatus.found);
      expect(result.plan?.activityId, 'cached-1');
      expect(seen, isEmpty);
    });

    test('the activity panel\'s course lookup is not sent either', () async {
      // The panel holds its spinner until this read settles, so it must not
      // wait out a request no server can answer.
      connection.status.value = ConnectionStatus.offline;
      final seen = <http.Request>[];

      final result = await http.runWithClient(
        () => QuestRepo.activityLearningObjectiveRefs('offline-refs'),
        () => deadConnection(seen),
      );

      expect(result.asError?.error, isA<DeviceOfflineException>());
      expect(seen, isEmpty);
    });

    test('is not reported: the banner already says so', () {
      expect(
        ErrorHandler.shouldReport(const DeviceOfflineException()),
        isFalse,
      );
    });

    for (final status in [
      ConnectionStatus.connected,
      ConnectionStatus.unreachable,
      ConnectionStatus.backOnline,
    ]) {
      test('a read still goes out while the status is $status', () async {
        connection.status.value = status;
        final seen = <http.Request>[];

        final result = await http.runWithClient(
          () => repo.lookup('online-${status.name}', l1: 'en'),
          () => MockClient((request) async {
            seen.add(request);
            return singleRead('online-${status.name}');
          }),
        );

        expect(result.status, ActivityPlanLookupStatus.found);
        expect(seen, hasLength(1));
      });
    }
  });
}
