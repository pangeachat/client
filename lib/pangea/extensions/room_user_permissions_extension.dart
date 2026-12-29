part of "pangea_room_extension.dart";

extension UserPermissionsRoomExtension on Room {
  bool isMadeByUser(String userId) =>
      getState(EventTypes.RoomCreate)?.senderId == userId;

  /// False for a signed-out account: the SDK's [ownPowerLevel] reads
  /// `client.userID!`, and the chat list can still build through logout
  /// (#9019).
  bool get isRoomAdmin =>
      client.userID != null &&
      ownPowerLevel >= SpaceConstants.powerLevelOfAdmin;

  /// Whether the user is at the room's highest power level, ties included:
  /// a course's owner (150), or on a course with no owner one of its admins
  /// (100). Only they can delete the course: the Synapse module's delete
  /// check (`user_has_highest_power_level`), read the same way. Every listed
  /// level counts, `users_default` (0 when absent) is the floor, and a room
  /// with no power levels, or levels that are not whole numbers, is false.
  bool get holdsHighestPowerLevel {
    final userId = client.userID;
    final content = getState(EventTypes.RoomPowerLevels)?.content;
    if (userId == null || content == null) return false;
    final usersDefault = content['users_default'] ?? 0;
    final users = content['users'] ?? const {};
    if (usersDefault is! int || users is! Map) return false;
    final levels = [usersDefault, ...users.values];
    if (levels.any((level) => level is! int)) return false;
    final highest = levels.cast<int>().reduce((a, b) => a > b ? a : b);
    return (users[userId] ?? usersDefault) as int >= highest;
  }

  /// False for a signed-out account: the SDK's [canInvite] reads
  /// `client.userID!`, and the course page's participant list can still build
  /// through logout (CLIENT-F1F).
  bool get canInviteMembers => client.userID != null && canInvite;

  /// False for a signed-out account: the SDK's [canSendDefaultMessages] reads
  /// `client.userID!`, and the chat view can still build through logout
  /// (#9806).
  bool get canSendMessages => client.userID != null && canSendDefaultMessages;

  /// Whether the user may redact an event sent by [senderId].
  ///
  /// Direct chats are created with the `trusted_private_chat` preset, so both
  /// members sit at admin power and [canRedact] alone would let each delete the
  /// other's messages. Direct chats follow every other room instead — your own
  /// messages only — while moderators keep the power level rule elsewhere
  /// (#8402).
  bool canRedactEventFrom(String senderId) =>
      senderId == client.userID || (!isDirectChat && canRedact);

  /// Whether the room's power levels let the user react. A read-only room
  /// rejects a learner's reaction (#9167).
  bool get canSendReactions => canSendEvent(EventTypes.Reaction);

  /// The users currently knocking on this room, from the locally loaded member
  /// list. Empty for non-admins: only an admin can accept/deny a knock, so
  /// knock indicators are admin-only by design (#8139). Callers that need the
  /// full member list loaded should sit under a `KnockingUsersBuilder`.
  List<User> get knockingUsers =>
      isRoomAdmin ? getParticipants([Membership.knock]) : [];

  /// Brings every member of the room into memory, the people asking to join
  /// among them. The stored members are read here and not left to the SDK:
  /// it reads them only while the list of joined and invited members looks
  /// short, so in a small room it never reads a stored request.
  Future<void> loadMemberList() async {
    for (final member in await client.database.getUsers(this)) {
      setState(member);
    }
    await requestParticipants(
      [Membership.join, Membership.invite, Membership.knock],
      false,
      true,
    );
  }

  List<User> get nonBotRoomAdminsLocal {
    final List<User> participants = getParticipants();
    return participants
        .where((e) => e.powerLevel >= 100 && e.id != BotName.byEnvironment)
        .toList();
  }

  Future<List<User>> get nonBotRoomAdmins async {
    final List<User> participants = await requestParticipants();
    return participants
        .where((e) => e.powerLevel >= 100 && e.id != BotName.byEnvironment)
        .toList();
  }
}
