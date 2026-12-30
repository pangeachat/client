import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/join_codes/knock_notification_utils.dart';
import 'package:fluffychat/features/join_codes/knocked_rooms_model.dart';

void main() {
  const roomId = '!course:staging.pangea.chat';
  const userId = '@learner:staging.pangea.chat';
  const adminId = '@teacher:staging.pangea.chat';

  group('isKnockAcceptedInvite', () {
    test('returns true when all conditions match a knock-accepted invite', () {
      final model = KnockedRoomsModel(
        knockedRoomIds: [roomId],
        acceptedInviteRoomIds: [],
      );
      final result = isKnockAcceptedInvite(
        eventType: EventTypes.RoomMember,
        newMembership: 'invite',
        stateKey: userId,
        currentUserId: userId,
        hasPendingKnock: model.knockedRoomIds.contains(roomId),
        hasKnocked: model.hasEverKnocked(roomId),
        inviteReason: knockApprovalReason,
      );
      expect(result, isTrue);
    });

    test('returns false when event is not m.room.member', () {
      final model = KnockedRoomsModel(
        knockedRoomIds: [roomId],
        acceptedInviteRoomIds: [],
      );
      final result = isKnockAcceptedInvite(
        eventType: 'm.room.message',
        newMembership: 'invite',
        stateKey: userId,
        currentUserId: userId,
        hasPendingKnock: model.knockedRoomIds.contains(roomId),
        hasKnocked: model.hasEverKnocked(roomId),
        inviteReason: knockApprovalReason,
      );
      expect(result, isFalse);
    });

    test('returns false when membership is not invite (e.g. join)', () {
      final model = KnockedRoomsModel(
        knockedRoomIds: [roomId],
        acceptedInviteRoomIds: [],
      );
      final result = isKnockAcceptedInvite(
        eventType: EventTypes.RoomMember,
        newMembership: 'join',
        stateKey: userId,
        currentUserId: userId,
        hasPendingKnock: model.knockedRoomIds.contains(roomId),
        hasKnocked: model.hasEverKnocked(roomId),
        inviteReason: knockApprovalReason,
      );
      expect(result, isFalse);
    });

    test('returns false when membership is null', () {
      final model = KnockedRoomsModel(
        knockedRoomIds: [roomId],
        acceptedInviteRoomIds: [],
      );
      final result = isKnockAcceptedInvite(
        eventType: EventTypes.RoomMember,
        newMembership: null,
        stateKey: userId,
        currentUserId: userId,
        hasPendingKnock: model.knockedRoomIds.contains(roomId),
        hasKnocked: model.hasEverKnocked(roomId),
        inviteReason: knockApprovalReason,
      );
      expect(result, isFalse);
    });

    test(
      'returns false when invite targets a different user (not current user)',
      () {
        final model = KnockedRoomsModel(
          knockedRoomIds: [roomId],
          acceptedInviteRoomIds: [],
        );
        final result = isKnockAcceptedInvite(
          eventType: EventTypes.RoomMember,
          newMembership: 'invite',
          stateKey: adminId, // <-- someone else was invited
          currentUserId: userId,
          hasPendingKnock: model.knockedRoomIds.contains(roomId),
          hasKnocked: model.hasEverKnocked(roomId),
          inviteReason: knockApprovalReason,
        );
        expect(result, isFalse);
      },
    );

    test('returns false when stateKey is null', () {
      final model = KnockedRoomsModel(
        knockedRoomIds: [roomId],
        acceptedInviteRoomIds: [],
      );
      final result = isKnockAcceptedInvite(
        eventType: EventTypes.RoomMember,
        newMembership: 'invite',
        stateKey: null,
        currentUserId: userId,
        hasPendingKnock: model.knockedRoomIds.contains(roomId),
        hasKnocked: model.hasEverKnocked(roomId),
        inviteReason: knockApprovalReason,
      );
      expect(result, isFalse);
    });

    test('returns false when the room was not previously knocked on', () {
      final model = KnockedRoomsModel(
        knockedRoomIds: [], // <-- no prior knock recorded
        acceptedInviteRoomIds: [],
      );
      final result = isKnockAcceptedInvite(
        eventType: EventTypes.RoomMember,
        newMembership: 'invite',
        stateKey: userId,
        currentUserId: userId,
        hasPendingKnock: model.knockedRoomIds.contains(roomId),
        hasKnocked: model.hasEverKnocked(roomId),
        inviteReason: knockApprovalReason,
      );
      expect(result, isFalse);
    });

    test('returns false when a different room was knocked', () {
      final model = KnockedRoomsModel(
        knockedRoomIds: ['!other:staging.pangea.chat'],
        acceptedInviteRoomIds: [],
      );
      final result = isKnockAcceptedInvite(
        eventType: EventTypes.RoomMember,
        newMembership: 'invite',
        stateKey: userId,
        currentUserId: userId,
        hasPendingKnock: model.knockedRoomIds.contains(roomId),
        hasKnocked: model.hasEverKnocked(roomId),
        inviteReason: knockApprovalReason,
      );
      expect(result, isFalse);
    });

    test('handles multiple knocked rooms and matches the correct one', () {
      final model = KnockedRoomsModel(
        knockedRoomIds: [
          '!other1:staging.pangea.chat',
          roomId,
          '!other2:staging.pangea.chat',
        ],
        acceptedInviteRoomIds: [],
      );
      final result = isKnockAcceptedInvite(
        eventType: EventTypes.RoomMember,
        newMembership: 'invite',
        stateKey: userId,
        currentUserId: userId,
        hasPendingKnock: model.knockedRoomIds.contains(roomId),
        hasKnocked: model.hasEverKnocked(roomId),
        inviteReason: knockApprovalReason,
      );
      expect(result, isTrue);
    });
    // #10167: a class-code join is a knock, and the room stays recorded once
    // the knock is answered. A teacher's later invite carries no approval
    // reason and is an ordinary invite.
    test('returns false for a plain invite to a room knocked on before', () {
      final model = KnockedRoomsModel(
        knockedRoomIds: [],
        acceptedInviteRoomIds: [roomId],
      );
      final result = isKnockAcceptedInvite(
        eventType: EventTypes.RoomMember,
        newMembership: 'invite',
        stateKey: userId,
        currentUserId: userId,
        hasPendingKnock: model.knockedRoomIds.contains(roomId),
        hasKnocked: model.hasEverKnocked(roomId),
        inviteReason: null,
      );
      expect(result, isFalse);
    });

    test('returns false for an invite with another reason', () {
      final model = KnockedRoomsModel(
        knockedRoomIds: [],
        acceptedInviteRoomIds: [roomId],
      );
      final result = isKnockAcceptedInvite(
        eventType: EventTypes.RoomMember,
        newMembership: 'invite',
        stateKey: userId,
        currentUserId: userId,
        hasPendingKnock: model.knockedRoomIds.contains(roomId),
        hasKnocked: model.hasEverKnocked(roomId),
        inviteReason: 'come back to class',
      );
      expect(result, isFalse);
    });

    test(
      'returns true when a new request to a room joined before is approved',
      () {
        final model = KnockedRoomsModel(
          knockedRoomIds: [roomId],
          acceptedInviteRoomIds: [roomId],
        );
        final result = isKnockAcceptedInvite(
          eventType: EventTypes.RoomMember,
          newMembership: 'invite',
          stateKey: userId,
          currentUserId: userId,
          hasPendingKnock: model.knockedRoomIds.contains(roomId),
          hasKnocked: model.hasEverKnocked(roomId),
          inviteReason: knockApprovalReason,
        );
        expect(result, isTrue);
      },
    );
    // The invite page's list of people asking used to approve with a plain
    // invite; a waiting request is answered by any invite.
    test('returns true for a plain invite while the request is waiting', () {
      final model = KnockedRoomsModel(
        knockedRoomIds: [roomId],
        acceptedInviteRoomIds: [],
      );
      final result = isKnockAcceptedInvite(
        eventType: EventTypes.RoomMember,
        newMembership: 'invite',
        stateKey: userId,
        currentUserId: userId,
        hasPendingKnock: model.knockedRoomIds.contains(roomId),
        hasKnocked: model.hasEverKnocked(roomId),
        inviteReason: null,
      );
      expect(result, isTrue);
    });

    test('returns true for an approval whose push arrives after the join', () {
      final model = KnockedRoomsModel(
        knockedRoomIds: [],
        acceptedInviteRoomIds: [roomId],
      );
      final result = isKnockAcceptedInvite(
        eventType: EventTypes.RoomMember,
        newMembership: 'invite',
        stateKey: userId,
        currentUserId: userId,
        hasPendingKnock: model.knockedRoomIds.contains(roomId),
        hasKnocked: model.hasEverKnocked(roomId),
        inviteReason: knockApprovalReason,
      );
      expect(result, isTrue);
    });
  });
}
