---
applyTo: "lib/features/quests/**,lib/features/course_plans/**"
description: "What a learner sees of their progress through a course's Can-Dos: stars and goal diamonds, a Can-Do's XP, progress in another language, the next Can-Do, and which activities a Can-Do shows."
---

# Can-Do Progress

How a learner's progress through a course's Can-Dos is shown. The org [Can-Do progress](../../../.github/.github/instructions/can-do-progress.instructions.md) doc owns how it is counted: what a star is, what fills a Can-Do, what a goal pays and when a Can-Do is complete in a course. Org docs also own what a [quest](../../../.github/.github/instructions/quests.instructions.md) and a [Can-Do](../../../.github/.github/instructions/can-do-statements.instructions.md) are and how a class [moves through a course](../../../.github/.github/instructions/course-spaces.instructions.md#progression). The circles and Can-Do card are in [course page](course-page.instructions.md), activity cards in [activities](activities.instructions.md#activity-cards).

## The experience

1. Playing a Can-Do's activities and practising its words earn XP.
2. Every 1,000 XP on a Can-Do earns the learner a star, and an earned star is kept.
3. In a course, each Can-Do shows the stars the course asks for, turning gold as they are earned. With all of them, the Can-Do is complete in that course.
4. The app points the learner to their next Can-Do.

## Stars and goal diamonds

- The analytics bar counts the learner's stars in their current language. The count shimmers until known, because a zero would read as no progress.
- In a course, a Can-Do shows the stars the course asks for, gold as earned. One symbol serves the course and the profile, so a learner has one thing to understand. The course page's circles show a number until the Can-Do is complete. No activity has a star.
- When the instructor raises the number, a Can-Do without enough stars shows one more empty star.
- A **goal diamond** marks one activity goal: outlined while open, gold once earned.
- Diamonds show in the session's goal header and the start page's role cards. Activity cards and chat rows count no goals; a card shows the activity's XP instead, because a best-session diamond count undersold a replayed activity.

**Intended — not yet implemented:** today a star marks a Can-Do completed in a course, and the analytics bar counts the Can-Dos completed in joined courses.

<a id="what-fills-a-can-do"></a>

## A Can-Do's XP

- One total means a Can-Do shows the same XP on the course page, the Can-Dos page and the profile.
- Every surface splits a Can-Do's XP into Conversation (messages, calls and goals) and Practice, in two golds with a legend. Its detail page also splits it by skill and says how much came from goals.

## Progress in another language

- XP is kept per target language, so progress shows only for content in the language the learner is learning now. A session counts when it was saved under that language. A course with no language recorded counts.
- A course in another language shows "Switch to {language}" in place of its progress. Its details and Practice first offer [the switch](language-switching.instructions.md#where-a-switch-is-offered), then carry on.
- A course in the learner's base language cannot be switched to: it says so and shows no Practice.

## The next Can-Do

- In a course with due dates, a learner's next Can-Do is the one [the class is on](course-page.instructions.md#the-can-do-circles), the first still due, until they complete it. Course order alone sent students back to an earlier lesson while their class reviewed for a test.
- Otherwise, including after the last date, a course's next Can-Do is its first incomplete one in course order, so learners catch up on what they missed. A raised number of stars can move it back to an earlier Can-Do. A course with every Can-Do complete has none, because naming one sent a finished learner back to completed work.
- Every surface reads the same answer, so they cannot disagree: the [world map](world-map.instructions.md#priority-matrix)'s ranking, the course page and the [Can-Dos page](activities.instructions.md#the-can-dos-page).

<a id="per-course-activity-pinning"></a>

## Which activities a Can-Do shows

- A course with its own Can-Do list shows that list's activities ([content lifecycle](../../../.github/.github/instructions/content-lifecycle.instructions.md#course-spaces)). A course never shows the quest in place of its own list. Not built yet ([pangeachat/client#9828](https://github.com/pangeachat/client/issues/9828)): a course with no list of its own, or one that cannot be read, still shows for each Can-Do the course's pins, else what [its quest entry shows](../../../.github/.github/instructions/quests.instructions.md#each-entry-in-the-can-do-sequence). A course preview shows the course's list.
- Pins or a selection naming none of the Can-Do's activities are ignored, so a Can-Do can always be completed.
- A Can-Do's note is the course list's, or the plan's while the course has no list.
- The course's map shows the same activities. The world map is never filtered by a course's choices.

## Future Work

- Count a session's XP as it is earned, not when the session saves ([client#9698](https://github.com/pangeachat/client/issues/9698)).
