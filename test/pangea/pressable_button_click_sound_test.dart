import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/pangea/common/widgets/pressable_button.dart';
import 'audio_players_stub.dart';

/// #9970: a button that left the screen when pressed disposed its player while
/// the click was still loading, so the learner heard nothing and audioplayers
/// threw "Bad state: No element".
void main() {
  const codec = StandardMethodCodec();

  /// What the button asked the platform to do, in order.
  late List<String> calls;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await AppSettings.init(loadWebConfigFile: false);
    AudioCache.instance = _FakeAudioCache();
    calls = [];

    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.allMessagesHandler = (channel, handler, message) async {
      if (!channel.startsWith('xyz.luan/audioplayers')) {
        return handler?.call(message);
      }
      if (channel == 'xyz.luan/audioplayers') {
        final call = codec.decodeMethodCall(message);
        // The player polls its position on every frame while it plays.
        if (call.method != 'getCurrentPosition') calls.add(call.method);
        if (call.method == 'setSourceUrl') {
          final playerId = (call.arguments as Map)['playerId'];
          Future.delayed(
            const Duration(milliseconds: 100),
            () => messenger.handlePlatformMessage(
              'xyz.luan/audioplayers/events/$playerId',
              codec.encodeSuccessEnvelope({
                'event': 'audio.onPrepared',
                'value': true,
              }),
              null,
            ),
          );
        }
      }
      return codec.encodeSuccessEnvelope(null);
    };
  });

  tearDown(AudioPlayersStub.uninstall);

  testWidgets('a button that leaves the screen lets its click be heard', (
    tester,
  ) async {
    await tester.pumpWidget(const MaterialApp(home: _ButtonThatLeaves()));
    await tester.tap(find.byType(PressableButton));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 101));
    await tester.pump();
    expect(find.byType(PressableButton), findsNothing);

    await tester.pump(const Duration(milliseconds: 100));
    expect(calls.last, 'resume');

    // The click is audible for 0.9 seconds.
    await tester.pump(const Duration(milliseconds: 890));
    expect(calls.last, 'resume');

    await tester.pump(const Duration(seconds: 1));
    expect(calls.last, 'release');
  });
}

class _ButtonThatLeaves extends StatefulWidget {
  const _ButtonThatLeaves();

  @override
  State<_ButtonThatLeaves> createState() => _ButtonThatLeavesState();
}

class _ButtonThatLeavesState extends State<_ButtonThatLeaves> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) => _pressed
      ? const SizedBox()
      : Center(
          child: PressableButton(
            borderRadius: BorderRadius.circular(20),
            color: Colors.purple,
            playSound: true,
            onPressed: () => setState(() => _pressed = true),
            builder: (_, _, _) => const SizedBox(width: 40, height: 40),
          ),
        );
}

class _FakeAudioCache extends AudioCache {
  @override
  Future<String> loadPath(String fileName) async => fileName;
}
