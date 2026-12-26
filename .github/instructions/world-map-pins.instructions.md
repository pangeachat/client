---
applyTo: "lib/routes/world/world_map_pin*,lib/routes/world/world_map_*_dot.dart,lib/routes/world/*markers_layer.dart,lib/routes/world/world_map_activity_card.dart,lib/routes/world/world_map_large_card.dart,lib/routes/world/world_map_card_dismiss_button.dart,lib/routes/world/world_map_selection.dart,lib/routes/world/world_map_dismissals.dart"
description: "World map pins: the dot, mid pin and card, what a pin's colour and icon say about its activity, played stamps, and what a tap or a card's X does."
---

# World Map Pins

Every activity on the [world map](world-map.instructions.md) is a pin. This doc covers a pin's three sizes, what its colour and icon say about the activity, and what a tap or a card's X does. Which activities get the heavier pins is [ranking](world-map-ranking.instructions.md).

## Small, mid and large pins

The visible map's width, the screen minus open panels, sets how many pins draw and how many of each weight. As it narrows the heavy weights empty first: no cards, then no mid pins, then only dots. A course collapsed to its [bar](world-map-course.instructions.md#the-course-context-bar) does not count as an open panel. The counts are tuned in [one file](../../lib/routes/world/world_map_pin_budget.dart).

- **Dot:** a small plain dot. Dots draw one by one and may overlap; the map never groups pins into a count bubble.
- **Mid pin:** the state's icon, with the seat count while a session fills. An available activity shows its mode's icon. No label.
- **Large card:** the activity's own [card](activities.instructions.md#activity-cards) on a tail pointing at its place, with its state as a frame and a pill, a title in the learner's display language, and an X.
- Cards never overlap, run off the screen or sit under a panel, and mid pins never stack or hide under a card. One that does not fit drops to a lighter pin. Lighter pins draw under heavier ones.
- Pins hold still while the camera moves and update when it settles.

## Pin state

A pin has one state, the first that applies. Colour and icon carry it together, never colour alone; the colours are [design tokens](design-tokens.instructions.md).

| State | Look | Meaning |
| --- | --- | --- |
| Ongoing | purple; an hourglass and seat count while waiting, a chat icon once started | the learner holds a role in a session they have not finished |
| Joinable | green; an open door and seat count | someone else's [open session](world-map.instructions.md#open-sessions) |
| Played | the gold [played stamp](#played-stamps) | the learner finished it and nothing is live |
| Available | light purple; the mode's icon | playable, nothing live, not yet finished |

- Available is the quietest colour in both themes. On the dark map it is a deep muted purple, because the pale one made the least urgent state the loudest mark.
- A bell marks an open session whose host [pinged the course](activities.instructions.md). The map finds pings by reading recent course messages, a best effort to judge before building a lasting signal. It clears the course's unread badge once the ping shows, because the pin is where the learner sees it.

## Understaffed pins

The bot fills one role, so an activity needs one person fewer than its roles. An available activity the course cannot yet fill draws at half opacity, as a dot, mid pin or card, and still opens as normal. Only available pins dim: a live session proves people are present.

## Played stamps

Finished activities leave a trail of gold stamps around the world.

- Finished means XP from a saved session in the learner's current language, the rule every [completed stamp](activities.instructions.md#activity-cards) follows. It does not mean every goal earned: the trail records what the learner did.
- With nothing live, the stamp is the activity's pin, reduced at dot size to a gold ring round a check. It never becomes a card.
- With a live session, the pin shows the live state. Its card wears the stamp and the learner's XP; its mid pin and dot carry no played mark.
- Pins and cards show XP, never a goal count ([Can-Do progress](quests.instructions.md#stars-and-goal-diamonds)). A discussion never takes the stamp.

## Tapping a pin

- One tap opens the activity's page, beside the map on a wide screen and as a low sheet on a phone with the pin visible above it. There is no hover or preview step.
- The pin becomes its card in place where the width allows, darkened slightly with a glow in its colour, so the learner can tell which activity is open.
- The focus survives pans and zooms. Closing the page, tapping another pin or the card's X ends it; tapping empty map does not.
- On a phone the map stays live around the sheet, so the learner moves from pin to pin without closing anything.

## Closing a card

A card's X demotes it to a lighter pin and never removes it. For ten minutes the activity ranks lower and cannot be a card, even when tapped; then it competes again, so an X never buries an activity for good. On the open activity's card, the X also closes its page.
