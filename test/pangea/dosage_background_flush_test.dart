import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_storage/get_storage.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:fluffychat/features/analytics_data/analytics_data_service.dart';
import 'package:fluffychat/features/analytics_data/analytics_update_service.dart';
import 'package:fluffychat/features/dosage/dosage_audio_buffer.dart';
import 'package:fluffychat/features/dosage/dosage_audio_category.dart';
import 'package:fluffychat/features/dosage/dosage_audio_event.dart';
import 'package:fluffychat/features/dosage/dosage_engagement_tracker.dart';
import 'package:fluffychat/pangea/common/utils/suspension_gate.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'fake_pangea_controller.dart';

class _SignedInDataService implements AnalyticsDataService {
  _SignedInDataService(this.accountUserId, this.accountAccessToken);

  @override
  final String accountUserId;

  @override
  final String accountAccessToken;

  @override
  bool get isLogged => true;

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

/// #9885, CLIENT-EE8: dosage posts sent while a phone app is in the background
/// freeze with their deadline, so the next wake fails them. They wait for the
/// app to come back, except the one flush as the app leaves the foreground,
/// which is the last chance before the OS may end the app.
void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();

  const mxid = '@learner:example.org';
  const token = 'syt_student_token';
  final gate = SuspensionGate.instance;
  const heartbeat = Duration(minutes: 5);

  var playbacks = 0;
  DosageAudioEvent playback() => DosageAudioEvent.fromPlayback(
    playbackId:
        'cccccccc-cccc-4ccc-8ccc-${(playbacks++).toString().padLeft(12, '0')}',
    roomId: '!room:example.org',
    category: DosageListeningCategory.peer,
    elapsed: const Duration(seconds: 3),
    endedAt: DateTime.utc(2026, 1, 1, 12),
  );

