import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/activity_sessions/activity_roles_room_extension.dart';
import 'package:fluffychat/features/activity_sessions/activity_room_extension.dart';
import 'package:fluffychat/features/mode_tips/mode_tip_signals.dart';
import 'package:fluffychat/widgets/matrix.dart';

extension ModeTipRoomExtension on Room {
  /// What decides a mode tip here, or null when the learner is not playing
  /// an activity in this room. Counts the messages [timeline] has loaded.
  ModeTipSignals? modeTipSignals(Timeline? timeline) {
    if (timeline == null ||
        !isActivitySession ||
        !isActivityStarted ||
        !hasPickedRole ||
        hasCompletedRole) {
      return null;
    }
    final language = activityPlan?.req.targetLanguage.split('-').first;
    if (language == null) return null;

    final ownMessages = timeline.events.where(
      (event) =>
          event.senderId == client.userID &&
          event.type == EventTypes.Message &&
          event.relationshipType != RelationshipTypes.edit &&
          !event.redacted,
    );
    final pangea = MatrixState.pangeaController;

    return ModeTipSignals(
      roomId: id,
      language: language,
      typedMessages: ownMessages
          .where((event) => event.messageType == MessageTypes.Text)
          .length,
      voiceMessages: ownMessages
          .where((event) => event.messageType == MessageTypes.Audio)
          .length,
      canUseWordEmoji:
          language == pangea.userController.userL2?.langCodeShort &&
          pangea.subscriptionController.showSubscriptionGatedContent,
    );
  }
}
