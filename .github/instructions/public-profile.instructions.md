---
applyTo: "lib/features/user/public_profile_model.dart, lib/features/user/analytics_profile_model.dart, lib/features/user/user_controller.dart, lib/routes/profile/user_home_page.dart, lib/routes/profile/complete_profile_tile.dart, lib/widgets/users/about_me_display.dart, lib/widgets/users/country_display.dart, lib/widgets/users/level_display_name.dart, lib/features/analytics_access/join_room_analytics_access_extension.dart"
description: "What a learner's public profile holds, when the app publishes it from their settings and progress, and who can read it."
---

# Public profile

A learner's public profile is the part of their account that other people can read: their level, stars and banked goal total in each language, their current languages, and their country and bio. It exists so other people can see a learner's level, country and bio when they tap the learner's name or find them in a search, without reading their private [profile](profile.instructions.md) settings. The app publishes it from those settings and from the learner's progress.

## What it holds

It is kept on the learner's Matrix user profile, in its `pangea.analytics_profile` field.

- **Per language** (`analytics`): their level (`level`), the XP offset that keeps a level they have seen from dropping (`xp_offset`, [analytics-system.instructions.md](analytics-system.instructions.md#growth-and-levels)), their stars (`can_do_stars`), their banked goal total (`stars`, a name kept from when a goal was drawn as a star), and the id of that language's analytics room (`analytics_room_id`).
- **Their current target and base language** (`target_language`, `source_language`).
- **Country and bio** (`country`, `about`).

## How it stays in sync

The public profile is a copy, so the learner's own numbers come from their device, and the published copy can lag behind them.

- **INVARIANT: NEVER publish a profile under an account other than the one it was loaded for.**
- **Country and bio** are copied on every settings change, exactly: clearing one removes it.
- **Level** is published for a language whenever the app recomputes its XP: when the learner earns XP in it, when analytics this device had not seen arrive (from another device, or while catching up at startup), when the learner switches to it, and when they hide or restore a word. Startup also publishes the current language's level, worked out on this device, when the published copy has no level data. A level left wrong by an earlier bug stays wrong until one of these happens, a gap accepted deliberately. A level belongs to the language as a whole: every regional variant of French shares French's one level, shown on French's row only, since a level beside each variant would read as separate progress the learner does not have.
- **Stars** are the learner's [stars](../../../.github/.github/instructions/can-do-progress.instructions.md#stars) in the language. The count only rises, because an earned star is kept.
- **The banked goal total** counts activity goals, drawn as a goal diamond ([quests.instructions.md](quests.instructions.md#stars-and-goal-diamonds)): each activity's best saved run, in the language it was played in. It spans every course, because what a course total means depends on the course. It is republished for the language being studied; the others stay as they are until the learner studies them again. It only rises, so a count that comes out low on one device leaves it as it was. It also keeps the goals from a session room the learner has left, so classmates can see more than the learner's own count. That is accepted, because those goals were earned.

## Who can read it

The homeserver serves the whole public profile to anyone who asks, signed in or not and whether or not they share a room with the learner: their level, stars and banked goal total in each language, their country and bio, their current languages and their analytics room ids. The level shown is the one computed from their activity; the self-reported level stays private.

## Asking for a photo and a bio

A face and a bio help partners tell learners apart and give them something to talk about, so the app asks for both. Onboarding's [profile page](onboarding.instructions.md#the-experience) puts adding their own photo first, with a tip on choosing one they are happy for classmates to see, and suggests topics for the bio. Until a learner has their own photo and a bio, their own profile page shows a reminder that opens the missing one. A [managed student](../../../.github/.github/instructions/managed-accounts.instructions.md#what-the-course-admin-controls), often a child, is not reminded; the sign-up page still offers a photo and a bio, as it does to everyone.

## Open questions

- **Who can read the public profile.** The homeserver serves it to anyone, signed in or not, analytics room ids included. Should reads be limited to people who share a room with the learner?
- **The startup level publish.** The published copy counts as having no level data when it lacks the learner's base or target language, even if levels are already published, so the startup publish can replace a real level with one from this device, which may have incomplete data. Should it publish only when that language truly has no level?