  setUpAll(() async {
    final tempDir = await Directory.systemTemp.createTemp('dosage_background');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (m) async => tempDir.path,
        );
    await GetStorage.init('env_override');
    MatrixState.pangeaController = FakePangeaController();
  });

  setUp(() {
    dotenv.testLoad(
      mergeWith: {
        'ANALYTICS_DUAL_WRITE_ENABLED': 'true',
        'DOSAGE_SIGNALS_ENABLED': 'true',
        'TEACHER_BFF_API': 'https://bff.test.example',
      },
    );
    DosageAudioBuffer.debugResetAccounts();
    DosageEngagementTracker.debugResetAccounts();
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    gate.resetForTest();
    gate.opensIn = (state) =>
        SuspensionGate.isOpenIn(state, iOS: true, android: false);
  });

  tearDown(() {
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    gate.resetForTest();
    DosageAudioBuffer.debugResetAccounts();
    DosageEngagementTracker.debugResetAccounts();
  });

  MockClient countPosts(List<http.Request> posts) =>
      MockClient((request) async {
        posts.add(request);
        return http.Response('{"coverage": 0}', 202);
      });

  test('the heartbeat sends no audio while the app is in the background, '
      'and what it held goes out as the app comes back', () {
    fakeAsync((async) {
      final posts = <http.Request>[];
      final buffer = DosageAudioBuffer(httpClient: countPosts(posts));
      final service = AnalyticsUpdateService(
        _SignedInDataService(mxid, token),
        tracker: DosageEngagementTracker(),
        audioBuffer: buffer,
      );
      service.start();
      buffer.record(playback(), accessToken: token);

      binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      async.flushMicrotasks();
      expect(posts, hasLength(1), reason: 'the flush as the app leaves');

      buffer.record(playback(), accessToken: token);
      // iOS wakes the app in the background now and then; each wake fires the
      // overdue heartbeat.
      async.elapse(heartbeat * 3);
      expect(posts, hasLength(1), reason: 'nothing is sent to freeze');

      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      async.flushMicrotasks();
      expect(posts, hasLength(2), reason: 'the held batch goes out');

      unawaited(service.dispose());
      async.elapse(DosageAudioBuffer.flushDeadline);
    });
  });

  test(
    'backgrounding flushes once, as the app leaves the foreground',
    () async {
      final posts = <http.Request>[];
      final buffer = DosageAudioBuffer(httpClient: countPosts(posts));
      final service = AnalyticsUpdateService(
        _SignedInDataService(mxid, token),
        audioBuffer: buffer,
      );
      buffer.start();
      buffer.record(playback(), accessToken: token);

      service.didChangeAppLifecycleState(AppLifecycleState.inactive);
      await pumpEventQueue();
      expect(posts, hasLength(1));

      buffer.record(playback(), accessToken: token);
      // On to the background, then a wake in the background and back.
      for (final state in [
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
      ]) {
        service.didChangeAppLifecycleState(state);
      }
      await pumpEventQueue();
      expect(
        posts,
        hasLength(1),
        reason: 'no flush while out of the foreground',
      );

      service.didChangeAppLifecycleState(AppLifecycleState.resumed);
      await pumpEventQueue();
      expect(posts, hasLength(2), reason: 'the return sends what was held');

      buffer.record(playback(), accessToken: token);
      service.didChangeAppLifecycleState(AppLifecycleState.inactive);
      await pumpEventQueue();
      expect(posts, hasLength(3), reason: 'the next move off resumed flushes');
    },
  );

  // A stretch over [DosageAudioBuffer.maxObservedGap] declares no coverage, so
  // the time away must not be sealed together with the visit after it.
  for (final (platform, iOS) in [('iOS', true), ('Android', false)]) {
    test('a short visit after a day away declares its own coverage on '
        '$platform', () async {
      gate.opensIn = (state) =>
          SuspensionGate.isOpenIn(state, iOS: iOS, android: !iOS);
      const leaving = [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
      ];
      const returning = [
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ];
      var clock = DateTime.utc(2026, 1, 1, 12);
      final posts = <http.Request>[];
      final buffer = DosageAudioBuffer(
        now: () => clock,
        httpClient: countPosts(posts),
      );
      final service = AnalyticsUpdateService(
        _SignedInDataService(mxid, token),
        audioBuffer: buffer,
      );
      buffer.start();
      clock = clock.add(const Duration(minutes: 2));
      leaving.forEach(service.didChangeAppLifecycleState);
      await pumpEventQueue();

      clock = clock.add(const Duration(days: 1));
      final cameBack = clock;
      returning.forEach(service.didChangeAppLifecycleState);
      await pumpEventQueue();

      // Gone again before a heartbeat.
      clock = clock.add(const Duration(minutes: 2));
      buffer.record(playback(), accessToken: token);
      leaving.forEach(service.didChangeAppLifecycleState);
      await pumpEventQueue();

      final visit = jsonDecode(posts.last.body) as Map<String, dynamic>;
      expect(visit['events'], hasLength(1));
      expect(
        visit['coverage'],
        contains(
          allOf(
            containsPair('category', 'peer'),
            containsPair('period_start', cameBack.toIso8601String()),
            containsPair('period_end', clock.toIso8601String()),
          ),
        ),
      );
    });
  }

  test('the first departure flushes when the app came to the front after the '
      'service was built', () async {
    final posts = <http.Request>[];
    final buffer = DosageAudioBuffer(httpClient: countPosts(posts));
    binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    final service = AnalyticsUpdateService(
      _SignedInDataService(mxid, token),
      tracker: DosageEngagementTracker(),
      audioBuffer: buffer,
    );
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    service.start();
    addTearDown(service.dispose);
    buffer.record(playback(), accessToken: token);

    binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await pumpEventQueue();

    expect(posts, hasLength(1));
  });

  group('where the OS does not suspend the app yet', () {
    /// How many flushes were sent after each of [states], from `resumed`.
    Future<List<int>> flushesAfter(List<AppLifecycleState> states) async {
      final posts = <http.Request>[];
      final buffer = DosageAudioBuffer(httpClient: countPosts(posts));
      final service = AnalyticsUpdateService(
        _SignedInDataService(mxid, token),
        audioBuffer: buffer,
      );
      buffer.start();
      final counts = <int>[];
      for (final state in states) {
        buffer.record(playback(), accessToken: token);
        service.didChangeAppLifecycleState(state);
        await pumpEventQueue();
        counts.add(posts.length);
      }
      return counts;
    }

    test('the web flushes when the window loses focus and again when the tab '
        'is hidden', () async {
      gate.opensIn = (state) =>
          SuspensionGate.isOpenIn(state, iOS: false, android: false);
      expect(
        await flushesAfter([
          AppLifecycleState.inactive,
          AppLifecycleState.hidden,
        ]),
        [1, 2],
      );
    });

    test('Android flushes until the app is stopped', () async {
      gate.opensIn = (state) =>
          SuspensionGate.isOpenIn(state, iOS: false, android: true);
      expect(
        await flushesAfter([
          AppLifecycleState.inactive,
          AppLifecycleState.hidden,
          AppLifecycleState.paused,
        ]),
        [1, 2, 2],
      );
    });
  });
}
