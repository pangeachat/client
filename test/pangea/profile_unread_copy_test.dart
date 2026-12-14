// ignore_for_file: depend_on_referenced_packages

import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_storage/get_storage.dart';
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:fluffychat/features/instructions/instructions_enum.dart';
import 'package:fluffychat/features/languages/p_language_store.dart';
import 'package:fluffychat/features/user/user_constants.dart';
import 'package:fluffychat/features/user/user_controller.dart';
import 'package:fluffychat/pangea/common/constants/model_keys.dart';
import 'package:fluffychat/pangea/common/controllers/pangea_controller.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';
import 'package:fluffychat/widgets/matrix.dart';

/// #10068 — a browser tab whose local copy had lost the account's `profile`
/// saved a blank one over it, and the account went back to onboarding.
class _FakeMatrixState extends MatrixState {
  _FakeMatrixState(this._client);

  final Client _client;

  @override
  Client get client => _client;
}

const _accountDataRoute =
    '/client/v3/user/%40test%3AfakeServer.notExisting/account_data/'
    '${UserConstants.userProfile}';

const _progressRoute =
    '/client/v3/user/%40test%3AfakeServer.notExisting/account_data/'
    '${PangeaEventTypes.onboardingProgress}';

const _notFound = {'errcode': 'M_NOT_FOUND', 'error': 'not found'};

