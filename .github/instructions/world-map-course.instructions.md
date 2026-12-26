---
applyTo: "lib/routes/world/course_context_bar.dart,lib/routes/world/joined_objective_cache.dart,lib/routes/world/map_context.dart"
description: "A course's map: which of a joined course's activities the scoped world map shows, and the bar that names the course while its panel is collapsed."
---

# A Course's Map

Choosing a course scopes the [world map](world-map.instructions.md) to that course. This doc covers which of the course's activities the scoped map shows, and the bar that names the course while its panel is collapsed.

## The Can-Do on show

A joined course's map shows only the Can-Do on show: the one the learner picked in the [Can-Do circles](course-page.instructions.md#the-can-do-circles), else the course's next Can-Do. Nothing from another Can-Do appears, not a coursemate's open session and not the learner's own unfinished one. A picked Can-Do the course no longer has falls back to the next one, so the map and the circles agree.

This trades some joinable sessions out of view for a map that matches what the learner is working on. A coursemate's ping in another Can-Do puts a bell on its circle, and the learner's own sessions stay in Chats and on that Can-Do's card. A preview and the world map are not narrowed this way.

## The course context bar

On a wide screen a collapsed course panel is a bar: the course's name, its share and focus buttons, its Can-Do circles and a chevron. It exists so a scoped map always says which course scopes it; without it a learner started a course activity believing they were on the world map ([#8736](https://github.com/pangeachat/client/issues/8736)).

- It cannot be closed. Only World ends the course scope ([routing](routing.instructions.md#the-course-context)).
- Tapping the bar opens the card, and tapping the card's header collapses it. The card grows out of the bar and shrinks back, and the header does not move.
- Only the learner collapses the card; screen width never does.
- The bar draws only when nothing else is open on the left. With another panel open the scoped map names no course, an accepted cost: the rail and the card name it.
- A phone has no bar. The course panel rests at its peek there and shows the same header.
