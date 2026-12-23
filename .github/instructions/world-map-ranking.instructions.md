---
applyTo: "lib/routes/world/world_map_ranking.dart,lib/routes/world/world_map_signals.dart,lib/routes/world/world_map_pin_budget.dart,lib/features/quests/repo/activity_map_repo.dart"
description: "World map ranking: the one score that decides which activities get the cards and mid pins, and the server read that decides which activities load."
---

# World Map Ranking

The [world map](world-map.instructions.md) holds more activities than a screen shows well. One score decides which activities get the cards and mid pins and which [pins](world-map-pins.instructions.md) draw, and one server read decides which activities load. This doc covers both.

## Priority matrix

One score ranks every activity. Score never hides or locks anything; it decides who gets the cards and mid pins, and which pins draw when more are loaded than the screen holds.

| Term | Weight | When |
| --- | --- | --- |
| Joinable | +3 | an open session the learner can join |
| Ongoing | +2.4 started, +1.6 waiting | a session the learner is in |
| Next Can-Do | 0 to +2 | highest for an activity on a joined course's [next Can-Do](quests.instructions.md#the-next-can-do), fading for later ones, nothing for completed ones; adds up across courses to the cap |
| Ratings | −2 to +2 | the share of thumbs up; unrated activities take the top, so new content is not penalised |
| Pinged | +0.6 | the host is gathering players |
| Recency | 0 to +0.3 | newest first, fading over a day |
| Completed | −0.5 | every goal earned, so finished work stays on the map without taking the next thing's place |
| Dismissed | −0.5 | its card was [closed](world-map-pins.instructions.md#closing-a-card) in the last ten minutes |
| First map | −2 | a learner who has finished nothing, on the world map, for an activity with three or more roles and no live session |

- Joinable carries the largest weight, because joining someone is more social and easier than starting alone.
- At most one of joinable and ongoing applies. The gap between them sets how far the map favours joining others over resuming.
- The first-map term exists because a new learner alone cannot start an activity the bot cannot fill. It never applies in a course, whose author chose its activities.
- Ratings only reorder. They show on the activity's page, not on pins.
- Any activity can be a card except a finished one with nothing live. Live sessions score highest and take the cards first; the rest go to the best available activities, so a new learner never sees a map of bare dots.
- Pins fill by score from the heaviest weight down. The cards are never all from one course or Can-Do, and when more activities tie for a card than there are cards, the cards rotate every few seconds.
- A few places are held for finished activities, so the trail is not crowded out.
- A tapped pin takes a card from the lowest-scored one.
- The weights are hand-set and tuned by watching the map; there is not yet the data to learn them.
- The same score orders the [course page's activity row](course-page.instructions.md#the-activity-row).

## Scale boundary

- The map loads through one server read, which ranks the learner's target language by quality score and fills its cap of 200 from the camera outward: the activities in view, then a margin around it, then the best of the rest of the language. Nothing is hidden by score, so a low-scored activity still loads when the learner moves to it or when few better ones are near (Will, 2026-11-19). The answer travels compressed so the map stays fast.
- Filling the cap with the best of the rest is what keeps off-view search and the zoom-out remedy working. An off-view activity outside the loaded set reads as no match until the camera nears it; a text search on the server would close that gap.
- The Level filter is applied in the app after the cap, so in a large language at a wide zoom an activity at the chosen level can sit past it. The app sending the chosen level as a ranking preference is the next step ([scaling-watchlist](../../../.github/.github/instructions/scaling-watchlist.instructions.md)).
- When more activities match than the cap returns, the map says that more exist.
- Past the screen's pin count, activities are not drawn. They are never clustered.
