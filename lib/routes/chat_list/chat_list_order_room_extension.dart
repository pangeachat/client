import 'package:matrix/matrix.dart';

extension ChatListOrderRoomExtension on Room {
  /// Orders this room against [other] in the Chats list: invitations, then
  /// favourites, then chats with unread messages (most unread first), then
  /// the rest by newest (attention-badges.instructions.md, "The Chats list").
  ///
  /// This is the SDK's own room order (`Client.sortRoomsBy`) with its unread
  /// tier switched on. The tier is applied here and not by setting
  /// `pinUnreadRooms` on the client, because `Client.rooms` is read in order
  /// all over the app: the phone bar's course shortcut, the course a session
  /// invite goes through and the share picker would all follow whichever
  /// room last got a notification (#10325).
  ///
  /// The unread tier reads the server's notification count, so a muted chat,
  /// whose count stays at zero, keeps its place by time.
  int compareInChatList(Room other) {
    final invited = membership == Membership.invite;
    if (invited != (other.membership == Membership.invite)) {
      return invited ? -1 : 1;
    }
    if (isFavourite != other.isFavourite) return isFavourite ? -1 : 1;
    if (notificationCount != other.notificationCount) {
      return other.notificationCount.compareTo(notificationCount);
    }
    return other.latestEventReceivedTime.compareTo(latestEventReceivedTime);
  }
}
