import 'package:matrix/matrix.dart';

/// Synapse's 404 to a join when no member is left in the room on any server
/// it knows: "No known servers", errcode M_UNKNOWN. Accepting an invite to a
/// chat or session everyone has since left gets it. The room is gone, so it
/// reads as the 404 it is (CLIENT-EQ2).
///
/// Matched on the message: the SDK's [MatrixException] keeps no status code,
/// and M_UNKNOWN covers unrelated failures.
extension RoomGone on MatrixException {
  bool get isRoomGone =>
      error == MatrixError.M_UNKNOWN &&
      errorMessage.contains('No known servers');
}
