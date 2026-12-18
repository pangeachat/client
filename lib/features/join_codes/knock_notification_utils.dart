import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/join_codes/knocked_rooms_extension.dart';

/// The reason an admin's invite carries when it answers a request to join:
/// sent by `acceptKnock` here and by the educator dashboard. The background
/// push path reads the same value.
const String knockApprovalReason = 'invite_on_knock';

/// Returns true when a push notification event is an accepted-knock invite —
/// i.e. an m.room.member invite targeting the current user in a room the user
/// previously knocked on, sent as the answer to that request.
///
/// A room the user once knocked on stays recorded after the knock is answered,
/// and a class-code join is a knock too. So an admin's later invite to that
/// room, with no [knockApprovalReason], is an ordinary invite and must not be
/// worded as an accepted request (#10167).
///
/// Extracted as a pure function so it can be unit-tested without a Flutter
/// environment or a live Matrix client.
bool isKnockAcceptedInvite({
  required String eventType,
  required String? newMembership,
  required String? stateKey,
  required String? currentUserId,
  required bool hasKnocked,
  required String? inviteReason,
}) {
  return eventType == EventTypes.RoomMember &&
      newMembership == 'invite' &&
      stateKey == currentUserId &&
      hasKnocked &&
      inviteReason == knockApprovalReason;
}

/// Convenience wrapper that reads [KnockTracker] state from a live [Client].
bool isKnockAcceptedInviteForClient({
  required Event event,
  required Client client,
}) {
  return isKnockAcceptedInvite(
    eventType: event.type,
    newMembership: event.content.tryGet<String>('membership'),
    stateKey: event.stateKey,
    currentUserId: client.userID,
    hasKnocked: client.hasEverKnockedRoom(event.room.id),
    inviteReason: event.content.tryGet<String>('reason'),
  );
}
