import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_storage/get_storage.dart';
import 'package:matrix/matrix.dart' show Client, LoginState;
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fluffychat/features/languages/language_constants.dart';
import 'package:fluffychat/features/languages/language_model.dart';
import 'package:fluffychat/features/languages/locale_provider.dart';
import 'package:fluffychat/features/languages/p_language_store.dart';
import 'package:fluffychat/features/user/user_controller.dart';
import 'package:fluffychat/pangea/common/controllers/pangea_controller.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'fake_pangea_controller.dart';
import 'get_test_client.dart';

LanguageModel _lang(String code) =>
    LanguageModel(langCode: code, displayName: code);

/// A change of each language a learner can change, by name.
final Map<String, LanguageUpdate> languageSwitches = {
  'target': LanguageUpdate(
    prevBaseLang: _lang('en'),
    baseLang: _lang('en'),
    prevTargetLang: _lang('es'),
    targetLang: _lang('fr'),
  ),
  'base': LanguageUpdate(
    prevBaseLang: _lang('en'),
    baseLang: _lang('de'),
    prevTargetLang: _lang('es'),
    targetLang: _lang('es'),
  ),
};

/// Runs the real [PangeaController]'s language-change and logout handling over
/// the real device storage, to test which boxes each one erases. Use inside
/// [WidgetTester.runAsync]: the storage reads and writes real files.
class StorageClearingHarness {
  // A box both a language change and a logout erase, to tell when the
  // clearing has run.
  static const _erasedBox = 'lemma_storage';

  late final Client _client;
  late PangeaController _controller;

  Future<void> setUpAll() async {
    dotenv.testLoad(
      mergeWith: {'SYNAPSE_URL': 'https://fakeserver.notexisting'},
    );
    // A saved language list, so the controller fetches none.
    SharedPreferences.setMockInitialValues({
      PrefKey.languagesKey: jsonEncode({
        PrefKey.languagesKey: LanguageConstants.languageList,
      }),
      PrefKey.lastFetched: DateTime.now().toIso8601String(),
    });
    final tempDir = await Directory.systemTemp.createTemp('storage_clearing');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (_) async => tempDir.path,
        );
    await GetStorage.init('env_override');
    await GetStorage.init(_erasedBox);
    _client = await getTestClient();
  }

  Future<void> tearDownAll() => _client.dispose();

  Future<void> start() async {
    _controller = PangeaController(
      matrixState: FakePangeaController(client: _client).matrixState,
    );
    MatrixState.pangeaController = _controller;
    await GetStorage(_erasedBox).write('marker', true);
  }

  Future<void> switchLanguage(LanguageUpdate update) async {
    _controller.userController.languageStream.add(update);
    await _untilCleared();
  }

  /// What logout needs above it in the widget tree.
  Future<BuildContext> pumpLogoutContext(WidgetTester tester) async {
    late BuildContext context;
    await tester.pumpWidget(
      ChangeNotifierProvider(
        create: (_) => LocaleProvider(),
        child: Builder(
          builder: (c) {
            context = c;
            return const SizedBox();
          },
        ),
      ),
    );
    return context;
  }

  Future<void> logOut(BuildContext context) async {
    await _controller.handleLoginStateChange(
      LoginState.loggedOut,
      null,
      context,
    );
    await _untilCleared();
  }

  Future<void> _untilCleared() async {
    for (var i = 0; i < 100; i++) {
      if (GetStorage(_erasedBox).read('marker') == null) break;
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(GetStorage(_erasedBox).read('marker'), isNull);
    // The boxes are erased together; let the last of them finish.
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }
}
