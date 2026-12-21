import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';
import 'package:provider/provider.dart';

import 'package:fluffychat/features/user/user_constants.dart';
import 'package:fluffychat/features/user/user_model.dart' as pangea;
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/onboarding/account_updater.dart';
import 'package:fluffychat/routes/onboarding/avatar_provider.dart';
import 'package:fluffychat/routes/onboarding/course_provider.dart';
import 'package:fluffychat/routes/onboarding/onboarding_state_controller.dart';
import 'package:fluffychat/routes/onboarding/onboarding_step_views/profile_setup_step_view.dart';
import 'package:fluffychat/routes/onboarding/onboarding_steps/profile_setup_onboarding_step.dart';
import 'package:fluffychat/routes/onboarding/trial_info_provider.dart';
import 'package:fluffychat/widgets/matrix.dart';
import '../get_test_client.dart';

class _FakeMatrixState extends MatrixState {
  _FakeMatrixState(this._client);

  final Client _client;

  @override
  // ignore: must_call_super
  void initState() {}

  @override
  Client get client => _client;
}

/// Answers the page's profile request when the test says so.
class _SlowProfileClient extends Fake implements Client {
  final Completer<Profile> profile = Completer();

  @override
  String get userID => '@test:fakeServer.notExisting';

  @override
  Future<Profile> fetchOwnProfile({
    @Deprecated('No longer supported') bool getFromRooms = true,
    @Deprecated('No longer supported') bool cache = true,
  }) => profile.future;
}

/// Counts the profile saves and keeps the profile they leave.
class _RecordingUpdater implements AccountUpdater {
  pangea.Profile profile = pangea.Profile.emptyProfile;
  int saves = 0;

  @override
  Future<void> updateProfile(
    pangea.Profile Function(pangea.Profile) update,
  ) async {
    saves++;
    profile = update(profile);
  }
}

class _FailingUpdater implements AccountUpdater {
  @override
  Future<void> updateProfile(pangea.Profile Function(pangea.Profile) update) =>
      Future.error(Exception('offline'));
}

