---
applyTo: "lib/routes/chat/activity_sessions/**,lib/routes/world/**,lib/widgets/layouts/mobile_nav_widget.dart,lib/widgets/layouts/workspace_shell.dart"
description: "Each state of the activity start page, and how its sheet sizes, moves and owns its container."
---

# Activity Start Page

What a learner sees on tapping an activity, in every state. Its job is to start a conversation in as few choices as possible. What it shows follows the session room.

## The experience

1. A sheet opens over the map (a card on the web).
2. The learner chooses who to play with, picks a [level](../../../.github/.github/instructions/activities-by-call.instructions.md#how-to-play-easy-medium-hard) and a role, and waits for seats.
3. Afterwards, Completed lists their sessions.

## The sheet and its container

- On a phone it rests minimized, the top rows and buttons only, grown to fit them; drag up or tap for full, down to close. It always reopens minimized.
- It owns its rounded container, hiding the nav icons until it closes and, at full, the analytics bar. Even at full it stays inset: a map panel, not a full-screen chat.

## The top of the page

- The rating is the percentage of raters who gave a thumbs up, NEW until someone rates it, and shows only on this page.
- The language chip shows only when the activity is not in the learner's target language, to [switch to it](language-switching.instructions.md#where-a-switch-is-offered).
- The credit is the owner's profile, so teachers control it, else their account id and a placeholder icon. Pangea's name and logo only for Pangea's own: an ugly credit beats giving Pangea a teacher's work.
- A line under the title says what the learner has chosen so far: who they play with, the level, then the role. The waiting room reads it from the session, so it is still there when they come back.
- The top-left arrow goes back one step, from the role to the level to the play choice. Nothing is created until a role is confirmed, so going back loses nothing.

## The CTA row

- **In a session**: once full, opening goes straight to the chat; until then Continue to its waiting room.
- **Two players**: Play with Pangea Bot (always the learner's own session) and Play with others.
- **Three or more**: Join open session when one waits, else Start.
- **Picking a role**: the goals sit above the buttons as diamonds over the next goal; a tap opens the list. The gold XP each pays shows in the learner's current language.
- A loading bar shows until sessions are known, so no choice changes meaning.
- Completed sits below for anyone with sessions to review.
- A course too small for the activity shows how many more members it needs, Invite for those allowed, and Pick a different activity. A session with no course needs none.

### Open sessions

- Listed above the buttons at full, with each open role and when members were last online, most recent first. Played roles go unmarked: activities are replayable.
- Play with others joins one (a course ping's, else the most recently active) before opening its own, so partners meet. If the seat is gone it tries the next, so simultaneous tappers pair up.
- One open role is taken at once; several keep the picker. Backing out of a viewed session leaves it, so looking joins nobody.
- A quiet Start my own keeps joining the default.

### Completed sessions

- Opens with the learner's total XP from the activity across courses, as their card's stamp ([what fills a Can-Do](../../../.github/.github/instructions/can-do-progress.instructions.md#what-fills-a-can-do)). Below it are the sessions that make up the total; an admin sees everyone's, own first. Each shows the XP it paid the viewer.

### A discussion

A [discussion](../../../.github/.github/instructions/activities.instructions.md#mode-discussion)'s page has one Join button and none of a roleplay's choices, waiting room, too-few-members notice or Completed. Its questions sit above Join like a roleplay's goals. Above Join, it says how many classmates are in the room Join would pick now; nothing when empty. A learner removed or banned from the course is told they can't join, in place of Join.

## The waiting room

- A status line: time waited and coursemates online, or a countdown to [the bot taking the last seat](../../../.github/.github/instructions/open-activity-sessions.instructions.md).
- Invite friends and Ping course participants lead; Play with Pangea Bot follows, quieter. Each device can ping once a minute, against spam.
- Ping, Invite and the online count use the session's starting course, named on the page.

## When the activity can't be fetched

- A gone activity shows a notice that it is no longer supported: with the plan view-only when the room kept it, else with the participants, roles and Leave.
- A failed load shows an error, no retry; the page waits for the activity, the chat does not.

## Open questions

- Should the minimized sheet grow with very large text? Code clips it.
- Should browser or phone back leave a viewed session, as the back arrow does?
