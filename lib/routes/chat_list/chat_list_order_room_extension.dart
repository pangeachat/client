import 'package:matrix/matrix.dart';

extension ChatListOrderRoomExtension on Room {
  /// The unread messages that lift this room in the Chats list. A muted chat
  /// counts none, so it keeps its place by time: the server still counts
  /// mentions and replies there, and messages unread from before the mute.
  /// A chat marked unread by hand has no count, so it is not lifted either.
  int get chatListUnreadCount =>
      notificationCount == 0 || pushRuleState != PushRuleState.notify
      ? 0
      : notificationCount;
}

extension ChatListOrderRoomsExtension on List<Room> {
  /// Sorts into the Chats list's order (attention-badges.instructions.md,
  /// "The Chats list"): the SDK's room order, with unread chats ahead of
  /// read ones inside a tier.
  ///
  /// Not done with `pinUnreadRooms` on the client: `Client.rooms` is read in
  /// order all over the app (the phone bar's course shortcut, the course a
  /// session invite goes through, the share picker), and each would follow
  /// whichever room last got a notification (#10325).
  void sortForChatList() {
    // Read once per room: the mute check rebuilds the push rules from JSON.
    final unread = {for (final room in this) room: room.chatListUnreadCount};
    sort((a, b) {
      final sameTier =
          (a.membership == Membership.invite) ==
              (b.membership == Membership.invite) &&
          a.isFavourite == b.isFavourite;
      final unreadA = unread[a] ?? 0;
      final unreadB = unread[b] ?? 0;
      if (sameTier && unreadA != unreadB) return unreadB.compareTo(unreadA);
      return a.client.sortRoomsBy(a, b);
    });
  }
}
