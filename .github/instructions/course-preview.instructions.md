---
applyTo: "lib/routes/courses/**,lib/routes/world/course_preview_banner.dart"
description: "The course preview — tapping a course in the add-course lists rests the page low over a map scoped to that course's activities, so seeing the course on the map is the join/create decision surface."
---

# Course Preview

Tapping a course in the add-course lists (browse public / start my own) should sell the decision visually: the map behind the page becomes a preview of that course — its activities as live pins — while the page carries the plan details and the join/create action (#7826).

## What the lists offer

A course is offered in either list only when its quest resolves **and** carries at least one Can-Do. A quest with no Can-Dos has no activities under it, so its card reads "0 activities" and there is nothing behind the card to open: browse used to list these while the preview refused them, which the learner saw as "Oops, something went wrong" (#9088). The same rule was first written for start-my-own alone (#7700) and is now applied once, wherever a course plan is resolved, so neither list can offer a card the preview will reject.

**Browse filters by how a course is joined** (#9358). Under the language filter, the browse list shows three pills: **All** (the default), **Public** (courses anyone can join straight away, join rule `public`) and **Approval required** (courses where the learner asks to join and an admin lets them in, join rule `knock`). "Approval required" is the same name the lock icon on a course tile uses, and the name a teacher picks when setting the course's access ([joining-courses.instructions.md § Course access](joining-courses.instructions.md#course-access)). A published course with any other join rule shows under All only. The pills combine with the language filter and the name search. The catalog does not filter by join rule ([public-courses.instructions.md](../../../synapse-pangea-chat/.github/instructions/public-courses.instructions.md)), so the list filters the pages it fetches and keeps fetching until a load adds a page of matching courses or the catalog runs out. Like the language filter, the choice survives opening a course's preview and coming back.

## The flow

- The **lists open at full height** on narrow — nothing behind them matters yet ([routing.instructions.md](routing.instructions.md), #8659).
- **Tapping a course** pushes the preview. On narrow the sheet drops to a low rest so the map leads (the activity start page's pattern — [activity-start-page.instructions.md](activity-start-page.instructions.md)); it hides the nav rail, never remembers a manual resize, and dragging it down pops back to the list. On wide the whole flow is **one panel**: the add-course hub always folds behind its subpage ([`PanelDef.stacksOnParent`](../../lib/features/navigation/panel_registry.dart)), so the map keeps the width a second panel would claim and the subpage closes with a back arrow to the hub.
- The **map scopes to the previewed course before joining** ([`CoursePreviewMapContext`](../../lib/routes/world/map_context.dart)). The own flow's plan id rides the URL token; the browse flow's resolves once the room summary lands ([`CoursePreviewPlans`](../../lib/routes/world/map_context.dart)), so the browse map re-scopes a beat after the page opens.
- The camera **auto-fits all the course's activities** into the exposed map above/beside the page — the deliberate exception to "the camera never moves for a course" ([world-map.instructions.md](world-map.instructions.md), #7616), because previewing is itself the explicit "show me this course" act.
- A **"Course preview" pill** ([`CoursePreviewBanner`](../../lib/routes/world/course_preview_banner.dart)) floats top-center over the exposed map — the one label for the mode; tapping it re-runs the fit after the learner pans away. The map search bar/overlay hides while the scope holds.
- **Pins are inert**: they still promote and demote through the normal dot/mid/large tiers as the learner pans and zooms — that is the preview — but tapping never opens an activity page, which would navigate away from the join decision.

## The page

[`SelectedCourseView`](../../lib/routes/courses/own/selected_course_view.dart) — shared by the browse preview, the start-my-own selection, and add-course-to-space:

- **Header**: the same course tile the learner tapped in the list (avatar, title, lock icon, member + info chips; no border, since it no longer navigates), with the back button to its left. At the minimized rest the title ellipsizes at one line — a wrapped title can overflow the short sheet; the tile's two-line wrap returns once expanded.
- **Pinned CTA row** at the bottom ([`CourseCtaRow`](../../lib/routes/courses/course_cta_row.dart): a filled lead pill and quieter pills after it): Join, Knock, or Create course. A knock preview shows only the knock primary — class-code entry stays on its own page. On the create-course preview, two rows sit directly above Create course: "Who can join?", which opens the access sheet ([joining-courses.instructions.md § Course access](joining-courses.instructions.md#course-access)), and a "Require analytics access to join" switch, on by default, whose subtitle says what students share. Both are part of the preview's resting height, which is taller for this preview than for browse, so a teacher sees both settings before creating without expanding the page.
- **Scrollable middle**, dropped entirely at the minimized rest (grow-before-scroll): the course description, its admins, and the read-only course plan ([`CourseObjectivesList`](../../lib/routes/courses/course_objectives/course_objectives_view.dart) in preview mode — Can-Dos with activity carousels, no taps; a card the learner earned XP from elsewhere wears its completed stamp).

## After creating (own flow)

The invite step opens at **full height deterministically** — it never inherits a height the learner dragged the list or preview to. Its footer is a stacked CTA column ([`CourseCtaColumn`](../../lib/routes/courses/course_cta_row.dart)) with **both actions primary**: inviting friends and playing with the AI are equally valid ways forward from a fresh course, the same exception to the single-primary rule the activity waiting room makes ([activity-start-page.instructions.md](activity-start-page.instructions.md)). This step has no course settings; access and the analytics requirement are chosen before creating.
