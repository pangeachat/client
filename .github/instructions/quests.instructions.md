---
applyTo: "lib/features/quests/**,lib/features/course_plans/**"
description: "What a learner sees of their progress through a course's Can-Dos: stars and goal diamonds, a Can-Do's XP, progress in another language, the next Can-Do, and which activities a Can-Do shows."
---

# Can-Do progress in the app

How a learner's progress through a course's Can-Dos is shown. The org [Can-Do progress](../../../.github/.github/instructions/can-do-progress.instructions.md) doc owns how it is counted: what a star is, what fills a Can-Do, what a goal pays and when a Can-Do is complete in a course. Org docs also own what a [quest](../../../.github/.github/instructions/quests.instructions.md) and a [Can-Do](../../../.github/.github/instructions/can-do-statements.instructions.md) are and how a class [moves through a course](../../../.github/.github/instructions/course-spaces.instructions.md#progression). Which Can-Do a course shows is in [course page](course-page.instructions.md), activity cards in [activities](activities.instructions.md#activity-cards).

## The experience

1. Playing a Can-Do's activities and practising its words earn XP.
2. Every 1,000 XP on a Can-Do earns the learner a star, and an earned star is kept.
3. In a course, each Can-Do shows the learner's progress toward the XP the course asks for. With that XP, the Can-Do is complete in that course.
4. The app points the learner to their next Can-Do.

## Stars and goal diamonds

- The analytics bar counts the learner's stars in their current language. The count shimmers until known, because a zero would read as no progress.
- In a course, a Can-Do shows progress toward the XP the course asks for. No activity has a star.
- On the learner's own Can-Dos page, a Can-Do shows progress toward its next star and is never marked complete, because the same Can-Do can be in several courses.
- A **goal diamond** marks one activity goal: grey while open, filling with gold as the learner works toward it, all gold once earned.
- Diamonds show while a learner plays, in the session's goal header and the start page's role cards. Anywhere else, a session or an activity shows the XP it earned and counts no goals. Goals are suggested, like the target vocab, so a session that leaves some open is not a failed one, and a best-session diamond count undersold a replayed activity.

**Intended — not yet implemented:** today the Can-Dos page's session rows and course member cards still count goals.

<a id="what-fills-a-can-do"></a>

## A Can-Do's XP

- One total means a Can-Do shows the same XP on the course page, the Can-Dos page and the profile.
- A Can-Do's XP is shown in two parts, Conversation (messages, calls and goals) and Practice.

## Progress in another language

- XP is kept per target language, so XP is earned only for content in the language the learner is learning now. A session counts when it is in that language. A course with no language recorded counts.
- A course in another language shows the progress last saved for it, so a learner sees their course progress without switching language. Its details and Practice first offer [the switch](language-switching.instructions.md#where-a-switch-is-offered), then carry on.
- A course in the learner's base language cannot be switched to: it says so and shows no Practice.
- A course's admin can move it to a plan in another language until a student joins. After that, Change course offers plans in the course's own language, because the students' progress in the course would no longer show on most of its pages.

## The next Can-Do

- In a course with due dates, a learner's next Can-Do is the one [the class is on](course-page.instructions.md#the-can-do-on-show), the first still due, until they complete it. Course order alone sent students back to an earlier lesson while their class reviewed for a test.
- Otherwise, including after the last date, a course's next Can-Do is its first incomplete one in course order, so learners catch up on what they missed. A raised XP requirement can move it back to an earlier Can-Do. A course with every Can-Do complete has none, because naming one sent a finished learner back to completed work.
- Every surface reads the same answer, so they cannot disagree: the [world map](world-map.instructions.md#priority-matrix)'s ranking, the course page and the [Can-Dos page](activities.instructions.md#the-can-dos-page).

<a id="per-course-activity-pinning"></a>

## Which activities a Can-Do shows

- A course shows its own Can-Do list's activities ([content lifecycle](../../../.github/.github/instructions/content-lifecycle.instructions.md#course-spaces)). A course with no list it can read shows no Can-Dos and says so. When the server confirms the course has no list, an admin is asked to confirm the course's quest, which builds one. A list that exists and cannot be read is left alone, and one saved by a newer version of the app says to update the app. A course preview shows the course's list.
- A list naming none of a Can-Do's activities shows what [its quest entry shows](../../../.github/.github/instructions/quests.instructions.md#each-entry-in-the-can-do-sequence), so a Can-Do can always be completed.
- A Can-Do's note is the course list's.
- The course's map shows the same activities. The world map is never filtered by a course's choices.
