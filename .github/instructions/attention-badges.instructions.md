---
applyTo: "lib/widgets/unread_rooms_badge.dart,lib/pangea/common/widgets/course_avatar.dart,lib/routes/chat/chat_details/course_overview/course_catch_up.dart,lib/widgets/navigation_rail.dart,lib/widgets/layouts/mobile_nav_widget.dart"
description: "Where the app tells a learner that something wants their attention: the kinds of signal, the one place each is acted on, the badges that lead there, the Catch up rows and the order of the Chats list."
---

# Badges and attention

The app marks what is waiting for a learner with badges on the navigation icons, on a course's avatar and on the course page. They exist so a learner can tell at a glance what is waiting, how soon it matters and where to go. One event should read as one thing wherever it shows.

## Four kinds of signal

- **Happening now.** A coursemate has pinged the course to fill a session. It matters for minutes.
- **A decision.** An invitation to a chat or a course, a course admin's request to see the learner's analytics, and, for an admin, someone asking to join. It keeps for days.
- **Something to read.** Unread messages. An activity session's chat is a chat like any other here, so an unread bot reply in a session counts the same as an unread message from a person.
- **State.** The learner's own unfinished session, or an open session they could join. State is shown on the activity's card and its map pin ([pin state](world-map.instructions.md#pin-state)) and gets no badge of its own.

## One home, and a trail to it

Each signal has one home: the place where the learner acts on it. Badges elsewhere are a trail to that home. A signal lights one icon at each level of navigation, so the same unread message is counted once in the bar.

| Signal | Home | Trail |
|---|---|---|
| Unread messages | The chat | The Chats icon, for every unread chat, whether or not it belongs to a course. The chat's row. |
| Chat invitation | The Chats list | The Chats icon. |
| Course invitation | The Courses list | The course's number. |
| Course ping | The pinged activity, on the session the ping named | The course's number. The bell on the Catch up row, the activity's card and its map pin. |
| Analytics request; join request, for admins ([joining courses](joining-courses.instructions.md#asking-to-join)) | Catch up on the course page | The course's number. |

A course's avatar carries one numbered badge, the course's number: a count of what waits there (pings, an invitation, analytics requests and, for an admin, join requests). The phone bar's course shortcut shows it too, and the Courses icon carries it for the other courses. Unread messages in the course's chats count on the Chats icon.

## One look per kind

Each kind keeps one look everywhere, and each has a shape or a number so colour does not carry it alone:

- Unread messages: a count.
- What waits in a course: the course's number.
- A ping, where it points: a bell on the green a joinable session wears, the same on the Catch up row, the card and the map pin.

## Catch up

Catch up is the top of the course page, shown only when something in this course wants an answer. Each item stands alone as its own row, with its action as a button at the end of the row: joining the pinged session, reviewing a request. It holds a ping, then requests for the learner's analytics, then, for an admin, requests to join the course. The ping leads because it is the only item with a clock on it.

Unread chats are listed in the course's Chats section and counted on the Chats icon, and Catch up leaves them out.

## The Chats list

The list puts unanswered invitations first, then favourites, then chats with unread messages, most unread first, then the rest by newest. Newest-first alone buried an unread chat under read ones. A muted chat keeps its place by time.

## When a badge clears

A badge clears when the learner acts on its signal: reading the chat, answering the invitation or request, opening the pinged activity. Looking at the page a badge sits on leaves it in place. A ping's marks also clear when there is no longer a seat to take: its session filled, the bot took the last seat, about an hour in ([bot modes](../../../pangea-bot/.github/instructions/bot-modes.instructions.md)), or the session is gone.

## Push

Which of these also reach a phone, and where a tapped push lands, is in [what reaches a phone](push.instructions.md).

## Future Work

**Intended — not yet implemented.** On main today the Chats icon leaves out course chats, a course's avatar carries a count of its unread chats and one mark at a time (ping, invitation or join request), none for an analytics request, the phone bar's course shortcut and the Courses icon carry no ping, the Chats list is newest-first, Catch up is one card that also lists unread chats, join requests sit in a card of their own, and a ping's bell clears when the course page opens.
