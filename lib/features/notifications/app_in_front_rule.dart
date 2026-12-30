import 'package:matrix/matrix.dart';

import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';

export 'package:fluffychat/features/notifications/app_in_front_stub.dart'
    if (dart.library.js_interop) 'package:fluffychat/features/notifications/app_in_front_web.dart';

/// Whether an event of [eventType] raises a notification on a device even
/// while the learner is looking at the app there. Every other event is told
/// by the badges inside the app (#10327).
///
/// The place to except a type of event from the quiet. A kind told apart by
/// more than its type is excepted in [staysQuietWhileAppInFront], which has
/// the whole event: a course ping would be, if the open question in
/// push.instructions.md is answered that way.
bool notifiesWhileAppInFront(String eventType) =>
    eventType == PangeaEventTypes.callNotification;

/// Whether this device shows no notification for [event] because the learner
/// is looking at the app on it. [appInFront] is `appIsInFront()`, the most a
/// device can know about where the learner is looking.
///
/// A ring keeps the rule it had before: it is quiet only for the chat open on
/// screen, [activeRoomId].
bool staysQuietWhileAppInFront({
  required Event event,
  required bool appInFront,
  required String? activeRoomId,
}) {
  if (!appInFront) return false;
  return !notifiesWhileAppInFront(event.type) || event.room.id == activeRoomId;
}

/// Whether the generic notification shown when a push's event cannot be read
/// is held back because the learner is looking at the app.
///
/// With no event there is only the type the push itself carries. A push that
/// names no type could be a ring, so it still shows.
bool fallbackStaysQuietWhileAppInFront({
  required String? pushedEventType,
  required bool appInFront,
}) =>
    appInFront &&
    pushedEventType != null &&
    !notifiesWhileAppInFront(pushedEventType);
