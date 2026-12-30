import 'package:flutter/widgets.dart';

import 'package:matrix/matrix.dart';

import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';

/// Whether [event] raises a notification on a device even while the learner is
/// looking at the app there. Every other event is told by the badges inside
/// the app (#10327).
///
/// The one place to except a kind of event from the quiet. Whether a course
/// ping joins the ring is an open question in push.instructions.md.
bool notifiesWhileAppInFront(Event event) =>
    event.type == PangeaEventTypes.callNotification;

/// Whether this device shows no notification for [event] because the learner
/// is looking at the app on it.
///
/// "Looking at the app" is the most a device can know: the app is in front,
/// which [lifecycle] reports as resumed. A phone showing its notification
/// shade or app switcher, and a browser tab that is hidden or has lost focus,
/// are not resumed and still notify. An unknown [lifecycle] notifies.
///
/// A ring keeps the rule it had before: it is quiet only for the chat open on
/// screen, [activeRoomId].
bool staysQuietWhileAppInFront({
  required Event event,
  required AppLifecycleState? lifecycle,
  required String? activeRoomId,
}) {
  if (lifecycle != AppLifecycleState.resumed) return false;
  return !notifiesWhileAppInFront(event) || event.room.id == activeRoomId;
}
