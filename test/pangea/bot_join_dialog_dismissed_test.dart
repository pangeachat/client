import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_storage/get_storage.dart';
import 'package:matrix/matrix.dart';
import 'package:sentry_flutter/sentry_flutter.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:fluffychat/features/activity_sessions/activity_role_model.dart';
import 'package:fluffychat/features/activity_sessions/activity_roles_model.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/utils/suspension_gate.dart';
import 'package:fluffychat/routes/chat/activity_sessions/bot_join_error_dialog.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';
import 'get_test_client.dart';
import 'sentry_capture_harness.dart';

/// CLIENT-EJY: the "Play with Pangea Bot" loading dialog waits on `/sync` for
/// the bot to take its seat and then pops itself. A learner who dismissed the
/// dialog while it waited left that pop running on a disposed State, which
/// threw `Null check operator used on a null value` — into the dialog's own
/// catch, which reported it to Sentry. Dismissing changes nothing about the
/// session — the bot marker is already written, so the bot still joins and
/// the start page moves on — it just must not report anything, and must not
/// pop the page underneath in the dialog's place.
void main() {
  const botId = '@pangeabot:fakeServer.notExisting';
  // FakeMatrixApi's magic room id — the only room whose state PUTs
  // (`addBotToActivity`) the fake homeserver accepts.
  const roomId = '!1234:fakeServer.notExisting';

  late Client client;
  late _SeatedBotRoom room;
  late SentryCaptureHarness sentry;

  setUpAll(() async {
    // `BotName.byEnvironment` reads the GetStorage-backed environment override
    // before dotenv, and GetStorage (and BotFace's image cache) need a
    // path_provider directory to open.
    final tempDir = Directory.systemTemp.createTempSync('bot_join_dialog');
    addTearDown(() => tempDir.deleteSync(recursive: true));
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (methodCall) async => tempDir.path,
        );
    await GetStorage.init('env_override');
    dotenv.testLoad(mergeWith: {'BOT_NAME': botId});
    // BotFace's image cache keeps its index in sqflite, which has no platform
    // channel here; point it at the ffi factory so it opens instead of
    // throwing mid-test.
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    client = await getTestClient();
    room = _SeatedBotRoom(id: roomId, client: client, botId: botId);
    sentry = SentryCaptureHarness();
    await sentry.init();
  });

  tearDown(() async {
    await sentry.close();
    await client.dispose();
  });

  /// The dialog's BotFace fails its Rive file load in the test VM (no native
  /// library) as an uncaught async error, which would end the test body on
  /// the spot. A widget's futures belong to the zone that built it, so build
  /// the dialog under a guard that drops Rive's failure and hands anything
  /// else — the pop under test included — to the binding, where
  /// `takeException` reads it.
  Future<void> pumpUnderGuard(WidgetTester tester, [Duration? duration]) =>
      runZonedGuarded(() => tester.pump(duration), (e, s) {
        if ('$e$s'.contains('rive_native')) return;
        FlutterError.reportError(FlutterErrorDetails(exception: e, stack: s));
      })!;

  /// A page with one button that opens the dialog. Pumped under the fake
  /// clock, which is what lets the localizations load before the first tap.
  Future<void> pumpPage(
    WidgetTester tester, {
    Duration wait = const Duration(seconds: 5),
    Duration hardLimit = const Duration(seconds: 25),
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showDialog(
                context: context,
                builder: (_) => PlayWithBotLoadingDialog(
                  room: room,
                  wait: wait,
                  hardLimit: hardLimit,
                ),
              ),
              child: const Text('play with bot'),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  /// Opens the dialog and returns once its join flow has written the bot
  /// marker and checked membership — from here on the only thing it waits on
  /// is the bot's seat arriving on `/sync`.
  ///
  /// Call inside [WidgetTester.runAsync]: the join flow round-trips the fake
  /// homeserver, which the tester's fake clock never advances.
  Future<void> openDialog(WidgetTester tester) async {
    // Plain pumps from here: the dialog's progress indicator animates
    // forever, so pumpAndSettle would never settle.
    await tester.tap(find.text('play with bot'));
    await pumpUnderGuard(tester);
    await pumpUnderGuard(tester, const Duration(milliseconds: 300));
    expect(find.byType(PlayWithBotLoadingDialog), findsOneWidget);
    await room.participantsRequested.future;
  }

  /// The bot takes its seat and the next sync lands. Returns once the
  /// dialog's reaction to it — the pop under test — has fully run.
  Future<void> seatBot(WidgetTester tester) async {
    room.setState(
      Event(
        type: PangeaEventTypes.activityRole,
        content: ActivityRolesModel({
          'role-1': ActivityRoleModel(id: 'role-1', userId: botId, role: 'Bot'),
        }).toJson(),
        senderId: botId,
        eventId: '\$role',
        originServerTs: DateTime.utc(2026, 1, 1, 12),
        stateKey: '',
        room: room,
      ),
    );
    client.onSync.add(SyncUpdate(nextBatch: 'bot-seated'));
    // A zero-length timer fires only once every pending microtask has run,
    // which is the whole sync → seat check → pop chain.
    await Future<void>.delayed(Duration.zero);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    // Then give any report the chain started time to reach the harness before
    // the caller asserts none was made. `logError` does not await
    // `Sentry.captureException`, so `beforeSend` runs turns later: without
    // this, "no event captured" also passes when an event simply had not
    // landed yet. That is how these assertions stayed green on CI while
    // failing locally, and it is a false green — the direction that hides a
    // regression rather than inventing one.
    await Future<void>.delayed(const Duration(milliseconds: 200));
  }

  testWidgets('the dialog pops itself once the bot takes its seat', (
    tester,
  ) async {
    await pumpPage(tester);
    await tester.runAsync(() async {
      await sentry.expectNoReport(() async {
        await openDialog(tester);
        await seatBot(tester);
      });
    });
    expect(tester.takeException(), isNull);
    expect(find.byType(PlayWithBotLoadingDialog), findsNothing);
    expect(find.text('play with bot'), findsOneWidget);
  });

  testWidgets(
    'a dialog dismissed while waiting for the bot does not pop a disposed route',
    (tester) async {
      await pumpPage(tester);
      await tester.runAsync(() async {
        await sentry.expectNoReport(() async {
          await openDialog(tester);

          // The learner taps outside the dialog while the seat is pending.
          await tester.tapAt(const Offset(5, 5));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 300));
          expect(find.byType(PlayWithBotLoadingDialog), findsNothing);

          await seatBot(tester);
        });
      });
      expect(tester.takeException(), isNull);
      // The page under the dialog is still there — nothing popped in its place.
      expect(find.text('play with bot'), findsOneWidget);
    },
  );

  // CLIENT-F12: the participant list can miss a bot that the launcher's own
  // invite brings in, so the dialog invites it too and Synapse refuses because
  // the bot has joined. The bot being in is what the invite was for, so that
  // refusal is not reported; any other one still is.
  group('when the participant list misses the bot', () {
    const invite = '/client/v3/rooms/!1234%3AfakeServer.notExisting/invite';

    setUp(() {
      room = _SeatedBotRoom(
        id: roomId,
        client: client,
        botId: botId,
        botListed: false,
      );
    });

    void refuseInvite(String error) =>
        FakeMatrixApi.currentApi!.api['POST']![invite] = (_) => {
          'errcode': 'M_FORBIDDEN',
          'error': error,
        };

    testWidgets('a refusal because the bot already joined is not reported', (
      tester,
    ) async {
      refuseInvite('$botId is already in the room.');
      await pumpPage(tester);
      await tester.runAsync(() async {
        await sentry.expectNoReport(() async {
          await openDialog(tester);
          await seatBot(tester);
        });
      });
      expect(FakeMatrixApi.calledEndpoints[invite], hasLength(1));
      expect(tester.takeException(), isNull);
      expect(find.byType(PlayWithBotLoadingDialog), findsNothing);
    });

    testWidgets('any other refusal is still reported', (tester) async {
      refuseInvite("You don't have permission to invite users");
      await pumpPage(tester);
      late SentryEvent event;
      await tester.runAsync(() async {
        final reported = sentry.capture(() {});
        await openDialog(tester);
        event = await reported;
        await seatBot(tester);
      });
      expect(event.level, SentryLevel.warning);
      expect(event.throwable, isA<MatrixException>());
      expect(tester.takeException(), isNull);
      expect(find.byType(PlayWithBotLoadingDialog), findsNothing);
    });
  });

  // CLIENT-ENE: when the wait runs out, the app may simply not have taken in
  // a seat the server already holds (a busy main thread, or a phone app just
  // back from the background, #9885). The dialog asks the server once before
  // it shows the error.
  group('when the wait for the seat runs out', () {
    const rolesPath =
        '/client/v3/rooms/!1234%3AfakeServer.notExisting/state/pangea.activity_roles';
    const wait = Duration(milliseconds: 200);
    const hardLimit = Duration(milliseconds: 800);

    void serverRoles(Object? Function() answer) =>
        FakeMatrixApi.currentApi!.api['GET']![rolesPath] = (_) => answer();

    Map<String, Object?> rolesHeldBy(String userId) => ActivityRolesModel({
      'role-1': ActivityRoleModel(id: 'role-1', userId: userId, role: 'Bot'),
    }).toJson();

    Finder errorMessage() => find.textContaining('taking a while');

    /// Lets [duration] of real time pass and redraws the dialog.
    Future<void> elapse(WidgetTester tester, Duration duration) async {
      await Future<void>.delayed(duration);
      await pumpUnderGuard(tester);
      await pumpUnderGuard(tester);
    }

    testWidgets(
      'a seat the server holds shows no error and keeps the spinner until '
      'the app has it',
      (tester) async {
        serverRoles(() => rolesHeldBy(botId));
        await pumpPage(tester, wait: wait, hardLimit: hardLimit);
        await tester.runAsync(() async {
          await sentry.expectNoReport(() async {
            await openDialog(tester);
            await elapse(tester, wait + const Duration(milliseconds: 200));
            expect(FakeMatrixApi.calledEndpoints[rolesPath], hasLength(1));
            // The server's answer alone does not close the dialog.
            expect(find.byType(PlayWithBotLoadingDialog), findsOneWidget);
            expect(errorMessage(), findsNothing);
            expect(find.byType(LinearProgressIndicator), findsOneWidget);
            await seatBot(tester);
          });
        });
        expect(tester.takeException(), isNull);
        expect(find.byType(PlayWithBotLoadingDialog), findsNothing);
      },
    );

    testWidgets('a seat the server holds that never reaches the app shows '
        'the error after the hard limit', (tester) async {
      serverRoles(() => rolesHeldBy(botId));
      await pumpPage(tester, wait: wait, hardLimit: hardLimit);
      late SentryEvent event;
      await tester.runAsync(() async {
        final reported = sentry.capture(() {});
        await openDialog(tester);
        event = await reported;
        await elapse(tester, Duration.zero);
        expect(errorMessage(), findsOneWidget);
        await seatBot(tester);
      });
      expect(event.throwable, isA<TimeoutException>());
      expect(
        (event.throwable as TimeoutException).message,
        'bot join: local copy of seat',
      );
      expect(tester.takeException(), isNull);
      expect(find.byType(PlayWithBotLoadingDialog), findsNothing);
    });

    for (final (name, answer) in [
      ('no roles yet', () => {'errcode': 'M_NOT_FOUND', 'error': 'Not found'}),
      ('a seat held by someone else', () => rolesHeldBy('@alice:example.com')),
    ]) {
      testWidgets('the server saying no ($name) shows the error and reports '
          'CLIENT-ENE', (tester) async {
        serverRoles(answer);
        await pumpPage(tester, wait: wait, hardLimit: hardLimit);
        late SentryEvent event;
        await tester.runAsync(() async {
          final reported = sentry.capture(() {});
          await openDialog(tester);
          event = await reported;
          await elapse(tester, Duration.zero);
          expect(errorMessage(), findsOneWidget);
          expect(FakeMatrixApi.calledEndpoints[rolesPath], hasLength(1));
          // The bot joining late still closes the dialog, as before.
          await seatBot(tester);
        });
        expect(event.level, SentryLevel.warning);
        expect(event.throwable, isA<TimeoutException>());
        expect(
          (event.throwable as TimeoutException).message,
          'bot join: activity session',
        );
        expect(tester.takeException(), isNull);
        expect(find.byType(PlayWithBotLoadingDialog), findsNothing);
      });
    }

    // TigToggle's repro on #9885: the learner leaves for the home screen
    // while the bot joins, and comes back after the wait has run out.
    testWidgets('an app in the background asks the server only once it is '
        'back, and shows no error', (tester) async {
      serverRoles(() => rolesHeldBy(botId));
      addTearDown(SuspensionGate.instance.resetForTest);
      await pumpPage(tester, wait: wait, hardLimit: hardLimit);
      await tester.runAsync(() async {
        await sentry.expectNoReport(() async {
          // Gone before the wait can run out, however slow this runner is.
          SuspensionGate.instance.opensIn = (state) =>
              state == AppLifecycleState.resumed;
          SuspensionGate.instance.didChangeAppLifecycleState(
            AppLifecycleState.paused,
          );
          await openDialog(tester);
          await elapse(tester, wait + hardLimit);
          expect(FakeMatrixApi.calledEndpoints[rolesPath], isNull);
          expect(errorMessage(), findsNothing);

          SuspensionGate.instance.didChangeAppLifecycleState(
            AppLifecycleState.resumed,
          );
          await elapse(tester, const Duration(milliseconds: 100));
          expect(FakeMatrixApi.calledEndpoints[rolesPath], hasLength(1));
          expect(errorMessage(), findsNothing);
          await seatBot(tester);
        });
      });
      expect(tester.takeException(), isNull);
      expect(find.byType(PlayWithBotLoadingDialog), findsNothing);
    });

    // The bot left mid-session (#8099), its role entry is still there, and
    // the dialog could not invite it back. The room is built in setUp, off
    // the test's fake clock, so its completer fires under runAsync.
    group('when the dialog cannot invite the bot back', () {
      setUp(() {
        room = _SeatedBotRoom(
          id: roomId,
          client: client,
          botId: botId,
          botListed: false,
        );
        FakeMatrixApi
                .currentApi!
                .api['POST']!['/client/v3/rooms/!1234%3AfakeServer.notExisting/invite'] =
            (_) => {
              'errcode': 'M_FORBIDDEN',
              'error': "You don't have permission to invite users",
            };
      });

      testWidgets('a seat the server lists for it is not taken as the '
          'bot\'s, and reports CLIENT-ENE', (tester) async {
        serverRoles(() => rolesHeldBy(botId));
        await pumpPage(
          tester,
          wait: wait,
          hardLimit: const Duration(seconds: 3),
        );
        await tester.runAsync(() async {
          await openDialog(tester);
          await elapse(tester, wait + const Duration(milliseconds: 300));
          expect(errorMessage(), findsOneWidget);
          await seatBot(tester);
        });
        final timeouts = sentry.events
            .map((e) => e.throwable)
            .whereType<TimeoutException>()
            .map((e) => e.message);
        expect(timeouts, ['bot join: activity session']);
        expect(tester.takeException(), isNull);
        expect(find.byType(PlayWithBotLoadingDialog), findsNothing);
      });
    });

    group('a check that fails', () {
      setUp(() {
        serverRoles(() => throw const SocketException('Bad file descriptor'));
      });

      testWidgets('is reported and keeps waiting: a seat that then arrives '
          'closes the dialog with no error', (tester) async {
        // A roomy limit: the seat must land before it, on a loaded runner too.
        await pumpPage(
          tester,
          wait: wait,
          hardLimit: const Duration(seconds: 3),
        );
        late SentryEvent event;
        await tester.runAsync(() async {
          final reported = sentry.capture(() {});
          await openDialog(tester);
          event = await reported;
          await elapse(tester, Duration.zero);
          expect(errorMessage(), findsNothing);
          expect(find.byType(PlayWithBotLoadingDialog), findsOneWidget);
          await sentry.expectNoReport(() => seatBot(tester));
        });
        expect(event.throwable, isNot(isA<TimeoutException>()));
        expect(tester.takeException(), isNull);
        expect(find.byType(PlayWithBotLoadingDialog), findsNothing);
      });

      testWidgets('shows the error and reports CLIENT-ENE once the hard '
          'limit passes', (tester) async {
        await pumpPage(tester, wait: wait, hardLimit: hardLimit);
        late SentryEvent timeout;
        await tester.runAsync(() async {
          final checkFailed = sentry.capture(() {});
          await openDialog(tester);
          await checkFailed;
          await elapse(tester, Duration.zero);
          expect(errorMessage(), findsNothing);
          final reported = sentry.capture(() {});
          timeout = await reported;
          await elapse(tester, Duration.zero);
          expect(errorMessage(), findsOneWidget);
          await seatBot(tester);
        });
        expect(timeout.throwable, isA<TimeoutException>());
        expect(
          (timeout.throwable as TimeoutException).message,
          'bot join: activity session',
        );
        expect(tester.takeException(), isNull);
        expect(find.byType(PlayWithBotLoadingDialog), findsNothing);
      });
    });
  });
}

/// A session room whose bot is already a joined member. While [botListed],
/// the participant list shows it, so the dialog's re-invite guard is a no-op
/// and the only thing it waits on is the seat.
class _SeatedBotRoom extends Room {
  _SeatedBotRoom({
    required super.id,
    required super.client,
    required this.botId,
    this.botListed = true,
  });

  final String botId;
  final bool botListed;

  /// Completes the first time the dialog checks membership — the last step
  /// of its join flow before it settles in to wait on `/sync`.
  final participantsRequested = Completer<void>();

  @override
  Future<List<User>> requestParticipants([
    List<Membership> membershipFilter = const [
      Membership.join,
      Membership.invite,
      Membership.knock,
    ],
    bool suppressWarning = false,
    bool? cache,
  ]) async {
    if (!participantsRequested.isCompleted) participantsRequested.complete();
    return [if (botListed) User(botId, membership: 'join', room: this)];
  }
}