const _serverProfile = {
  UserConstants.userSettings: {
    ModelKey.sourceLanguage: 'en',
    ModelKey.targetLanguage: 'es',
    UserConstants.userCreatedAt: '2026-01-02T00:00:00.000',
  },
  UserConstants.instructionsSettings: <String, Object?>{},
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  late Client client;
  late UserController user;

  /// What the server answers to a read of the profile.
  late Map<String, Object?> Function() serverRead;

  /// What the server has been sent, oldest first.
  late List<Map<String, Object?>> saves;

  /// How many times the onboarding marks were asked for.
  late int progressReads;

  setUpAll(() async {
    final tempDir = await Directory.systemTemp.createTemp('profile_unread');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (methodCall) async => tempDir.path,
        );
    await GetStorage.init('env_override');
    dotenv.testLoad(mergeWith: {'BOT_NAME': 'pangeabot'});
    SharedPreferences.setMockInitialValues({
      PrefKey.lastFetched: DateTime.now().toIso8601String(),
      PrefKey.languagesKey: jsonEncode({
        PrefKey.languagesKey: [
          for (final code in ['en', 'es'])
            {
              'language_code': code,
              'language_name': code,
              'l2_support': 'full',
            },
        ],
      }),
    });
    await PLanguageStore.initialize();
  });

  /// Starts the controller on a local copy with no `profile`.
  Future<void> start(
    Map<String, Object?> Function() read, {
    Map<String, Object?> progress = _notFound,
  }) async {
    saves = [];
    serverRead = read;
    final api = FakeMatrixApi();
    api.api['GET']!['/.well-known/matrix/client'] = (_) => {};
    api.api['GET']![_accountDataRoute] = (_) => serverRead();
    progressReads = 0;
    api.api['GET']![_progressRoute] = (_) {
      progressReads++;
      return progress;
    };
    api.api['PUT']![_accountDataRoute] = (body) {
      saves.add(jsonDecode(body as String) as Map<String, Object?>);
      return {};
    };

    client = Client(
      'unread profile',
      httpClient: api,
      database: await MatrixSdkDatabase.init(
        'test',
        database: await databaseFactoryFfi.openDatabase(
          ':memory:',
          options: OpenDatabaseOptions(singleInstance: false),
        ),
        sqfliteFactory: databaseFactoryFfi,
      ),
    );
    await client.checkHomeserver(Uri.parse('https://fakeserver.notexisting'));
    await client.login(
      LoginType.mLoginToken,
      identifier: AuthenticationUserIdentifier(user: 'test'),
      password: '1234',
    );
    client.backgroundSync = false;
    await client.abortSync();
    addTearDown(client.dispose);

    client.accountData.remove(UserConstants.userProfile);
    client.accountData.remove(PangeaEventTypes.onboardingProgress);
    final controller = PangeaController(matrixState: _FakeMatrixState(client));
    MatrixState.pangeaController = controller;
    user = controller.userController;
    await user.initialize();
  }

  /// The setup page's save of a creation date, the save that ran in #10068.
  Future<void> addCreatedAt() => user.updateProfile(
    (profile) => profile.copyWith(
      userSettings: profile.userSettings.copyWith(
        createdAt: profile.userSettings.createdAt ?? DateTime(2026, 12, 14),
      ),
    ),
  );

  Map<String, Object?> settingsOf(Map<String, Object?> save) =>
      save[UserConstants.userSettings] as Map<String, Object?>;

  group('a local copy without the profile', () {
    test('takes the server\'s profile and is not sent to onboarding', () async {
      await start(() => _serverProfile);

      expect(user.profile.userSettings.targetLanguage, 'es');
      expect(await user.finishedOnboarding, isTrue);
      expect(saves, isEmpty);
    });

    test('marks the server has none of are asked for once', () async {
      await start(() => _serverProfile);

      expect(await user.finishedOnboarding, isTrue);
      expect(await user.finishedOnboarding, isTrue);
      expect(progressReads, 1);
    });

    test('an unfinished run on the server is resumed', () async {
      await start(() => _serverProfile, progress: {'started': true});

      expect(await user.finishedOnboarding, isFalse);
    });

    test('a save keeps the server\'s languages', () async {
      await start(() => _serverProfile);

      await user.updateProfile((profile) {
        profile.instructionSettings.setStatus(
          InstructionsEnum.worldMapTutorial,
          true,
        );
        return profile;
      });

      expect(saves, hasLength(1));
      expect(settingsOf(saves.single)[ModelKey.targetLanguage], 'es');
      expect(settingsOf(saves.single)[ModelKey.sourceLanguage], 'en');
    });

    test('the setup page\'s creation date keeps the saved one', () async {
      await start(() => _serverProfile);

      await addCreatedAt();

      expect(saves, isEmpty);
      expect(user.createdAt, DateTime.parse('2026-01-02T00:00:00.000'));
    });

    test('a read that lands after logout marks nothing read', () async {
      await start(() => {'errcode': 'M_UNKNOWN', 'error': 'unavailable'});

      // Logs out while the server answers, as a logout mid-request does.
      serverRead = () {
        user.clear();
        return _serverProfile;
      };
      await expectLater(addCreatedAt(), throwsA(isA<StateError>()));

      expect(saves, isEmpty);
    });

    test('a new account the server has no profile for starts blank, and '
        'saves as before', () async {
      await start(() => {'errcode': 'M_NOT_FOUND', 'error': 'not found'});

      expect(user.profile.userSettings.targetLanguage, isNull);
      expect(await user.finishedOnboarding, isFalse);

      await addCreatedAt();
      expect(saves, hasLength(1));
      expect(settingsOf(saves.single)[ModelKey.targetLanguage], isNull);
      expect(settingsOf(saves.single)[UserConstants.userCreatedAt], isNotNull);
    });

    test('a save is refused while the server cannot be read, and goes '
        'through on the server\'s profile once it can', () async {
      await start(() => {'errcode': 'M_UNKNOWN', 'error': 'unavailable'});

      await expectLater(addCreatedAt(), throwsA(isA<MatrixException>()));
      expect(saves, isEmpty);

      serverRead = () => _serverProfile;
      expect(await user.finishedOnboarding, isTrue);
      await user.updateProfile((profile) {
        profile.instructionSettings.setStatus(
          InstructionsEnum.worldMapTutorial,
          true,
        );
        return profile;
      });
      expect(saves, hasLength(1));
      expect(settingsOf(saves.single)[ModelKey.targetLanguage], 'es');
    });
  });
}
