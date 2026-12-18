import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/pangea/common/utils/unlocked_web_audio/unlocked_web_audio.dart';

// The web side (web/index.html) can only be exercised in a browser; it was
// checked in iPhone Safari for #9994. Off the web the native players start
// sound without a tap, so every caller must keep its own player path.
void main() {
  test('unlocked web audio is unavailable off the web', () {
    expect(UnlockedWebAudio.isAvailable, isFalse);
  });

  test('playing off the web is refused rather than silently skipped', () {
    expect(
      () => UnlockedWebAudio.play(UnlockedAudioChannel.tts, 'data:,'),
      throwsUnsupportedError,
    );
  });

  test('stopping off the web is a no-op', () {
    UnlockedWebAudio.stop(UnlockedAudioChannel.effects);
  });
}
