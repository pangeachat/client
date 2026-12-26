import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fluffychat/features/subscription/models/subscription_state.dart';
import 'package:fluffychat/features/subscription/pro_gift/pro_gift_announcer.dart';
import 'package:fluffychat/features/subscription/pro_gift/pro_gift_notice.dart';
import 'package:fluffychat/features/subscription/repo_v2/subscription_status_response.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/utils/open_dialogs.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';
import 'package:fluffychat/widgets/star_rain_widget.dart';
import '../get_test_client.dart';

/// Over the app, an account is told once for each gift that it was given
/// Pro, and the notice waits its turn behind another dialog
/// (subscriptions.instructions.md § Managing a subscription).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // The notice draws the star art, a CachedNetworkImage, whose cache manager
  // asks path_provider for a folder first. The answer never comes, so the
  // cache does no file work and leaves no cleanup timer running after a test.
  setUpAll(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (methodCall) => Completer<Object?>().future,
        );
  });

  late _RecordServer server;
  late Client client;
  late ValueNotifier<SubscriptionState> subscription;

  SubscriptionState active(List<String> refs) => SubscriptionActive(
    SubscriptionStatusResponse.fromJson({
      'access_level': 'full',
      'entitlements': [
        for (final ref in refs)
          {
            'entitlementRef': ref,
            'type': ref.startsWith('seat') ? 'seat' : 'comp',
            'status': 'active',
            'ends_at': null,
          },
      ],
      'trial_eligible': false,
      'trial_claimed': false,
    }),
  );

  Future<void> setUpClient(WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    OpenDialogs.instance.reset();
    server = _RecordServer();
    subscription = ValueNotifier(SubscriptionLoading());
    // Real requests against the fake server need real time.
    client = (await tester.runAsync(() => getTestClient(httpClient: server)))!;
    addTearDown(() => tester.runAsync(client.dispose));
    addTearDown(subscription.dispose);
  }

  Future<void> pumpShell(WidgetTester tester, {bool mounted = true}) =>
      tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          navigatorObservers: [OpenDialogs.instance.observer()],
          home: Scaffold(
            body: mounted
                ? ProGiftAnnouncer(subscription: subscription, client: client)
                : const SizedBox.shrink(),
          ),
        ),
      );

  /// Lets the announcer's requests to the fake server finish, then builds.
  Future<void> settleRequests(WidgetTester tester) async {
    for (var i = 0; i < 3; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump(Duration.zero);
    }
  }

  Future<void> closeNotice(WidgetTester tester) async {
    await tester.tap(find.text('Got it!'));
    // Past the dialog's exit and the confetti's own end.
    await tester.pump(const Duration(seconds: 6));
    await settleRequests(tester);
  }

  testWidgets('a gift is announced with confetti once the status loads, '
      'recorded, and not announced again', (tester) async {
    await setUpClient(tester);
    await pumpShell(tester);
    await tester.pump(Duration.zero);
    expect(find.byType(ProGiftDialog), findsNothing);

    subscription.value = active(['seat:1']);
    await settleRequests(tester);
    expect(find.byType(ProGiftDialog), findsOneWidget);
    expect(find.byType(StarRainWidget), findsOneWidget);
    expect(find.text('A gift from your teacher'), findsOneWidget);
    expect(server.saved?['refs'], ['seat:1']);

    await closeNotice(tester);
    subscription.value = active(['seat:1']);
    await settleRequests(tester);
    expect(find.byType(ProGiftDialog), findsNothing);
  });

  testWidgets('it waits for another open dialog and records nothing until '
      'its own notice opens', (tester) async {
    await setUpClient(tester);
    await pumpShell(tester);
    await tester.pump(Duration.zero);

    unawaited(
      showDialog<void>(
        context: tester.element(find.byType(Scaffold)),
        builder: (_) => const AlertDialog(title: Text('Something else')),
      ),
    );
    await tester.pump(Duration.zero);
    await tester.pump(Duration.zero);

    subscription.value = active(['seat:1']);
    await settleRequests(tester);
    expect(find.byType(ProGiftDialog), findsNothing);
    expect(server.saved, isNull);

    Navigator.of(tester.element(find.text('Something else'))).pop();
    await tester.pump(const Duration(milliseconds: 400));
    await settleRequests(tester);
    expect(find.byType(ProGiftDialog), findsOneWidget);
    expect(server.saved?['refs'], ['seat:1']);

    await closeNotice(tester);
  });

  testWidgets('a gift that arrives while a notice is up is announced after '
      'it', (tester) async {
    await setUpClient(tester);
    await pumpShell(tester);
    subscription.value = active(['seat:1']);
    await settleRequests(tester);
    expect(find.text('A gift from your teacher'), findsOneWidget);

    subscription.value = active(['seat:1', 'manual:x']);
    await settleRequests(tester);
    expect(find.byType(ProGiftDialog), findsOneWidget);

    await closeNotice(tester);
    expect(find.text('A gift from Pangea Chat'), findsOneWidget);
    expect(find.text('A gift from your teacher'), findsNothing);
    expect(server.saved?['refs'], unorderedEquals(['seat:1', 'manual:x']));

    await closeNotice(tester);
  });

  testWidgets('a shell replaced during the read records nothing, so the gift '
      'is still announced later', (tester) async {
    await setUpClient(tester);
    await pumpShell(tester);
    server.holdReads = Completer();
    subscription.value = active(['seat:1']);
    await tester.pump(Duration.zero);

    await pumpShell(tester, mounted: false);
    server.holdReads!.complete();
    await settleRequests(tester);
    expect(find.byType(ProGiftDialog), findsNothing);
    expect(server.saved, isNull);
  });

  testWidgets('a gift whose save is slow or fails is not announced twice in '
      'one session', (tester) async {
    await setUpClient(tester);
    server.failSaves = true;
    await pumpShell(tester);
    subscription.value = active(['seat:1']);
    await settleRequests(tester);
    expect(find.byType(ProGiftDialog), findsOneWidget);

    await closeNotice(tester);
    subscription.value = active(['seat:1']);
    await settleRequests(tester);
    expect(find.byType(ProGiftDialog), findsNothing);
    expect(server.saved, isNull);
  });

  testWidgets('a failed read announces nothing and records nothing', (
    tester,
  ) async {
    await setUpClient(tester);
    server.failReads = true;
    await pumpShell(tester);
    subscription.value = active(['seat:1']);
    await settleRequests(tester);
    expect(find.byType(ProGiftDialog), findsNothing);
    expect(server.saved, isNull);
  });
}

/// Keeps the account's record of announced gifts, as a homeserver does, and
/// leaves the rest to [FakeMatrixApi].
class _RecordServer extends FakeMatrixApi {
  Map<String, Object?>? saved;
  bool failReads = false;
  bool failSaves = false;
  Completer<void>? holdReads;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (!request.url.path.endsWith(
      '/account_data/${PangeaEventTypes.announcedProGifts}',
    )) {
      return super.send(request);
    }
    http.StreamedResponse answer(int code, Object body) =>
        http.StreamedResponse(
          Stream.value(utf8.encode(jsonEncode(body))),
          code,
          request: request,
        );
    if (request.method == 'PUT') {
      if (failSaves) {
        return answer(500, {'errcode': 'M_UNKNOWN', 'error': 'down'});
      }
      saved = jsonDecode((request as http.Request).body);
      return answer(200, {});
    }
    await holdReads?.future;
    if (failReads) {
      return answer(500, {'errcode': 'M_UNKNOWN', 'error': 'down'});
    }
    final record = saved;
    return record == null
        ? answer(404, {'errcode': 'M_NOT_FOUND', 'error': 'none'})
        : answer(200, record);
  }
}
