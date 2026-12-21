import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fluffychat/features/mode_tips/mode_tip_rules.dart';
import 'package:fluffychat/features/mode_tips/mode_tip_signals.dart';
import 'package:fluffychat/features/mode_tips/mode_tip_store.dart';
import 'package:fluffychat/features/mode_tips/mode_tip_usage.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/chat/mode_tip_banner.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const voiceTip = 'Try sending a voice message: spoken words earn extra XP.';
  const emojiTip = 'Tap a word and give it an emoji to earn extra XP.';

  ModeTipSignals signals({
    String roomId = '!session:test',
    int typedMessages = ModeTipRules.typedMessagesBeforeTip,
    int voiceMessages = 0,
  }) => ModeTipSignals(
    roomId: roomId,
    language: 'es',
    typedMessages: typedMessages,
    voiceMessages: voiceMessages,
    hasPro: true,
    isLearnerL2: true,
  );

  late TextEditingController composer;

  Future<void> pumpBanner(
    WidgetTester tester, {
    required ModeTipSignals? signals,
    bool isRecording = false,
    Future<ModeTipUsage> Function(ModeTipSignals signals)? readUsage,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: Scaffold(
          body: ModeTipBanner(
            signals: signals,
            composer: composer,
            isRecording: isRecording,
            readUsage:
                readUsage ??
                (_) async =>
                    const ModeTipUsage(voiceMessagesSent: 0, wordsWithEmoji: 0),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    ModeTipStore.resetForTesting();
    composer = TextEditingController();
  });

  tearDown(() => composer.dispose());

  testWidgets('shows the voice tip once enough messages are typed', (
    tester,
  ) async {
    await pumpBanner(
      tester,
      signals: signals(typedMessages: ModeTipRules.typedMessagesBeforeTip - 1),
    );
    expect(find.text(voiceTip), findsNothing);

    await pumpBanner(tester, signals: signals());
    expect(find.text(voiceTip), findsOneWidget);
  });

  testWidgets('shows the emoji tip once this session has a voice message', (
    tester,
  ) async {
    await pumpBanner(tester, signals: signals(voiceMessages: 1));
    expect(find.text(emojiTip), findsOneWidget);
  });

  testWidgets('shows nothing outside an activity being played', (tester) async {
    await pumpBanner(tester, signals: null);
    expect(find.text(voiceTip), findsNothing);
    expect(find.text(emojiTip), findsNothing);
  });

  testWidgets('stands aside while the learner writes', (tester) async {
    await pumpBanner(tester, signals: signals());
    composer.text = 'Hola';
    await tester.pumpAndSettle();
    expect(find.text(voiceTip), findsNothing);

    composer.clear();
    await tester.pumpAndSettle();
    expect(find.text(voiceTip), findsOneWidget);
  });

  testWidgets('stands aside while the learner records', (tester) async {
    await pumpBanner(tester, signals: signals(), isRecording: true);
    expect(find.text(voiceTip), findsNothing);
  });

  testWidgets('a closed tip stays closed in its session', (tester) async {
    await pumpBanner(tester, signals: signals());
    await tester.tap(find.byIcon(Icons.close_outlined));
    await tester.pumpAndSettle();
    expect(find.text(voiceTip), findsNothing);

    await pumpBanner(tester, signals: signals(typedMessages: 5));
    expect(find.text(voiceTip), findsNothing);
  });

  testWidgets('a tip whose mode was used stays away in its session', (
    tester,
  ) async {
    await pumpBanner(tester, signals: signals());
    expect(find.text(voiceTip), findsOneWidget);

    // The learner sends a voice message: the tip goes.
    await pumpBanner(tester, signals: signals(voiceMessages: 1));
    expect(find.text(voiceTip), findsNothing);
    expect(find.text(emojiTip), findsNothing);

    // The chat is reopened and that message is no longer loaded.
    await pumpBanner(tester, signals: signals(typedMessages: 4));
    expect(find.text(voiceTip), findsNothing);
  });

  testWidgets('another session waits out the cooldown', (tester) async {
    await pumpBanner(tester, signals: signals());
    expect(find.text(voiceTip), findsOneWidget);

    await pumpBanner(tester, signals: signals(roomId: '!other:test'));
    expect(find.text(voiceTip), findsNothing);
  });

  testWidgets('shows nothing when the usage cannot be read', (tester) async {
    await pumpBanner(
      tester,
      signals: signals(),
      readUsage: (_) async => throw StateError('analytics not ready'),
    );
    expect(find.text(voiceTip), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
