---
applyTo: "lib/features/quests/**,lib/features/course_plans/**"
description: "What a learner sees of their progress through a course's Can-Dos: stars and goal diamonds, what earns XP toward a Can-Do, progress in another language, the next Can-Do, and which activities a Can-Do shows."
---

# Can-Do Progress

How a learner's progress through a course's Can-Dos is counted and shown. Org docs own what a [quest](../../../.github/.github/instructions/quests.instructions.md) and a [Can-Do](../../../.github/.github/instructions/can-do-statements.instructions.md) are and how a class [moves through a course](../../../.github/.github/instructions/course-spaces.instructions.md#progression). The circles and Can-Do card are in [course page](course-page.instructions.md), activity cards in [activities](activities.instructions.md#activity-cards).

## The experience

1. Each Can-Do in a course shows the learner's progress toward the course's XP threshold as a percent.
2. Playing its activities and practising its words earn XP. At 100% the Can-Do is complete in that course.
3. Every 2,000 XP on a Can-Do also earns a star on the learner's profile, which is never lost.
4. The app points the learner to their next Can-Do.

## Stars and goal diamonds

- A **star** belongs to the learner's profile, not to a course: one for every 2,000 XP on a Can-Do, about three activities played on Easy, with no cap. No instructor's threshold touches a star, and a star is never lost.
- The 2,000 is one value we expect to tune. No star count means mastery, because nobody knows what mastery is in XP. A Can-Do's words stop paying as each reaches its [cap](analytics-system.instructions.md#growth-and-levels), so its stars slow down without a limit being set.
- The analytics bar counts the learner's stars in their current language. The count shimmers until known, because a zero would read as no progress.
- In a course, a Can-Do shows its percent and a complete mark at 100%, not a star. The course page's circles show a number until the Can-Do is complete. No activity has a star.
- A **goal diamond** marks one activity goal: outlined while open, gold once earned. A goal is worth more the less support the session was played with: 50 XP on Easy, 100 on Medium and 150 on Hard ([levels](../../../.github/.github/instructions/activities-by-call.instructions.md#how-to-play-easy-medium-hard)). This is what separates the levels, since a word earns the same on each. **Intended — not yet implemented:** today every goal is worth 50.
- Diamonds show in the session's goal header and the start page's role cards. Activity cards and chat rows count no goals; a card shows the activity's XP instead, because a best-session diamond count undersold a replayed activity.
- Teachers asked for stars to mean Can-Dos: a goal count said little about what a student can do.

**Intended — not yet implemented:** today the star is a course's completion mark, the analytics bar counts the Can-Dos completed in joined courses, and a completed Can-Do stays complete when the threshold is raised.

## What fills a Can-Do

- Each activity the course lists for it adds the XP of the learner's saved sessions: [message XP](analytics-system.instructions.md#what-earns-xp), each goal at its level's value, and practice done in the session. Repeat sessions add up, goals included; the per-word XP cap is the only limit on replaying.
- A session counts once it is saved, which finishing does.
- A saved session counts in whichever course it was played, or none, so an activity's card, its Can-Do's meter and its start page show one number.
- Totals are per course: two courses can give one Can-Do different activities, and each sums only its own.
- A profile star counts across courses: every saved session of the Can-Do's activities in the learner's language, in any course or none, each counted once, plus practice on its words.
- Practice outside a session counts toward every Can-Do whose activities' suggested vocab holds the word, even a word the learner never used in a session.
- Every surface splits a Can-Do's XP into Conversation (messages, calls and goals) and Practice, in two golds with a legend. Its detail page also splits it by skill and says how much came from goals. Hearing a message read aloud earns no XP.
- The instructor sets the threshold on the [dashboard](../../../.github/.github/instructions/admin-dash.instructions.md#teacher-surfaces-in-the-client); the default is 1,000 XP. It is how an instructor marks mastery for their own course, and has no effect outside it. XP has no ceiling, so any Can-Do with an activity can be completed.
- Completion is judged against the course's current threshold. Raising it re-judges every learner: a Can-Do whose XP no longer meets it is incomplete again and shows its percent toward the new threshold.
- The app does not send the dashboard a lower XP while a saved session is still loading, so a teacher never sees a Can-Do drop and come back.
- When a learner has the app open in two places at once, the dashboard keeps the higher XP for an hour, so the two do not overwrite each other's figures back and forth.

## Progress in another language

- XP is kept per target language, so progress shows only for content in the language the learner is learning now. A session counts when it was saved under that language. A course with no language recorded counts.
- A course in another language shows "Switch to {language}" in place of its progress. Its details and Practice first offer [the switch](language-switching.instructions.md#where-a-switch-is-offered), then carry on.
- A course in the learner's base language cannot be switched to: it says so and shows no Practice.

## The next Can-Do

- In a course with due dates, a learner's next Can-Do is the one [the class is on](course-page.instructions.md#the-can-do-circles), the first still due, until they complete it. Course order alone sent students back to an earlier lesson while their class reviewed for a test.
- Otherwise, including after the last date, a course's next Can-Do is its first incomplete one in course order, so learners catch up on what they missed. A raised threshold can move it back to an earlier Can-Do. A course with every Can-Do complete has none, because naming one sent a finished learner back to completed work.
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
