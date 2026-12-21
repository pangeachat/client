---
applyTo: "lib/features/quests/**,lib/features/course_plans/**"
description: "What a learner sees of their progress through a course's Can-Dos: stars and goal diamonds, what earns XP toward a Can-Do, progress in another language, the next Can-Do, and which activities a Can-Do shows."
---

# Can-Do Progress

How a learner's progress through a course's Can-Dos is counted and shown. Org docs own what a [quest](../../../.github/.github/instructions/quests.instructions.md) and a [Can-Do](../../../.github/.github/instructions/can-do-statements.instructions.md) are and how a class [moves through a course](../../../.github/.github/instructions/course-spaces.instructions.md#progression). The circles and Can-Do card are in [course page](course-page.instructions.md), activity cards in [activities](activities.instructions.md#activity-cards).

## The experience

1. Playing a Can-Do's activities and practising its words earn XP.
2. Every 1,000 XP on a Can-Do earns the learner a star, and an earned star is kept.
3. In a course, each Can-Do shows the stars the course asks for, turning gold as they are earned. With all of them, the Can-Do is complete in that course.
4. The app points the learner to their next Can-Do.

## Stars and goal diamonds

- A **star** is the learner's own: one for every 1,000 XP on a Can-Do, with no cap. An earned star is kept, so leaving a session, hiding a word or leaving a course takes none away.
- The 1,000 is one value, shared with the dashboard. A course's "2 stars" is measured in it, so changing it would change what every course asks. No star count means mastery, because nobody knows what mastery is in XP. A Can-Do's words stop paying as each reaches its [cap](analytics-system.instructions.md#growth-and-levels), which slows its stars; its goals pay again on a replay.
- The analytics bar counts the learner's stars in their current language. The count shimmers until known, because a zero would read as no progress.
- In a course, a Can-Do shows the stars the course asks for, gold as earned, and is complete with all of them. One symbol serves the course and the profile, so a learner has one thing to understand. The course page's circles show a number until the Can-Do is complete. No activity has a star.
- A **goal diamond** marks one activity goal: outlined while open, gold once earned. A goal's full value is 50 XP times the level the session is played on: 1x on Easy, 2x on Medium, 3x on Hard ([levels](../../../.github/.github/instructions/activities-by-call.instructions.md#how-to-play-easy-medium-hard)). This is what separates the levels, since a word earns the same on each.
- A goal earned in part pays that part, and the learner keeps it if the session ends there. Goals nudge, like the target vocab: a learner is not asked to finish them all. **Intended — not yet implemented:** today every goal is worth 50 and pays only once fully earned ([.github#1098](https://github.com/pangeachat/.github/issues/1098)).
- Diamonds show in the session's goal header and the start page's role cards. Activity cards and chat rows count no goals; a card shows the activity's XP instead, because a best-session diamond count undersold a replayed activity.
- Teachers asked for stars to mean Can-Dos: a goal count said little about what a student can do.

**Intended — not yet implemented:** today a star is a Can-Do completed in a course at its XP threshold, each course keeps its own XP total for a Can-Do, the analytics bar counts the Can-Dos completed in joined courses, and a completed Can-Do stays complete when the threshold is raised.

## What fills a Can-Do

- A Can-Do has one XP total per learner: every saved session of every activity tied to it, played in any course or none, each counted once. A session adds its [message XP](analytics-system.instructions.md#what-earns-xp), its goals and the practice done in it. Repeat sessions add up, goals included; the per-word XP cap is the only limit on replaying.
- A session counts once it is saved, which finishing does.
- One total means a Can-Do shows the same XP on the course page, the Can-Dos page and the profile.
- A session of an activity tied to more than one Can-Do counts toward the one it was started under, else the first the activity is tied to. It is settled when the session starts, so one session fills one Can-Do.
- Practice outside a session counts toward every Can-Do whose activities' suggested vocab holds the word, even a word the learner never used in a session.
- Every surface splits a Can-Do's XP into Conversation (messages, calls and goals) and Practice, in two golds with a legend. Its detail page also splits it by skill and says how much came from goals. Hearing a message read aloud earns no XP.
- The instructor sets how many stars a Can-Do needs in their course on the [dashboard](../../../.github/.github/instructions/admin-dash.instructions.md#teacher-surfaces-in-the-client); a new course asks for 2. It is how an instructor marks mastery for their own course, and has no effect outside it. Stars have no ceiling, so any Can-Do with an activity can be completed.
- Completion follows the number the course asks for now. Raising it re-judges every learner: a Can-Do without enough stars is incomplete again and shows one more empty star. No earned star is removed.
- The app does not send the dashboard a lower XP while a saved session is still loading, so a teacher never sees a Can-Do drop and come back.
- When a learner has the app open in two places at once, the dashboard keeps the higher XP for an hour, so the two do not overwrite each other's figures back and forth.

## Progress in another language

- XP is kept per target language, so progress shows only for content in the language the learner is learning now. A session counts when it was saved under that language. A course with no language recorded counts.
- A course in another language shows "Switch to {language}" in place of its progress. Its details and Practice first offer [the switch](language-switching.instructions.md#where-a-switch-is-offered), then carry on.
- A course in the learner's base language cannot be switched to: it says so and shows no Practice.

## The next Can-Do

- In a course with due dates, a learner's next Can-Do is the one [the class is on](course-page.instructions.md#the-can-do-circles), the first still due, until they complete it. Course order alone sent students back to an earlier lesson while their class reviewed for a test.
- Otherwise, including after the last date, a course's next Can-Do is its first incomplete one in course order, so learners catch up on what they missed. A raised number of stars can move it back to an earlier Can-Do. A course with every Can-Do complete has none, because naming one sent a finished learner back to completed work.
- Every surface reads the same answer, so they cannot disagree: the [world map](world-map.instructions.md#priority-matrix)'s ranking, the course page and the [Can-Dos page](activities.instructions.md#the-can-dos-page).
- Today nothing is locked and the order only ranks. Locking is being brought back:

**Intended — not yet implemented:** cities open by due date or by completing a Can-Do ([course progression](../../../.github/.github/instructions/course-spaces.instructions.md#progression)).

<a id="per-course-activity-pinning"></a>

## Which activities a Can-Do shows

- A course with its own Can-Do list shows that list's activities ([content lifecycle](../../../.github/.github/instructions/content-lifecycle.instructions.md#course-spaces)). A course never shows the quest in place of its own list. Not built yet ([pangeachat/client#9828](https://github.com/pangeachat/client/issues/9828)): a course with no list of its own, or one that cannot be read, still shows for each Can-Do the course's pins, else what [its quest entry shows](../../../.github/.github/instructions/quests.instructions.md#each-entry-in-the-can-do-sequence). A course preview shows the course's list.
- Pins or a selection naming none of the Can-Do's activities are ignored, so a Can-Do can always be completed.
- A Can-Do's note is the course list's, or the plan's while the course has no list.
- The course's map shows the same activities. The world map is never filtered by a course's choices.

## Future Work

- Count a session's XP as it is earned, not when the session saves ([client#9698](https://github.com/pangeachat/client/issues/9698)).
