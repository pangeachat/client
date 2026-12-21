import 'package:matrix/matrix.dart';

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/features/activity_sessions/activity_mode.dart';
import 'package:fluffychat/features/activity_sessions/activity_room_extension.dart';
import 'package:fluffychat/features/bot/bot_event_extension.dart';
import 'package:fluffychat/features/bot/utils/bot_name.dart';
import 'package:fluffychat/pangea/spaces/space_constants.dart';
import 'package:fluffychat/routes/chat/activity_sessions/bot_seat_note.dart';
import 'package:fluffychat/routes/chat/events/constants/message_constants.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';
import 'package:fluffychat/routes/chat/events/extensions/pangea_event_extension.dart';
import 'package:fluffychat/utils/matrix_sdk_extensions/filtered_timeline_extension.dart';

extension VisibleInGuiExtension on List<Event> {
  List<Event> filterByVisibleInGui({
    String? exceptionEventId,
    String? threadId,
  }) => where((event) {
    if (threadId != null &&
        event.relationshipType != RelationshipTypes.reaction) {
      if ((event.relationshipType != RelationshipTypes.thread ||
              event.relationshipEventId != threadId) &&
          event.eventId != threadId) {
        return false;
      }
    } else if (event.relationshipType == RelationshipTypes.thread) {
      return false;
    }
    // #Pangea
    // return event.isVisibleInGui || event.eventId == exceptionEventId;
    return (event.isVisibleInGui || event.eventId == exceptionEventId) &&
        event.isVisibleInPangeaGui;
    // Pangea#
  }).toList();
}

extension IsStateExtension on Event {
  bool get isVisibleInGui =>
      // always filter out edit and reaction relationships
      !{
        RelationshipTypes.edit,
        RelationshipTypes.reaction,
      }.contains(relationshipType) &&
      // always filter out m.key.* and other known but unimportant events
      !isKnownHiddenStates &&
      // event types to hide: redaction and reaction events
      // if a reaction has been redacted we also want it to be hidden in the timeline
      !{EventTypes.Reaction, EventTypes.Redaction}.contains(type) &&
      // if we enabled to hide all redacted events, don't show those
      (!AppSettings.hideRedactedEvents.value || !redacted) &&
      // unknown events are always hidden: the setting that could show them
      // was retired with the Chats settings page (#9791)
      // #Pangea
      // (!AppSettings.hideUnknownEvents.value || isEventTypeKnown);
      pangeaIsEventTypeKnown &&
      content.tryGet(MessageConstants.transcription) == null &&
      ((unsigned?['extra_content']
              as Map<String, dynamic>?)?[MessageConstants.transcription] ==
          null) &&
      (!isState ||
          importantStateEvents.contains(type) ||
          isShownBotNotice ||
          isBotSeatNote);
  // Pangea#

  bool get isState => !{
    EventTypes.Message,
    EventTypes.Sticker,
    EventTypes.Encrypted,
  }.contains(type);

  bool get isCollapsedState =>
      // Never folded into "more events" with the seat the server writes
      // beside it.
      !isAnnouncedArrival &&
      !{
        EventTypes.Message,
        EventTypes.Sticker,
        EventTypes.Encrypted,
        EventTypes.RoomCreate,
        EventTypes.RoomTombstone,
        // A call is the record of something that happened, not routine room
        // bookkeeping. Collapsing it behind "more events" would hide the only
        // trace a missed call leaves.
        PangeaEventTypes.call,
        // A notice reads as the bot's message (notices.instructions.md).
        PangeaEventTypes.botNotice,
        // The note where the bot took the open seat explains it, so it isn't
        // folded away (activity-session.instructions.md, "The bot's seat").
        PangeaEventTypes.botParticipant,
      }.contains(type);

  bool get isKnownHiddenStates =>
      {PollEventContent.responseType}.contains(type) ||
      type.startsWith('m.key.verification.');

  // #Pangea
  bool get isVisibleInPangeaGui {
    // A call played for an activity leaves nothing to see in its DM (unless
    // missed), not even when it is the event a link jumps to.
    if (isHiddenActivityCallCard) return false;
    if (!room.showActivityChatUI) {
      return type != EventTypes.RoomMember ||
          (roomMemberChangeType != RoomMemberChangeType.avatar &&
              roomMemberChangeType != RoomMemberChangeType.other);
    }
    if (type == EventTypes.RoomMember &&
        (room.activityMode?.announcesArrivals ?? false)) {
      return isAnnouncedArrival;
    }

    return type != EventTypes.RoomMember;
  }

  /// A student joining a room whose mode announces arrivals (#9647). The
  /// course's admins are joined to every session automatically and the bot
  /// is no arrival, so neither is announced. In a discussion room students
  /// are the only members at power 0 (admins 50, the bot 100).
  bool get isAnnouncedArrival {
    final userId = stateKey;
    return type == EventTypes.RoomMember &&
        roomMemberChangeType == RoomMemberChangeType.join &&
        (room.activityMode?.announcesArrivals ?? false) &&
        userId != null &&
        userId != BotName.byEnvironment &&
        room.getPowerLevelByUserId(userId) <
            SpaceConstants.powerLevelOfModerator;
  }

  bool get pangeaIsEventTypeKnown =>
      isEventTypeKnown ||
      [
        PangeaEventTypes.activityPlan,
        PangeaEventTypes.activityRole,
        PangeaEventTypes.call,
      ].contains(type) ||
      isShownBotNotice ||
      isBotSeatNote;

  // we're filtering out some state events that we don't want to render
  static const Set<String> importantStateEvents = {
    EventTypes.Encryption,
    EventTypes.RoomCreate,
    EventTypes.RoomMember,
    EventTypes.RoomTombstone,
    EventTypes.CallInvite,
    PollEventContent.startType,
    PangeaEventTypes.activityPlan,
    PangeaEventTypes.activityRole,
    PangeaEventTypes.call,
  };
  // Pangea#
}
