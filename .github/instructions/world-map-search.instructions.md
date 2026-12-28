---
applyTo: "lib/routes/world/world_map_filter*,lib/routes/world/world_map_search_overlay.dart,lib/routes/world/mobile_search_bar.dart,lib/routes/world/world_map_mobile_filters.dart,lib/routes/world/world_map_empty_view_card.dart,lib/routes/world/world_map_level_fallback_notice.dart,lib/routes/world/pin_semantics_layer.dart"
description: "World map search and filters: what search matches, the three filters and their defaults, what an empty map says, the fallback for a level with no content, and keyboard access to the pins."
---

# World Map Search and Filters

Search and three filters let a learner narrow the [world map](world-map.instructions.md) to what they want, and an empty map says why it is empty and offers the way out. This doc also covers reaching the map's pins by keyboard.

## Search

- Text matches an activity's title, description and Can-Do as the learner types, in their display language, and narrows the pins. On a wide screen it also lists the top-ranked results, and choosing one flies there and opens it. On a phone the pins are the results.
- Search covers everything loaded, not only what is in view, so a result can be off screen ([Scale boundary](world-map-ranking.instructions.md#scale-boundary)).
- Search and filters belong to the world map. A course or a preview has neither, because the search bar is part of what tells the world map from a scoped one ([#8736](https://github.com/pangeachat/client/issues/8736)). Filters set on the world map still apply there, so the empty-map card stays on a wide screen as the way out.
- While an activity is open on a wide screen the search hides, because the filters read as the activity's settings. It also hides when panels leave too little map for a usable bar.
- Touching the map closes the phone keyboard.

An empty map shows one card with one diagnosis and its remedy:

| What is wrong | Remedy |
| --- | --- |
| Matches exist outside the view | Zoom out to the whole world |
| The filters exclude every match | Clear the filters |
| The search matches nothing loaded | none |
| Nothing here and no search | Zoom out |

Zoom out greys at the zoom limit; it does not disappear. On a phone, where the whole world does not fit, it goes to the view that shows the most matching activities.

## Filters

- Two filters are always on: the view, and the target language from the learner's settings. There is no language filter, because a learner only wants content in the language they study.
- Three filters sit under the search bar, each one choice at a time and each starting at All: **Level** (one CEFR level), **Party size** (2 to 5, the activity's exact role count; 2 is the solo choice, with the bot) and **Status** (available, ongoing, open to join, waiting, completed).
- The map narrows nothing until asked, preferring breadth, and company over solo play. Changing level in settings does not set the Level filter.
- A reset appears once any filter is set and clears them all. Changing target language clears the search and the filters.

### Empty levels fall back to the nearest one with content

- Every level stays offered. Choosing one with no content shows the nearest level that has some, the lower on a tie, because easier content is the safer stand-in.
- A notice names the level shown; the filter keeps reading the level chosen. A silent switch would hide the gap, and dropping empty levels would strand a learner whose own level is one of them ([#8401](https://github.com/pangeachat/client/issues/8401)).
- The notice gives way to the empty-map card.
- The real fix is content. The learner's level is reported to [analytics](google-analytics.instructions.md), so each level's audience can be sized before content is commissioned.

## Keyboard access

Pins are drawn on a canvas, so their keyboard and screen-reader access is authored ([accessibility](accessibility.instructions.md)).

- The map's pins are [one Tab stop](accessibility.instructions.md#one-tab-stop-per-list). Arrow keys move through the drawn pins in ranked order: cards, mid pins, then dots.
- Enter or Space is a tap. Esc steps back to the group.
- The focused pin wears the two-tone [focus ring](accessibility.instructions.md#focus-rings).
- A pin's name says what it shows: the activity, its language and level, a live session's seats, its state, a ping, and a finished activity's XP.
- The wide search results take arrow keys and Enter.

## Future work

- Filters for theme and interests, and multiple target languages.
