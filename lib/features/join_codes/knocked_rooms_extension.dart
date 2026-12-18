import 'dart:async';

import 'package:matrix/matrix.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

import 'package:fluffychat/features/analytics_access/join_room_analytics_access_extension.dart';
import 'package:fluffychat/features/join_codes/knocked_rooms_model.dart';
import 'package:fluffychat/features/protected_courses/protected_refusal.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/pangea/common/utils/named_timeout.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';

extension KnockRoomExtension on Room {
  bool get hasKnocked => client.hasKnockedRoom(id);

  /// Someone invited the learner here and they haven't answered yet — the state
  /// the gold "Invited" marking is for (`InvitedChip`, and the gold unread
  /// badge in the nav; #8191).
  ///
  /// Narrower than `membership == Membership.invite`, because [acceptKnock]
  /// grants a knock by *inviting* the knocker: an approved knock arrives on
  /// this client wearing exactly that membership. That is the learner's own
  /// request coming back answered, so it must never be dressed up as an
  /// unsolicited invitation.
  bool get isPendingInvite => membership == Membership.invite && !hasKnocked;

  Future<JoinResponse?> joinKnockedRoom() async {
    try {
      final resp = await joinWithAccessCheck();
      await client.onJoinKnockedRoom(id);
      return resp;
    } catch (e, s) {
      // A Protected course's refusal is the learner's to read: the caller's
      // loading dialog shows it.
      if (ProtectedRefusal.fromError(e) != null) rethrow;
      ErrorHandler.logError(e: e, s: s, data: {'roomId': id});
      return null;
    }
  }

  Future<void> acceptKnock(String userID) async {
    await invite(userID, reason: "invite_on_knock");
  }
}

/// Records each room the user knocked on, in account data
/// (`org.pangea.knocked_rooms`), so the invite that approves the knock is
/// joined without asking (joining-courses.instructions.md, Invites the app
/// accepts without asking). A `/sync` invite carries only stripped state, with
/// no `unsigned` / `prev_content`, so the invite alone cannot show that the
/// user knocked. Account data survives reinstall and logout and syncs across
/// devices. Only the user can send their own knock, so an invite to a recorded
/// room is always a real approval. This replaced the server-side
/// `auto_accept_invite` module, removed because it crashed Synapse
/// (synapse-pangea-chat PR #21).
extension KnockClientExtension on Client {
  KnockedRoomsModel get _knockedRooms {
    final data = accountData[PangeaEventTypes.knockedRooms];
    if (data != null) {
      return KnockedRoomsModel.fromJson(data.content);
    }
    return const KnockedRoomsModel();
  }

  Future<void> _setKnockedRooms(KnockedRoomsModel model) async {
    final prevModel = _knockedRooms;
    if (model == prevModel) return;

    await setAccountData(
      userID!,
      PangeaEventTypes.knockedRooms,
      model.toJson(),
    );

    final updatedModel = _knockedRooms;
    if (model == updatedModel) {
      try {
        await onSync.stream
            .firstWhere((sync) => sync.accountData != null)
            .timeoutNamed(
              const Duration(seconds: 10),
              'account data sync: knocked rooms',
            );
      } catch (e, s) {
        ErrorHandler.logError(
          e: e,
          s: s,
          data: {
            'client_user_id': userID,
            'expected_ids': model.toJson(),
            'updated_ids': updatedModel.toJson(),
          },
          level: e is TimeoutException
              ? SentryLevel.warning
              : SentryLevel.error,
        );
      }
    }
  }

  Future<String> knockAndRecordRoom(
    String roomIdOrAlias, {
    List<String>? via,
    String? reason,
  }) async {
    final resp = await knockRoom(roomIdOrAlias, via: via, reason: reason);
    final updatedModel = _knockedRooms.copyWithKnockedRoom(roomIdOrAlias);
    await _setKnockedRooms(updatedModel);
    return resp;
  }

  Future<void> onJoinKnockedRoom(String roomId) async {
    final updatedModel = _knockedRooms.copyWithAcceptedInviteRoom(roomId);
    await _setKnockedRooms(updatedModel);
  }

  bool hasKnockedRoom(String roomId) {
    return _knockedRooms.knockedRoomIds.contains(roomId);
  }

  bool hasEverKnockedRoom(String roomId) {
    return hasKnockedRoom(roomId) ||
        _knockedRooms.acceptedInviteRoomIds.contains(roomId);
  }

  List<String> get knockedRoomIds => _knockedRooms.knockedRoomIds;
}
