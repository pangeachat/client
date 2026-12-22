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
import 'package:fluffychat/widgets/matrix.dart';

/// #9872 — a tutorial the learner skipped came straight back, because a sync
/// still carrying the profile from before the skip replaced the one in memory.
class _FakeMatrixState extends MatrixState {
  _FakeMatrixState(this._client);

  final Client _client;

  @override
  Client get client => _client;
}

const _accountDataRoute =
    '/client/v3/user/%40test%3AfakeServer.notExisting/account_data/'
    '${UserConstants.userProfile}';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  late Client client;
  late UserController user;
  late bool refuseSaves;

  /// What the server has been sent, oldest first.
  late List<Map<String, Object?>> saves;

  setUpAll(() async {
    final tempDir = await Directory.systemTemp.createTemp('profile_sync');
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

  /// Delivers a sync, with [profile] as its profile event when it has one.
  Future<void> sync({Map<String, Object?>? profile}) async {
    final event = BasicEvent(
      type: profile == null ? 'm.unrelated' : UserConstants.userProfile,
      content: profile ?? {},
    );
    client.accountData[event.type] = event;
    client.onSync.add(SyncUpdate(nextBatch: 'next', accountData: [event]));
    await pumpEventQueue();
  }

  Future<void> markSeen(InstructionsEnum instruction) =>
      user.updateProfile((profile) {
        profile.instructionSettings.setStatus(instruction, true);
        return profile;
      });

  bool isSeen(InstructionsEnum instruction) =>
      user.profile.instructionSettings.getStatus(instruction);

  setUp(() async {
    saves = [];
    refuseSaves = false;
    final api = FakeMatrixApi();
    api.api['GET']!['/.well-known/matrix/client'] = (_) => {};
    api.api['PUT']![_accountDataRoute] = (body) {
      if (refuseSaves) return {'errcode': 'M_FORBIDDEN', 'error': 'refused'};
      saves.add(jsonDecode(body as String) as Map<String, Object?>);
      return {};
    };

    client = Client(
      'stale sync',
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

    client.accountData[UserConstants.userProfile] = BasicEvent(
      type: UserConstants.userProfile,
      content: {
        UserConstants.userSettings: {
          ModelKey.sourceLanguage: 'en',
          ModelKey.targetLanguage: 'es',
        },
        UserConstants.instructionsSettings: <String, Object?>{},
      },
    );
    final controller = PangeaController(matrixState: _FakeMatrixState(client));
    MatrixState.pangeaController = controller;
    user = controller.userController;
    await user.initialize();
  });

  test('a sync carrying an earlier save does not undo a later one', () async {
    await markSeen(InstructionsEnum.welcomeTutorial);
    await markSeen(InstructionsEnum.worldMapTutorial);

    await sync(profile: saves.first);
    expect(isSeen(InstructionsEnum.worldMapTutorial), isTrue);

    await sync(profile: saves.last);
    expect(isSeen(InstructionsEnum.worldMapTutorial), isTrue);
  });

  test('an unrelated sync does not undo a save still on its way', () async {
    await markSeen(InstructionsEnum.worldMapTutorial);

    await sync();

    expect(isSeen(InstructionsEnum.worldMapTutorial), isTrue);
  });

  test('a change from another device still arrives, before and after the '
      'save comes back', () async {
    Map<String, Object?> fromOtherDevice(String l2) => {
      UserConstants.userSettings: {
        ModelKey.sourceLanguage: 'es',
        ModelKey.targetLanguage: l2,
      },
      UserConstants.instructionsSettings: <String, Object?>{},
    };

    await markSeen(InstructionsEnum.worldMapTutorial);
    await sync(profile: fromOtherDevice('en'));
    expect(user.profile.userSettings.targetLanguage, 'en');

    await sync(profile: saves.last);
    expect(user.profile.userSettings.targetLanguage, 'es');

    await sync(profile: fromOtherDevice('en'));
    expect(user.profile.userSettings.targetLanguage, 'en');
  });

  test('a change skipped for a save that then fails is taken', () async {
    await markSeen(InstructionsEnum.welcomeTutorial);
    await user.updateProfile(
      (profile) => profile.copyWith(
        userSettings: profile.userSettings.copyWith(
          sourceLanguage: 'es',
          targetLanguage: 'en',
        ),
      ),
    );
    final languageSave = saves.last;

    refuseSaves = true;
    final failing = expectLater(
      markSeen(InstructionsEnum.worldMapTutorial),
      throwsA(anything),
    );
    client.accountData[UserConstants.userProfile] = BasicEvent(
      type: UserConstants.userProfile,
      content: languageSave,
    );
    client.onSync.add(
      SyncUpdate(
        nextBatch: 'next',
        accountData: [client.accountData[UserConstants.userProfile]!],
      ),
    );
    await failing;
    await pumpEventQueue();

    expect(user.profile.userSettings.targetLanguage, 'en');
  });

  test('a change from another device is taken even when it repeats an earlier '
      'save that never came back', () async {
    await markSeen(InstructionsEnum.welcomeTutorial);
    await markSeen(InstructionsEnum.worldMapTutorial);
    final earlier = saves.first;

    await sync(
      profile: {
        UserConstants.userSettings: {
          ModelKey.sourceLanguage: 'es',
          ModelKey.targetLanguage: 'en',
        },
        UserConstants.instructionsSettings: <String, Object?>{},
      },
    );
    await sync(profile: earlier);

    expect(user.profile.userSettings.targetLanguage, 'es');
  });

  // #10252: a profile written elsewhere, with no tutorial settings, then a
  // profile save, then tutorial saves in the same session.
  test('a profile without tutorial settings saves tutorial progress after a '
      'profile save', () async {
    await sync(
      profile: {
        UserConstants.userSettings: {
          ModelKey.sourceLanguage: 'en',
          ModelKey.targetLanguage: 'es',
        },
      },
    );
    await user.updateProfile(
      (profile) => profile.copyWith(
        userSettings: profile.userSettings.copyWith(
          sourceLanguage: 'es',
          targetLanguage: 'en',
        ),
      ),
    );

    await user.updateProfile((profile) {
      profile.instructionSettings.setStepProgress(
        InstructionsEnum.welcomeTutorial,
        1,
      );
      return profile;
    });
    await markSeen(InstructionsEnum.worldMapTutorial);

    final saved = saves.last[UserConstants.instructionsSettings] as Map;
    expect(saved[InstructionsEnum.worldMapTutorial.toString()], isTrue);
    expect(saved['tutorialStepProgress'], {
      InstructionsEnum.welcomeTutorial.toString(): 1,
    });
  });

  test('a refused save is not waited for', () async {
    refuseSaves = true;
    await expectLater(
      markSeen(InstructionsEnum.worldMapTutorial),
      throwsA(anything),
    );

    await sync();

    expect(isSeen(InstructionsEnum.worldMapTutorial), isFalse);
  });

  // CLIENT-BDS: a synced profile left the target language unresolved, and the
  // report could not say how. It now carries each raw code (or that it was
  // missing or empty), whether the language list knows it, and whether this
  // device wrote the profile.
  group('what a lost language reports', () {
    Map<String, Object?> profileWith(Map<String, Object?> settings) => {
      UserConstants.userSettings: settings,
    };

    test('a target language that is missing', () {
      expect(
        UserController.syncedLanguageEvidence(
          profileWith({ModelKey.sourceLanguage: 'en'}),
          fromPendingSave: false,
        ),
        {
          'hasUserSettings': true,
          'syncedTargetCode': 'absent',
          'syncedSourceCode': 'en',
          'syncedTargetResolves': false,
          'syncedSourceResolves': true,
          'fromPendingSave': false,
        },
      );
    });

    test('a target language that is empty', () {
      final evidence = UserController.syncedLanguageEvidence(
        profileWith({
          ModelKey.sourceLanguage: 'en',
          ModelKey.targetLanguage: '',
        }),
        fromPendingSave: true,
      );
      expect(evidence['syncedTargetCode'], 'empty');
      expect(evidence['syncedTargetResolves'], false);
      expect(evidence['fromPendingSave'], true);
    });

    test('a code the language list does not know', () {
      final evidence = UserController.syncedLanguageEvidence(
        profileWith({
          ModelKey.sourceLanguage: 'en',
          ModelKey.targetLanguage: 'es-ES',
        }),
        fromPendingSave: false,
      );
      expect(evidence['syncedTargetCode'], 'es-ES');
      expect(evidence['syncedTargetResolves'], false);
    });

    test('a profile with no settings', () {
      final evidence = UserController.syncedLanguageEvidence(
        null,
        fromPendingSave: false,
      );
      expect(evidence['hasUserSettings'], false);
      expect(evidence['syncedTargetCode'], 'absent');
    });
  });
}
