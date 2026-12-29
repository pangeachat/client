---
applyTo: "lib/features/notifications/**,lib/utils/background_push.dart,lib/utils/push_helper.dart,lib/widgets/local_notifications_extension.dart,lib/features/user/pangea_push_rules_extension.dart"
description: "What reaches a learner's phone as a push: which events send one, when one is held back or suppressed, what removes one, and where a tapped push opens."
---

# What reaches a phone

A push is how the app reaches a learner who is not looking at it. It exists to bring them back for something that will not wait for their next visit. Each push is a signal that also has a badge in the app ([badges and attention](attention-badges.instructions.md)), so a learner who opens the app without tapping the push still finds the thing.

## What sends a push

| Event | Pushes | A tap opens |
|---|---|---|
| A message in a chat the learner is in, an activity session's chat and the bot's replies included | Yes, unless the chat is muted | The chat |
| An incoming call | Yes, at once; it rings ([calls](voice-video-calls.instructions.md)) | The call |
| An invitation to a chat | Yes | The invitation's accept or decline prompt; a chat that belongs to a course the learner is in opens that course |
| An invitation to a course | Yes | The course's join prompt, then the course |
| An invitation to an activity session | Yes | The activity's page with that session attached |
| A course ping | Yes, as a message in the course | The pinged activity, on the session the ping named, inside its course. The session itself if the learner is already in it. |
| A notice from Pangea Bot | When the notice is sent as a push ([notices](../../../engagement/.github/instructions/notices.instructions.md)) | Where the notice names ([notices in the client](notices.instructions.md)) |
| A request to join a course, to its admins | Yes. **Intended — not yet implemented:** today it pushes nobody, and the person who asked gets a push when they are let in. | Catch up on the course's page |
| A request for the learner's analytics | No | |

## What stays quiet

- Anything in a learner's analytics rooms, and the invitation to one. These are the app's own bookkeeping ([analytics room push suppression](../../../synapse-pangea-chat/.github/instructions/analytics-room-push-suppression.instructions.md)).
- The audio the app attaches to a message for read-aloud.
- A chat the learner has muted. Its invitation still pushes ([push notifications](../../../.github/.github/instructions/push-notifications.instructions.md#where-suppression-can-live)).

## When a push is held back

While a learner is active in the app, on a laptop or on the phone itself, a push to their phone is held for up to two minutes. If they read the thing in that time it is never sent; if they leave the app it is sent within about a minute; otherwise it is sent when the two minutes are up ([delayed push](../../../synapse-pangea-chat/.github/instructions/delayed-push.instructions.md)). A call ring is exempt because it lasts thirty seconds.

A course ping is exempt too. A ping is an offer of a seat that someone else can take, so a held ping can reach the phone after the seat is gone. **Intended — not yet implemented:** today a ping is held like any message.

## While the app is open

A learner who is looking at the app is told inside the app, by the badges, and gets no notification on that device. A notification is for a learner who is somewhere else. A call rings wherever the learner is.

**Intended — not yet implemented.** Today the hold only delays a phone's notification: after two minutes unread it arrives as a banner even with the app in front. The app itself drops a notification only for the chat open on screen, and with two chats side by side only one counts. On the web nothing is held: an open tab notifies at once, with a sound, for every other chat.

## What clears a notification

A notification that has been delivered is removed from the phone when its signal is cleared, on any device: the chat is read, the invitation is answered, the pinged activity is opened or its session fills.

**Intended — not yet implemented** beyond messages. Today opening a chat removes its notification, and reading it on another device removes it from the phone. A ping's notification stays until the course's messages are read.

## Where a tap lands

A tap opens the signal's home in [badges and attention](attention-badges.instructions.md), the place the learner acts on it. Two rules follow:

- A push for an invitation asks the question first. The learner accepts or declines before anything opens.
- A push that names a session opens that session, so the learner sits down with the person who asked.

A tap also counts as acting: it clears the signal's badges in the app the same way acting inside the app does.

## Open questions

- Should a course ping still notify a learner who has the app open? It is the one signal with a clock, and a learner deep in a chat may not look at the bar in time.
- Should a request for analytics push the learner? Today it reaches nobody outside the app.
