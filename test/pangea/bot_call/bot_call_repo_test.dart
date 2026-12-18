import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/features/bot_call/bot_call_repo.dart';
import 'package:fluffychat/routes/settings/settings_learning/language_level_type_enum.dart';

/// The bot call's request body: the bot speaks to the learner's level, sent
/// as writing assistance sends it, and left out when it is not known.
void main() {
  test('carries the learner\'s level when known, and none when not', () {
    final known = BotCallRepo.body(
      sessionRoomId: '!s:x',
      offerSdp: 'v=0',
      cefr: LanguageLevelTypeEnum.b1,
    );
    expect(known['user_cefr'], 'B1');
    expect(
      BotCallRepo.body(
        sessionRoomId: '!s:x',
        offerSdp: 'v=0',
        cefr: LanguageLevelTypeEnum.preA1,
      )['user_cefr'],
      'PREA1',
    );

    final unknown = BotCallRepo.body(sessionRoomId: '!s:x', offerSdp: 'v=0');
    expect(unknown.containsKey('user_cefr'), isFalse);
    expect(unknown, {
      'session_room_id': '!s:x',
      'offer': {'kind': 'webrtc_sdp', 'sdp': 'v=0'},
    });
  });
}
