import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:intl/intl.dart';
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fluffychat/features/subscription/pro_gift/pro_gift.dart';
import 'package:fluffychat/features/subscription/pro_gift/pro_gift_announcements.dart';
import 'package:fluffychat/features/subscription/pro_gift/pro_gift_notice.dart';
import 'package:fluffychat/features/subscription/repo_v2/subscription_status_response.dart';
import 'package:fluffychat/features/subscription/widgets/pro_features_card.dart';
import 'package:fluffychat/features/subscription/widgets/star_background.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';
import 'package:fluffychat/routes/onboarding/account_updater.dart';
import 'package:fluffychat/routes/onboarding/avatar_provider.dart';
import 'package:fluffychat/routes/onboarding/course_provider.dart';
import 'package:fluffychat/routes/onboarding/onboarding_state_controller.dart';
import 'package:fluffychat/routes/onboarding/onboarding_step_views/pro_gift_step_view.dart';
import 'package:fluffychat/routes/onboarding/onboarding_steps/closing_onboarding_step.dart';
import 'package:fluffychat/routes/onboarding/onboarding_steps/free_trial_step.dart';
import 'package:fluffychat/routes/onboarding/onboarding_steps/pro_gift_step.dart';
import 'package:fluffychat/routes/onboarding/trial_info_provider.dart';
import 'package:fluffychat/widgets/star_rain_widget.dart';
import '../get_test_client.dart';

