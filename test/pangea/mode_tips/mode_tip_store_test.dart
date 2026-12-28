import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fluffychat/features/mode_tips/mode_tip_enum.dart';
import 'package:fluffychat/features/mode_tips/mode_tip_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    ModeTipStore.resetForTesting();
  });

  Future<void> reload() async {
    ModeTipStore.resetForTesting();
    await ModeTipStore.ready;
  }

  test('a shown tip and its time survive a restart', () async {
    await ModeTipStore.ready;
    final at = DateTime(2026, 12, 21, 9);
    await ModeTipStore.markShown('!a:test', ModeTip.wordEmoji, at);

    await reload();
    expect(ModeTipStore.shownIn('!a:test'), ModeTip.wordEmoji);
    expect(ModeTipStore.shownIn('!b:test'), isNull);
    expect(ModeTipStore.lastShownAt, at);
  });

  test('a closed tip survives a restart', () async {
    await ModeTipStore.ready;
    await ModeTipStore.dismiss('!a:test');

    await reload();
    expect(ModeTipStore.isDismissedIn('!a:test'), isTrue);
    expect(ModeTipStore.isDismissedIn('!b:test'), isFalse);
  });

  test('an unreadable record is cleared instead of blocking tips', () async {
    SharedPreferences.setMockInitialValues({
      'mode_tip_shown_by_room': 'not json',
    });
    await reload();
    expect(ModeTipStore.shownIn('!a:test'), isNull);

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('mode_tip_shown_by_room'), isNull);
  });

  test('the oldest sessions are forgotten first', () async {
    await ModeTipStore.ready;
    final at = DateTime(2026, 12, 21);
    for (var i = 0; i <= 100; i++) {
      await ModeTipStore.markShown('!$i:test', ModeTip.voiceMessage, at);
    }

    await reload();
    expect(ModeTipStore.shownIn('!0:test'), isNull);
    expect(ModeTipStore.shownIn('!1:test'), ModeTip.voiceMessage);
    expect(ModeTipStore.shownIn('!100:test'), ModeTip.voiceMessage);
  });
}
