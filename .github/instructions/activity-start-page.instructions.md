---
applyTo: "lib/routes/chat/activity_sessions/**,lib/routes/world/**,lib/widgets/layouts/mobile_nav_widget.dart,lib/widgets/layouts/workspace_shell.dart"
description: "Each state of the activity start page, and how its sheet sizes, moves and owns its container."
public: true
---

# Activity Start Page

## Purpose

What a learner sees on tapping an activity, in every state. Its job is to start a conversation in as few choices as possible. What it shows follows the session room.

## The experience

1. A sheet opens over the map (a card on the web).
2. The learner chooses how to play, picks a role, and waits for seats.
3. Afterwards, Completed lists their sessions.

## The sheet and its container

- On a phone it rests minimized, the top rows and buttons only, grown to fit them; drag up or tap for full, down to close. It always reopens minimized.
<!-- private -->
- It owns its rounded container, hiding the nav icons until it closes and, at full, the analytics bar, with no scrim, shadow, border or accent. Even at full it stays inset: a map panel, not a full-screen chat.
<!-- /private -->

## The top of the page

- The rating is the percentage of raters who gave a thumbs up, NEW until someone rates it, and shows only on this page.
- The language chip shows only when the activity is not in the learner's target language, to [switch to it](language-switching.instructions.md#where-a-switch-is-offered).
- The credit is the owner's profile, so teachers control it, else their account id and a placeholder icon. Pangea's name and logo only for Pangea's own<!-- private -->: an ugly credit beats giving Pangea a teacher's work<!-- /private -->.
- A vocab word opens its card; another switches cards in one tap; any other tap only closes it.

## The CTA row

- **In a session**: once full, opening goes straight to the chat; until then Continue to its waiting room<!-- private -->, in place of the start and join buttons; the open sessions list stays at full<!-- /private -->.
- **Two players**: equal tiles, Play with Pangea Bot (always the learner's own session) and Play with others<!-- private -->, on the right for a right thumb<!-- /private -->.
- **Three or more**: Join open session when one waits, else Start.
- **Picking a role**: the goals sit above the buttons as centred diamonds over the next goal; a tap opens the list upward, role cards still in view. The gold XP each pays shows in the learner's current language<!-- private -->, above the diamonds on a narrow phone so they stay full size<!-- /private -->.
- A loading bar shows until sessions are known, so no choice changes meaning.
- <!-- private -->The first choice is filled, later ones quieter; labels wrap, never scroll. <!-- /private -->Completed sits below for a viewer with sessions to review.
- A course too small for the activity shows how many more members it needs, Invite for those allowed, and Pick a different activity unless minimized. A session with no course needs none.

### Open sessions

- Listed above the buttons at full, with each open role and when members were last online, most recent first. Played roles go unmarked in this list: activities are replayable.
- Play with others joins one at the level the learner picked (a course ping's, else the most recently active) instead of opening its own, so partners meet. If the seat is gone it tries the next, up to three, so simultaneous tappers pair up, then starts a new session.
- One open role is taken at once; several keep the picker. Backing out of a viewed session with the page's back arrow leaves it, so looking joins nobody.
- A quiet Start my own keeps joining the default.

### Completed sessions

- Opens with the learner's total XP from the activity across courses, as their card's stamp ([what fills a Can-Do](../../../.github/.github/instructions/can-do-progress.instructions.md#what-fills-a-can-do)). Lists this course's sessions, then others under Other courses, matching the total; an admin sees everyone's, own first. Each shows the XP it paid the viewer.

### A discussion

A [discussion](../../../.github/.github/instructions/activities.instructions.md#mode-discussion)'s page has nothing to choose: no players count, role cards, open sessions, waiting room, too-few-members notice or Completed. Its questions sit above Join like a roleplay's goals. One filled Join the discussion; above it, "N classmates are in this discussion", counting the room Join would pick now; nothing when empty.<!-- private --> The count refreshes every few seconds only while the page and app are in front, less often under rate limits.<!-- /private --> Outside a course, the page uses the course holding the learner's seat, else their first course listing the discussion, and rechecks when their courses change. A learner removed or banned from the discussion's room in the course reads "You can't join this discussion." instead of Join. If Join placed the learner before the room reaches the device, the page says so and opens the chat on arrival.

## The waiting room

- A status line: time waited since creation, and coursemates online; or, when the bot will take the last seat ([when](../../../.github/.github/instructions/open-activity-sessions.instructions.md)), a countdown to it.
- Invite friends and Ping course participants lead, both filled, each only when available; Play with Pangea Bot follows, quieter. In Hard, Call a friend comes first and there is no bot button. After a ping, its button is off for a minute, against spam.
- Ping, Invite and the online count use the session's starting course, named on the page.

## When the activity can't be fetched

- A gone activity whose plan the room kept shows view-only, with a "no longer supported" notice; with none, only that notice, the participants, roles and Leave.
- A failed load shows an error, no retry<!-- private -->; the page waits for the activity, the chat does not<!-- /private -->.

## Open questions

- Should the minimized sheet grow with very large text? Code clips it.
- Should browser or phone back leave a viewed session, as the back arrow does?