/// Someone who leaves onboarding before their learning language is saved
/// restarts it at the profile page, with fresh onboarding state. The page must
/// show the avatar they already saved, and Next must not replace it with a
/// random preset; an account with no avatar still gets one. See
/// `onboarding.instructions.md`.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const avatarEndpoint =
      '/client/v3/profile/%40test%3AfakeServer.notExisting/avatar_url';

  late Client client;

  setUpAll(() async {
    dotenv.testLoad(mergeWith: <String, String>{});
    client = await getTestClient();
  });

  setUp(() {
    FakeMatrixApi.calledEndpoints.remove(avatarEndpoint);
    client.accountData.remove(UserConstants.userProfile);
  });

  tearDownAll(() => client.dispose());

  Future<void> storeProfile({Uri? avatarUrl}) =>
      client.database.storeUserProfile(
        client.userID!,
        CachedProfileInformation.fromProfile(
          ProfileInformation(avatarUrl: avatarUrl, displayname: 'Saved Name'),
          outdated: false,
          updated: DateTime.now(),
        ),
      );

  void storeBio(String about) =>
      client.accountData[UserConstants.userProfile] = BasicEvent(
        type: UserConstants.userProfile,
        content: pangea.Profile(
          userSettings: pangea.UserSettings(about: about),
        ).toJson(),
      );

  ProfileSetupOnboardingStep newStep({AccountUpdater? updater}) =>
      ProfileSetupOnboardingStep(
        client: client,
        state: OnboardingStateController(
          accountUpdater: updater ?? MockAccountUpdater(),
          courseProvider: MockCourseProvider(),
          avatarProvider: MockAvatarProvider(),
          trialInfoProvider: MockTrialInfoProvider(),
        ),
        maxRemainingSteps: 5,
      );

  Future<void> pumpPage(
    WidgetTester tester,
    ProfileSetupOnboardingStep step, {
    Client? pageClient,
  }) async {
    await tester.pumpWidget(
      Provider<MatrixState>.value(
        value: _FakeMatrixState(pageClient ?? client),
        child: MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: Scaffold(
            body: ProfileSetupStepView(
              step: step,
              loading: false,
              error: null,
              hasNextStep: true,
              forward: () {},
            ),
          ),
        ),
      ),
    );
    // Two zero-duration pumps: the first builds before the async localization
    // delegate resolves, the second rebuilds with L10n available and builds
    // the page, which starts loading the saved profile.
    await tester.pump(Duration.zero);
    await tester.pump(Duration.zero);
  }

  testWidgets('a restarted onboarding keeps the saved avatar', (tester) async {
    final saved = Uri.parse('mxc://fakeServer.notExisting/uploaded');
    await tester.runAsync(() => storeProfile(avatarUrl: saved));
    final step = newStep();

    await pumpPage(tester, step);
    // The saved profile is read from the client's database, which answers in
    // real time; its result is then handled on the test's fake clock.
    for (var i = 0; step.state.displayName == null && i < 100; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }

    expect(step.state.displayName, 'Saved Name');
    expect(step.state.avatarInfo?.avatarUrl, saved);

    await tester.runAsync(step.execute);
    expect(FakeMatrixApi.calledEndpoints[avatarEndpoint], isNull);
  });

  testWidgets('leaving before the profile loads raises no error', (
    tester,
  ) async {
    final slow = _SlowProfileClient();

    await pumpPage(tester, newStep(), pageClient: slow);
    expect(find.byType(TextField), findsNWidgets(2));
    await tester.pumpWidget(const SizedBox());

    slow.profile.complete(Profile(userId: slow.userID));
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  // Next can come before the page has loaded the profile and picked an avatar.
  test(
    'Next before the page loads still gives a new account a preset',
    () async {
      await storeProfile();
      final step = newStep();

      await step.execute();

      final preset = MockAvatarProvider().getRandomAvatarUrl();
      final writes = FakeMatrixApi.calledEndpoints[avatarEndpoint];
      expect(writes, hasLength(1));
      expect(jsonDecode(writes!.single as String), {
        'avatar_url': preset.toString(),
      });
      expect(step.state.avatarInfo?.avatarUrl, preset);
    },
  );

  // The bio is asked for on this page (client#9680).
  testWidgets('a restarted onboarding shows the saved bio', (tester) async {
    await tester.runAsync(storeProfile);
    storeBio('I love hiking');
    final step = newStep();

    await pumpPage(tester, step);

    expect(find.text('I love hiking'), findsOneWidget);
    await tester.enterText(find.text('I love hiking'), 'I love cooking');
    expect(step.state.about, 'I love cooking');
  });

  testWidgets('a tap on the bio field without typing saves nothing', (
    tester,
  ) async {
    await tester.runAsync(storeProfile);
    storeBio('I love hiking');
    final updater = _RecordingUpdater();
    final step = newStep(updater: updater);

    await pumpPage(tester, step);
    await tester.tap(find.text('I love hiking'));
    await tester.pump();
    // Changed elsewhere, say on another device, before Next.
    storeBio('I love cooking');
    await tester.runAsync(step.execute);

    expect(step.state.about, isNull);
    expect(updater.saves, 0);
  });

  testWidgets('the texts under the photo button are read after it', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await tester.runAsync(storeProfile);

    await pumpPage(tester, newStep());

    // Each is its own node, not folded into the group's label.
    expect(find.bySemanticsLabel('Change your avatar'), findsOneWidget);
    expect(find.bySemanticsLabel('or pick an avatar'), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('^Pick a photo you')), findsOneWidget);
    semantics.dispose();
  });

  test('Next saves a new bio', () async {
    await storeProfile();
    final updater = _RecordingUpdater();
    final step = newStep(updater: updater)..setAbout('Football and films');

    await step.execute();

    expect(updater.saves, 1);
    expect(updater.profile.userSettings.about, 'Football and films');
  });

  test('Next leaves an unchanged or untouched bio alone', () async {
    await storeProfile();
    storeBio('Football and films');
    final updater = _RecordingUpdater();
    final unchanged = newStep(updater: updater)..setAbout('Football and films');
    await unchanged.execute();

    await newStep(updater: updater).execute();

    expect(updater.saves, 0);
  });

  test('clearing a saved bio removes it', () async {
    await storeProfile();
    storeBio('Football and films');
    final updater = _RecordingUpdater();
    final step = newStep(updater: updater)..setAbout('');

    await step.execute();

    expect(updater.saves, 1);
    expect(updater.profile.userSettings.about, '');
  });

  test('a failed bio save does not stop the person', () async {
    await storeProfile();
    final step = newStep(updater: _FailingUpdater())..setAbout('Cooking');

    expect(await step.execute(), isNotNull);
  });
}