/// An account given Pro, by a teacher's seat or by Pangea Chat, is told once
/// for each gift who gave it and until when, and onboarding tells a new
/// account in place of the free-trial offer
/// (subscriptions.instructions.md § Managing a subscription).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final ends = DateTime.now().add(const Duration(days: 30));

  Map<String, dynamic> entitlement(
    String type, {
    String? ref,
    String state = 'active',
    Object? endsAt = _unset,
  }) => {
    'entitlementRef': ref ?? '$type:1',
    'type': type,
    'status': state,
    'ends_at': identical(endsAt, _unset)
        ? ends.toIso8601String()
        : (endsAt as DateTime?)?.toIso8601String(),
  };

  SubscriptionStatusResponse status(List<Map<String, dynamic>> entitlements) =>
      SubscriptionStatusResponse.fromJson({
        'access_level': 'full',
        'entitlements': entitlements,
        'trial_eligible': true,
        'trial_claimed': false,
      });

  group('SubscriptionStatusResponse.proGifts', () {
    test('a seat is from the teacher and a comp is from Pangea Chat', () {
      final gifts = status([
        entitlement('seat'),
        entitlement('comp', ref: 'manual:@a:b'),
      ]).proGifts;
      expect(gifts.map((g) => (g.entitlementRef, g.giver)), [
        ('seat:1', ProGiver.teacher),
        ('manual:@a:b', ProGiver.pangeaChat),
      ]);
      expect(gifts.first.endsAt, isNotNull);
    });

    test('paid plans, trials, unknown kinds and ended gifts are not gifts', () {
      expect(
        status([
          entitlement('paid'),
          entitlement('trial'),
          entitlement('something_new'),
          entitlement('seat', state: 'canceled'),
          entitlement(
            'comp',
            endsAt: DateTime.now().subtract(const Duration(days: 1)),
          ),
        ]).proGifts,
        isEmpty,
      );
    });

    test(
      'a lifetime grant has no end, stored as null or far in the future',
      () {
        for (final endsAt in [null, DateTime(2126)]) {
          expect(
            status([
              entitlement('comp', endsAt: endsAt),
            ]).proGifts.single.endsAt,
            isNull,
            reason: '$endsAt',
          );
        }
      },
    );
  });

  group('announced once', () {
    late _AccountDataServer server;
    late Client client;

    setUp(() async {
      server = _AccountDataServer();
      client = await getTestClient(httpClient: server);
    });

    tearDown(() => client.dispose());

    test('a gift is unannounced until marked, and stays marked when it is '
        'renewed or extended on the same ref', () async {
      final first = status([entitlement('seat')]);
      final gifts = await client.unannouncedProGifts(first);
      expect(gifts, hasLength(1));

      await client.markProGiftsAnnounced(gifts);
      expect(server.saved, {
        'refs': ['seat:1'],
      });

      final renewed = status([
        entitlement('seat', endsAt: ends.add(const Duration(days: 365))),
      ]);
      expect(await client.unannouncedProGifts(renewed), isEmpty);
    });

    test('a new gift is announced without repeating an old one, and the '
        'record keeps both', () async {
      await client.markProGiftsAnnounced(
        status([entitlement('seat')]).proGifts,
      );

      final both = status([
        entitlement('seat'),
        entitlement('comp', ref: 'promise:x'),
      ]);
      final gifts = await client.unannouncedProGifts(both);
      expect(gifts.map((g) => g.entitlementRef), ['promise:x']);

      await client.markProGiftsAnnounced(gifts);
      expect(server.saved?['refs'], unorderedEquals(['seat:1', 'promise:x']));
    });

    test('what another device announced is read from the account, not '
        'repeated from this device\'s empty copy', () async {
      server.saved = {
        'refs': ['seat:1'],
      };
      expect(
        await client.unannouncedProGifts(status([entitlement('seat')])),
        isEmpty,
      );
    });

    test(
      'a device whose copy is older than the account\'s neither repeats '
      'what another device announced nor drops it on its next save',
      () async {
        client.accountData[PangeaEventTypes.announcedProGifts] = BasicEvent(
          type: PangeaEventTypes.announcedProGifts,
          content: {
            'refs': ['seat:1'],
          },
        );
        server.saved = {
          'refs': ['seat:1', 'promise:x'],
        };
        final all = status([
          entitlement('seat'),
          entitlement('comp', ref: 'promise:x'),
          entitlement('comp', ref: 'gift:y'),
        ]);
        final gifts = await client.unannouncedProGifts(all);
        expect(gifts.map((g) => g.entitlementRef), ['gift:y']);

        await client.markProGiftsAnnounced(gifts);
        expect(
          server.saved?['refs'],
          unorderedEquals(['seat:1', 'promise:x', 'gift:y']),
        );
      },
    );

    test('an account that cannot be read announces nothing', () async {
      server.failReads = true;
      await expectLater(
        client.unannouncedProGifts(status([entitlement('seat')])),
        throwsException,
      );
    });

    test('an account with no gift asks the server nothing', () async {
      server.failReads = true;
      expect(await client.unannouncedProGifts(status([])), isEmpty);
    });
  });

  group('closing onboarding step', () {
    late Client client;

    setUpAll(() async => client = await getTestClient());
    tearDownAll(() => client.dispose());

    OnboardingStateController state(TrialInfoProvider trialInfo) =>
        OnboardingStateController(
          accountUpdater: MockAccountUpdater(),
          courseProvider: MockCourseProvider(),
          avatarProvider: MockAvatarProvider(),
          trialInfoProvider: trialInfo,
        );

    final gift = ProGift(
      entitlementRef: 'seat:1',
      giver: ProGiver.teacher,
      endsAt: ends,
    );

    test('a gifted account gets the notice where the trial offer would '
        'be', () async {
      final trialInfo = _TrialInfo(gifts: [gift], trial: false);
      final s = state(trialInfo);
      expect(hasClosingOnboardingStep(s), isTrue);

      final step = closingOnboardingStep(client: client, state: s);
      expect(step, isA<ProGiftOnboardingStep>());
      expect(await step!.execute(), isNull);
      expect(trialInfo.announced, [gift]);
    });

    test('an account with nothing given still gets the trial offer', () {
      final s = state(_TrialInfo(gifts: const [], trial: true));
      expect(hasClosingOnboardingStep(s), isTrue);
      expect(
        closingOnboardingStep(client: client, state: s),
        isA<FreeTrialOnboardingStep>(),
      );
    });

    test('with neither, onboarding ends on its last question', () {
      final s = state(_TrialInfo(gifts: const [], trial: false));
      expect(hasClosingOnboardingStep(s), isFalse);
      expect(closingOnboardingStep(client: client, state: s), isNull);
    });

    test('a save that fails does not hold the person in onboarding', () async {
      final step = ProGiftOnboardingStep(
        client: client,
        state: state(_TrialInfo(gifts: [gift], trial: false, failSave: true)),
        maxRemainingSteps: 0,
        gifts: [gift],
      );
      expect(await step.execute(), isNull);
    });
  });

  group('the notice', () {
    late Client client;

    setUpAll(() async {
      SharedPreferences.setMockInitialValues({});
      client = await getTestClient();
      // The star background is a CachedNetworkImage, whose cache manager
      // needs path_provider; stub the channel to a temp dir.
      final tempDir = Directory.systemTemp.createTempSync('pro_gift');
      addTearDown(() => tempDir.deleteSync(recursive: true));
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'),
            (methodCall) async => tempDir.path,
          );
    });

    tearDownAll(() => client.dispose());

    Widget app(Widget home) => MaterialApp(
      locale: const Locale('en'),
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      home: home,
    );

    final gifts = [
      ProGift(entitlementRef: 'seat:1', giver: ProGiver.teacher, endsAt: ends),
      const ProGift(
        entitlementRef: 'manual:@a:b',
        giver: ProGiver.pangeaChat,
        endsAt: null,
      ),
    ];

    testWidgets('the dialog says who gave Pro and until when, for each '
        'gift', (tester) async {
      await tester.pumpWidget(app(Scaffold(body: ProGiftDialog(gifts: gifts))));
      await tester.pump(Duration.zero);
      await tester.pump(Duration.zero);

      expect(find.text('You have Pro!'), findsOneWidget);
      expect(find.text('A gift from your teacher'), findsOneWidget);
      expect(
        // The date is written the way the reader's language writes it.
        find.text('Yours until ${DateFormat.yMMMd('en').format(ends)}'),
        findsOneWidget,
      );
      expect(find.text('A gift from Pangea Chat'), findsOneWidget);
      expect(find.text('Yours to keep, with no end date'), findsOneWidget);
      expect(find.widgetWithText(ElevatedButton, 'Got it!'), findsOneWidget);
    });

    testWidgets('the dialog shows the same cards as the signup page, over '
        'the star art', (tester) async {
      await tester.pumpWidget(app(Scaffold(body: ProGiftDialog(gifts: gifts))));
      await tester.pump(Duration.zero);
      await tester.pump(Duration.zero);

      final dialog = find.byType(ProGiftDialog);
      expect(
        find.descendant(of: dialog, matching: find.byType(StarBackground)),
        findsOneWidget,
      );
      expect(
        find.descendant(of: dialog, matching: find.byType(ProGiftCards)),
        findsOneWidget,
      );
      expect(
        find.descendant(of: dialog, matching: find.byType(ProFeaturesCard)),
        findsOneWidget,
      );
    });

    testWidgets('on a short screen the button stays in sight and the keyboard '
        'scrolls the cards', (tester) async {
      tester.view.physicalSize = const Size(667, 320);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(app(Scaffold(body: ProGiftDialog(gifts: gifts))));
      await tester.pump(Duration.zero);
      await tester.pump(Duration.zero);

      final button = tester.getRect(
        find.widgetWithText(ElevatedButton, 'Got it!'),
      );
      expect(button.top, greaterThanOrEqualTo(0));
      expect(button.bottom, lessThanOrEqualTo(320));

      final scrollable = tester.state<ScrollableState>(
        find.descendant(
          of: find.byType(ProGiftDialog),
          matching: find.byType(Scrollable),
        ),
      );
      expect(scrollable.position.maxScrollExtent, greaterThan(0));
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
      await tester.pumpAndSettle();
      expect(scrollable.position.pixels, greaterThan(0));
    });

    testWidgets('onboarding shows the notice with confetti and the Pro '
        'features, and no trial offer', (tester) async {
      var forwarded = false;
      await tester.pumpWidget(
        app(
          ProGiftStepView(
            client: client,
            gifts: [gifts.first],
            forward: () => forwarded = true,
          ),
        ),
      );
      await tester.pump(Duration.zero);
      await tester.pump(Duration.zero);

      expect(find.text('You have Pro!'), findsOneWidget);
      expect(find.text('A gift from your teacher'), findsOneWidget);
      expect(find.byType(ProFeaturesCard), findsOneWidget);
      expect(find.byType(StarRainWidget), findsOneWidget);
      expect(find.text('No credit card required.'), findsNothing);

      await tester.tap(find.text("Let's go"));
      expect(forwarded, isTrue);

      // The confetti ends by itself (WCAG 2.2.2), and with it its timers.
      await tester.pump(const Duration(seconds: 6));
      expect(find.byType(StarRainWidget), findsNothing);
    });
  });
}

const _unset = Object();

class _TrialInfo implements TrialInfoProvider {
  final List<ProGift> gifts;
  final bool trial;
  final bool failSave;
  final List<ProGift> announced = [];

  _TrialInfo({required this.gifts, required this.trial, this.failSave = false});

  @override
  bool get shouldShowTrialPage => trial;

  @override
  Future<void> setShowedTrialPage() async {}

  @override
  List<ProGift> get proGiftsToAnnounce => gifts;

  @override
  Future<void> markProGiftsAnnounced(List<ProGift> gifts) async {
    if (failSave) throw Exception('save failed');
    announced.addAll(gifts);
  }
}

/// Answers the account's record of announced gifts itself, as a homeserver
/// keeps it, and leaves the rest to [FakeMatrixApi].
class _AccountDataServer extends FakeMatrixApi {
  Map<String, Object?>? saved;
  bool failReads = false;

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
      saved = jsonDecode((request as http.Request).body);
      return answer(200, {});
    }
    if (failReads) {
      return answer(500, {'errcode': 'M_UNKNOWN', 'error': 'down'});
    }
    final record = saved;
    return record == null
        ? answer(404, {'errcode': 'M_NOT_FOUND', 'error': 'none'})
        : answer(200, record);
  }
}
