import 'dart:async';

import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/pangea/common/utils/play_click_sound.dart';
import 'audio_players_stub.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const codec = StandardMethodCodec();

  test('a click that fails is reported after its player is disposed', () async {
    SharedPreferences.setMockInitialValues({});
    await AppSettings.init(loadWebConfigFile: false);

    var failed = false;
    TestDefaultBinaryMessengerBinding
        .instance
        .defaultBinaryMessenger
        .allMessagesHandler = (channel, handler, message) async {
      if (channel == 'xyz.luan/audioplayers' &&
          codec.decodeMethodCall(message).method == 'stop' &&
          !failed) {
        failed = true;
        return codec.encodeErrorEnvelope(code: 'AudioError');
      }
      return codec.encodeSuccessEnvelope(null);
    };
    addTearDown(AudioPlayersStub.uninstall);

    final uncaught = <Object>[];
    await runZonedGuarded(() async {
      final player = ClickPlayer();
      // Not awaited, as a pressed button doesn't.
      unawaited(player.play());
      await player.dispose();
    }, (e, _) => uncaught.add(e));
    await pumpEventQueue();

    expect(uncaught, [isA<PlatformException>()]);
  });
}
