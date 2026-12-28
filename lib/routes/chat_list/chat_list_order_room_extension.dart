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

  /// Orders this room against [other] in the Chats list
  /// (attention-badges.instructions.md, "The Chats list"): the SDK's room
  /// order, with unread chats ahead of read ones inside a tier.
  ///
  /// Not done with `pinUnreadRooms` on the client: `Client.rooms` is read in
  /// order all over the app (the phone bar's course shortcut, the course a
  /// session invite goes through, the share picker), and each would follow
  /// whichever room last got a notification (#10325).
  int compareInChatList(Room other) {
    final sameTier =
        (membership == Membership.invite) ==
            (other.membership == Membership.invite) &&
        isFavourite == other.isFavourite;
    final unread = chatListUnreadCount;
    final otherUnread = other.chatListUnreadCount;
    if (sameTier && unread != otherUnread) {
      return otherUnread.compareTo(unread);
    }
    return client.sortRoomsBy(this, other);
  }
}
