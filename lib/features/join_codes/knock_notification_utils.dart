import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/join_codes/knocked_rooms_extension.dart';

/// The reason an admin's invite carries when it answers a request to join:
/// sent by `acceptKnock` (the knock notice and the invite page's list of
/// people asking) and by the educator dashboard. The background push path
/// reads the same value.
const String knockApprovalReason = 'invite_on_knock';

/// Returns true when a push notification event is an accepted-knock invite —
/// i.e. an m.room.member invite targeting the current user that answers their
/// request to join: the request is still waiting ([hasPendingKnock]), or the
/// invite says it answers one ([knockApprovalReason]) in a room they knocked
/// on. The second covers an approval whose push arrives after the app has
/// already joined, which moves the request out of the waiting list.
///
/// A room stays recorded after its knock is answered, and a class-code join is
/// a knock too. So an admin's later invite to that room, with no request
/// waiting and no [knockApprovalReason], is an ordinary invite and must not be
/// worded as an accepted request (#10167).
///
/// Extracted as a pure function so it can be unit-tested without a Flutter
/// environment or a live Matrix client.
bool isKnockAcceptedInvite({
  required String eventType,
  required String? newMembership,
  required String? stateKey,
  required String? currentUserId,
  required bool hasPendingKnock,
  required bool hasKnocked,
  required String? inviteReason,
}) {
  return eventType == EventTypes.RoomMember &&
      newMembership == 'invite' &&
      stateKey == currentUserId &&
      (hasPendingKnock || (hasKnocked && inviteReason == knockApprovalReason));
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
    hasPendingKnock: client.hasKnockedRoom(event.room.id),
    hasKnocked: client.hasEverKnockedRoom(event.room.id),
    inviteReason: event.content.tryGet<String>('reason'),
  );
}
