import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart' hide Profile;

import 'package:fluffychat/features/user/user_constants.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';
import 'package:fluffychat/routes/onboarding/onboarding_client_extension.dart';
import '../get_test_client.dart';

const _user = '%40test%3AfakeServer.notExisting';
const _progressRoute =
    '/client/v3/user/$_user/account_data/${PangeaEventTypes.onboardingProgress}';
const _profileRoute =
    '/client/v3/user/$_user/account_data/${UserConstants.userProfile}';

const _notFound = {'errcode': 'M_NOT_FOUND', 'error': 'not found'};
const _unavailable = {'errcode': 'M_UNKNOWN', 'error': 'unavailable'};

const _profileWithL2 = {
  UserConstants.userSettings: {
    'target_language': 'es',
    'source_language': 'en',
  },
};

/// #10068 — a local copy without the onboarding marks, or without the saved
/// L2, wrote a started mark over an account past onboarding, so every later
/// start sent it back there. A mark reads what the copy lacks from the server
/// first, and is refused when the server cannot be read.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Client client;

  /// The progress records sent to the server, oldest first.
  late List<Map<String, Object?>> marks;

  Future<void> start({
    required Map<String, Object?> progress,
    required Map<String, Object?> profile,
  }) async {
    marks = [];
    final api = FakeMatrixApi();
    api.api['GET']![_progressRoute] = (_) => progress;
    api.api['GET']![_profileRoute] = (_) => profile;
    api.api['PUT']![_progressRoute] = (body) {
      marks.add(jsonDecode(body as String) as Map<String, Object?>);
      return {};
    };
    client = await getTestClient(httpClient: api);
    addTearDown(client.dispose);
    client.accountData.remove(PangeaEventTypes.onboardingProgress);
    client.accountData.remove(UserConstants.userProfile);
  }

  test('an account that finished onboarding is not marked started', () async {
    await start(
      progress: {'started': true, 'finished': true},
      profile: _profileWithL2,
    );

    await client.markOnboardingStarted();

    expect(marks, isEmpty);
    expect(client.onboardingUnfinished, isFalse);
  });

  test('an account with an L2 and no marks is not marked started', () async {
    await start(progress: _notFound, profile: _profileWithL2);

    await client.markOnboardingStarted();

    expect(marks, isEmpty);
    expect(client.onboardingUnfinished, isFalse);
  });

  test('a new account with neither is marked started, as before', () async {
    await start(progress: _notFound, profile: _notFound);

    await client.markOnboardingStarted();

    expect(marks, [
      {'started': true},
    ]);
  });

  test('a later mark keeps the marks the server has', () async {
    await start(
      progress: {'started': true, 'profile_saved': true},
      profile: _notFound,
    );

    await client.markOnboardingLevelSaved();
    await client.markOnboardingFinished();

    expect(marks, [
      {'started': true, 'profile_saved': true, 'level_saved': true},
      {'started': true, 'profile_saved': true, 'finished': true},
    ]);
  });

  test('a mark is refused while the server cannot be read', () async {
    await start(progress: _unavailable, profile: _unavailable);

    await expectLater(client.markOnboardingStarted(), throwsA(anything));
    await expectLater(client.markOnboardingProfileSaved(), throwsA(anything));
    await expectLater(client.markOnboardingFinished(), throwsA(anything));

    expect(marks, isEmpty);
  });
}
