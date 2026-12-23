---
applyTo: "lib/routes/world/**,lib/features/quests/repo/**,lib/features/activity_sessions/**"
description: "World map design — the discovery surface: what appears on it, which open sessions a learner sees and how the camera moves, with links to the docs for its pins, ranking, search and course scope."
---

# World Map

The map is the canvas the whole app sits on; every other surface is a panel over it ([routing](routing.instructions.md)). It is where a learner discovers what to do next and, above all, whom to do it with. Its base tiles are in [world-map-tiles](world-map-tiles.instructions.md), and Google Maps is the reference for how it should feel. Separate docs cover [pins](world-map-pins.instructions.md), [ranking](world-map-ranking.instructions.md), [search and filters](world-map-search.instructions.md) and [a course's map](world-map-course.instructions.md).
## The experience

1. The map opens showing activities in the learner's target language in the area on screen, with no search or filter set.
2. Each activity is a pin. Its colour and icon show whether the learner is in a session, can join one, has finished the activity or can start it ([pin state](world-map-pins.instructions.md#pin-state)). The most relevant few show as cards, more as mid pins and the rest as dots.
3. Open sessions the learner can join rank first, because joining someone is more social and easier than starting alone.
4. One tap on a pin opens the activity.
5. Search and three filters narrow the map. An empty map says why and offers the way out.
6. Choosing a course scopes the map to that course.
7. Finished activities leave a trail of gold stamps around the world.

## What appears on the map

- Located activities and their open sessions. Location belongs to the activity, not to its course or quest ([quests](../../../.github/.github/instructions/quests.instructions.md)).
- Never the whole library: a crowded map discovers nothing, so the map draws a ranked subset sized to the screen.
- A course's map shows only that course's activities, and a course preview scopes the map the same way before joining ([course-preview](course-preview.instructions.md)). The scope changes which activities compete; ranking and display stay the same.
- A [discussion](../../../.github/.github/instructions/activities.instructions.md#mode-discussion) shows on the map of a course whose Can-Dos list it, never on the world map. Its pin's state and the room a tap opens come from the learner's seat in that course's room; without a seat the tap opens its start page. It never reads as an open session to join.

### Open sessions

- A session shows as open to join while it has not started, has a free seat, and someone is in it. The presence test keeps abandoned rooms off the map. The start page uses the same test, so a green pin never leads to a page with no Join.
- A learner sees open sessions in the courses they have joined and sessions they were invited to. Sessions in other courses are out of reach ([Future work](#future-work)).
- Inside a course, only the sessions that course lists count, so a session of the same activity started in another of the learner's courses does not show. The listing is the whole test: a member who leaves the course leaves their session listed. A session the learner was invited to, or opened by link, is never scoped out.
- Open sessions refresh within seconds of a change or a camera move. A session that fills leaves coursemates' maps and course pages without notifying anyone.

## The camera

- The camera moves for an activity, never for a course. Selecting an activity pans its pin into the map the panels leave uncovered, at the current zoom. A course's activities can be scattered, so no single place is right to point at; the pins alone show the new scope. A course preview is the exception and fits the course's activities ([course-preview](course-preview.instructions.md)).
- The focus button on an activity's page and on the course header is the one control that zooms: in on the activity, or to fit the course.
- Opening Chats, Settings or the Courses hub leaves the map as it was. World returns it to the whole world.
- Every screen can zoom out to nearly the whole world. The limit comes from the screen's size, because a fixed limit that suits a desktop strands a phone zoomed in.
- Drag pans; pinch, wheel and the +/- buttons zoom. Pinch and wheel apply at once around the pointer, because easing a direct gesture reads as lag. The buttons glide.

## Open questions

[#9869](https://github.com/pangeachat/client/pull/9869) lists 21 places where the world map docs and the code disagree, each a question for Will.

## Future work

- Open sessions in courses the learner has not joined.
- A signal that a session is still active, so an abandoned one stops scoring as joinable.
- A lasting ping signal, if the best-effort one proves its worth.
- Other content on the map: places, people who opt in, and [world feed](../../../.github/.github/instructions/world-feed.instructions.md) items.
- A played activity's words fanning out from its stamp, built and switched off until its design is revisited.
