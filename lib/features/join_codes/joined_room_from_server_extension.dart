import 'package:collection/collection.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/join_codes/knocked_rooms_extension.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';

/// What a knock on a room came to.
enum KnockOutcome { knocked, alreadyJoined }

extension JoinedRoomFromServerExtension on Client {
  /// Adds a room this account is joined to on the server to the local store,
  /// read from the room's current state, and returns it. Null when the server
  /// says the account is not joined.
  ///
  /// For a member whose local copy lacks the room (#10069): the server
  /// treats a join or a code for a room the account is already in as a no-op,
  /// so no sync ever delivers that room, and waiting for one never ends. The
  /// room arrives with its full state (course plan included) and no timeline;
  /// later syncs add to it as usual.
  Future<Room?> loadJoinedRoomFromServer(String roomId) async {
    final List<MatrixEvent> state;
    try {
      state = await getRoomState(roomId);
    } on MatrixException catch (e) {
      // silent-ok: the server refuses a room's state to a non-member, which
      // is the answer "not joined", not a failure.
      if (e.error == MatrixError.M_FORBIDDEN) return null;
      rethrow;
    }

    final ownMembership = state.firstWhereOrNull(
      (e) => e.type == EventTypes.RoomMember && e.stateKey == userID,
    );
    if (ownMembership?.content['membership'] != Membership.join.name) {
      return null;
    }

    int members(Membership membership) => state
        .where(
          (e) =>
              e.type == EventTypes.RoomMember &&
              e.content['membership'] == membership.name,
        )
        .length;

    // Rooms read from the store at startup would replace a room added
    // before them.
    await roomsLoading;
    await accountDataLoading;
    await database.transaction(() async {
      // A sync that brought the joined room while the state was read holds
      // newer state than this read, so it wins.
      if (getRoomById(roomId)?.membership == Membership.join) return;
      await handleSync(
        SyncUpdate(
          nextBatch: '',
          rooms: RoomsUpdate(
            join: {
              roomId: JoinedRoomUpdate(
                state: state,
                summary: RoomSummary.fromJson({
                  'm.joined_member_count': members(Membership.join),
                  'm.invited_member_count': members(Membership.invite),
                }),
              ),
            },
          ),
        ),
      );
    });
    return getRoomById(roomId);
  }

  /// Knocks on [roomId] and records the knock; when the server refuses
  /// because the account is already in the room, takes the room from the
  /// server instead (#10069). Any other refusal is rethrown.
  Future<KnockOutcome> knockUnlessJoined(String roomId) async {
    try {
      await knockAndRecordRoom(roomId);
      return KnockOutcome.knocked;
    } catch (e) {
      if (e is MatrixException && e.error == MatrixError.M_FORBIDDEN) {
        try {
          if (await loadJoinedRoomFromServer(roomId) != null) {
            return KnockOutcome.alreadyJoined;
          }
        } catch (loadError, loadStack) {
          // The knock's own refusal is what the person sees and the caller
          // reports; this records why it could not be checked.
          ErrorHandler.logError(
            e: loadError,
            s: loadStack,
            data: {'roomId': roomId},
          );
        }
      }
      rethrow;
    }
  }
}
