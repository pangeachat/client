---
applyTo: "lib/routes/chat/chat_details/space_details_content.dart,lib/routes/chat/chat_details/course_overview/**,lib/routes/courses/course_objectives/**"
description: "What a learner sees on a course's page: which Can-Do is on show, its activity row, the full course plan, the Chats section, the section header, the course's credit and its image."
public: true
---

# Course Page

The course page is a course's main view.<!-- private --> The page itself is the source of truth for how it looks; this doc holds its rules and their reasons.<!-- /private --> What its progress counts is [Can-Do progress](quests.instructions.md), and its people section is [Participants](course-participants.instructions.md).

<a id="the-can-do-circles"></a>

## The Can-Do on show

- The page shows one Can-Do at a time: the one the learner picked, else the [next Can-Do](quests.instructions.md#the-next-can-do). The [course's map](world-map.instructions.md#the-can-do-on-show) and the [collapsed course bar](world-map.instructions.md#the-course-context-bar) show the same one. Opening an activity sets it to that activity's Can-Do, so closing the session returns there.
- A Can-Do's star here means it is [complete in this course](../../../.github/.github/instructions/can-do-progress.instructions.md#complete-in-a-course), a different count from the learner's own stars.
- **Class location** is the Can-Do the teacher's due dates put the class on: the first still due, else the last dated one. Today a due date blocks, hides and locks nothing<!-- private -->; locking is being brought back ([course progression](../../../.github/.github/instructions/course-spaces.instructions.md#progression))<!-- /private -->.
- A coursemate's open ping in a Can-Do not on show is still signalled, because the map shows only the Can-Do on show.
- A Can-Do's accessible name carries its state and, until it is complete, its XP, so colour is never the only carrier. Progress still loading never reads as zero.

## The activity row

The row holds every activity of the Can-Do, as [activity cards](activities.instructions.md#activity-cards), in this order:

1. a session the learner is in, whatever its mode, so a started activity is finished before a new one starts;
2. what they can play now: an unfinished activity they can start, or any with a live session;
3. what they have finished;
4. what they can't start yet, dimmed: more roles than the course can fill and no live session to join.

- Within each group the row uses the world map's [priority matrix](world-map.instructions.md#priority-matrix), so the page and the map mostly agree.<!-- private --> The map's first-map, dismissal and recency terms do not apply: the course's author picked its activities, nothing is dismissed here, and the row should not reorder while a learner reads it.<!-- /private -->
- A card whose session the learner is in reopens that session, at its waiting room until the seats fill; any other opens the activity's start page.

## The full course plan

It lists every Can-Do with its activities, because educators asked to read the course's shape; it is not for choosing what to do next. A complete Can-Do's activities stay playable. Each state is said in words, never by colour alone.

## The Chats section

- It shows the course chats the viewer has joined, then chats they can join, two at most, as [the Chats list's own rows](activities.instructions.md#activity-session-chat-list-rows). A student with nothing to show sees no Chats section.
- A course admin sees suggestions to create the Introductions and Announcements chats, and a **New course chat** button with a visible label<!-- private -->: as an icon, teachers in a pilot did not find it and made no group chats<!-- /private -->. It is the only way to create any other course chat, and students never see it.

## The section header

- **See all**, an expand icon, always shows for the course plan and Participants. For Chats and More it shows only when there is more to see. Its accessible name adds the section's title.
<!-- private -->- An action gets a visible label when people miss its icon.<!-- /private -->

## Who made the course

- The page credits the quest's owner, not the room's admins ([who is credited](../../../.github/.github/instructions/quests.instructions.md#who-is-credited)).
- The name and avatar come from the owner's own profile, so a teacher controls their credit.
- The credit is prominent while someone chooses a plan to build a course on, because who made it is part of that choice. On an existing course it sits in More<!-- private -->: the page opens on the teacher's description of their class, and a credit above it read as a banner over their words<!-- /private -->.

## The course's image

A course shows the image its admin set, else its quest's cover, else a letter, the same on every surface. A cover that fails to load is not retried until the app restarts<!-- private -->, because retries added load to an already slow server<!-- /private -->.
