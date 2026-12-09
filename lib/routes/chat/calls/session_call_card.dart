import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/activity_sessions/activity_call_copy.dart';
import 'package:fluffychat/features/activity_sessions/activity_roles_room_extension.dart';
import 'package:fluffychat/features/activity_sessions/activity_summary_room_extension.dart';
import 'package:fluffychat/routes/chat/calls/call_record.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';

/// The call key a call copy in an activity session names, or null when
/// [event] is not one.
String? callCopyKeyOf(Event event) {
  if (event.type != EventTypes.Message) return null;
  final marker = event.content[ActivityCallCopy.marker];
  if (marker is! Map) return null;
  final key = marker['call_key'];
  return key is String ? CallRecord.usableKey(key) : null;
}

/// The direct chat in which the viewer can open the call [callKey] of
/// [session], exactly as its DM card opens it: only for someone who was on
/// the call (their own copy of it is in [events]) and holds that chat. Null
/// for anyone else, a teacher reading the session among them.
Room? sessionCallDm(Room session, String callKey, Iterable<Event> events) {
  final me = session.client.userID;
  if (me == null) return null;
  final copies = [
    for (final e in events)
      if (callCopyKeyOf(e) == callKey) e,
  ];
  // A call with Pangea Bot has no direct chat: it opens from its copy.
  if (copies.any((e) => ActivityCallCopy.isSpokenInTurns(e.content))) {
    return null;
  }
  if (!copies.any((e) => e.senderId == me)) return null;
  final dm = session.callPartnerDm;
  return dm != null && dm.membership == Membership.join ? dm : null;
}

/// Whether the call copy [copy] is drawn as its call's card instead: its
/// card, from a seated learner, is in the session ([events]); the card opens
/// the call for everyone (in the DM for a participant, from the copies for
/// anyone else). Otherwise the copy shows as before, so an older session and
/// a card that was never sent lose nothing.
bool copyShownAsCard(Event copy, Iterable<Event> events) {
  final key = callCopyKeyOf(copy);
  if (key == null) return false;
  // Only a card from one of the session's seated learners, the only people
  // who write one, can stand in for the copies.
  final seated =
      copy.room.assignedRoles?.values.map((r) => r.userId).toSet() ?? const {};
  final hasCard = events.any(
    (e) =>
        e.type == PangeaEventTypes.call &&
        !e.status.isError &&
        seated.contains(e.senderId) &&
        CallRecord.keyOf(e.content) == key,
  );
  return hasCard;
}
