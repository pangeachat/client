import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/analytics/construct_identifier.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/pangea/common/utils/named_timeout.dart';
import 'package:fluffychat/pangea/lemmas/user_set_lemma_info.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';

extension UserLemmaInfoExtension on Room {
  UserSetLemmaInfo getUserSetLemmaInfo(ConstructIdentifier cId) {
    // Choices saved before June 2026 are under the plain key (#6962).
    final state =
        getState(PangeaEventTypes.userSetLemmaInfo, cId.escapedString) ??
        getState(PangeaEventTypes.userSetLemmaInfo, cId.string);

    if (state == null) return UserSetLemmaInfo();
    try {
      return UserSetLemmaInfo.fromJson(state.content);
    } catch (e, s) {
      ErrorHandler.logError(
        e: e,
        s: s,
        data: {
          "roomID": id,
          "stateContent": state.content,
          "stateKey": state.stateKey,
        },
      );
      return UserSetLemmaInfo();
    }
  }

  /// How many words the learner has given an emoji in this analytics room. A
  /// word saved under both its old plain key and its escaped key counts twice.
  int get wordsWithUserSetEmoji {
    final states = this.states[PangeaEventTypes.userSetLemmaInfo]?.values;
    if (states == null) return 0;
    return states.where((state) {
      final emojis = state.content['emojis'];
      return emojis is List && emojis.isNotEmpty;
    }).length;
  }

  /// Saves [info] for [cId] and returns once it has synced back. Throws when
  /// the server refuses it, or when either takes too long.
  Future<void> setUserSetLemmaInfo(
    ConstructIdentifier cId,
    UserSetLemmaInfo info,
  ) async {
    // Listen before writing, so that the sync can't come back unseen.
    final synced = client.onRoomState.stream.firstWhere(
      (event) =>
          event.roomId == id &&
          event.state.type == PangeaEventTypes.userSetLemmaInfo &&
          event.state.stateKey == cId.escapedString,
    );
    final written = client.setRoomStateWithKey(
      id,
      PangeaEventTypes.userSetLemmaInfo,
      cId.escapedString,
      info.toJson(),
    );
    await Future.wait<Object>([written, synced], eagerError: true).timeoutNamed(
      const Duration(seconds: 10),
      'room state sync: user lemma info',
    );
  }
}
