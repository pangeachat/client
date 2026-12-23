---
applyTo: "lib/routes/onboarding/**,lib/routes/registration/**"
description: "What a new user sees and does between signing up and reaching the main app, and where they land afterward."
---

# Onboarding (Client)

## Purpose

Onboarding asks a new user whether they teach or learn, the language they speak, the one they learn or teach, and their CEFR level. A class link or code also joins them to that course, and a teacher with no course can request one.

## The experience

Onboarding is a series of pages:

1. **Profile.** A display name, an optional bio, and an avatar: their own photo, or a preset picked at random until they choose.
2. **Role.** Learner or teacher.
3. **Class code.** Asks for a class code. Someone whose class link, opened before signing up, has joined them skips this page.
4. **Languages.** The language they learn or teach, and the one they already speak, which starts on the device's language. The two must differ. Skipped when a joined course supplies them.
5. **Level.** Their CEFR level, or the level they teach. Skipped when a joined course supplies it.
6. **Course:**
   - Someone who joined a course sees a welcome page for it, which says when its teachers [can see their progress](../../../.github/.github/instructions/course-analytics-access.instructions.md).
   - A teacher in no course can request a course built on their textbook, or skip.
7. **Trial.** For an account inside its [trial window](subscriptions.instructions.md#trial-window) with no Pro already and no seat invitation waiting, a last page says their free trial is running and needs no credit card. It shows once. An account given Pro sees [its notice](subscriptions.instructions.md#managing-a-subscription) here instead.

They land in their course if they joined one; otherwise on the world map, where the first tutorial starts.

Each page, setup and a teacher's language question included, names the signed-in account and offers to log out, since the teacher dashboard can [sign the app in](../../../admin-dash/.github/instructions/login-auth.instructions.md) for them.

## Behavior

### What onboarding reads and saves

The pages start from the account's saved choices, and save each page's choices as the person moves forward. A class code is kept on this device ([joining-courses](joining-courses.instructions.md#route-2--class-code)), and a course request goes to our servers.

When a save fails, the page shows the error and stays until Next works; offline, it asks them to retry online. The class-code and course request pages can be skipped. On the profile, role, level and trial pages, a failed save does not stop the person (a [refused name](../../../synapse-pangea-chat/.github/instructions/name-checks.instructions.md) does), and the role is saved again with their languages.

An unfinished run resumes the next time the app opens, on the first page whose choices are not saved, with the earlier pages behind Back. Choices not saved to the account are lost: a teacher sees the course request again, and someone who joined a course lands on the map. If the finish cannot be saved, the person still enters the app, and onboarding resumes next time.

A signed-in account goes to setup until it has an L2 and no unfinished run, or is a teacher past setup; after that, a setup page it reopens, as with Back, sends it into the app.

### Setup

Before the profile page, a loading page adds a creation date to the account if it has none, and requests the user’s free trial if eligible. If the date cannot be saved, it offers to try again or to log out.

A teacher skips onboarding: a course admin, like an account made on the teacher dashboard, or one that chose the teacher role in an earlier run. Setup saves the teacher role if the account has none. If all their courses teach one language other than their L1, which is the device's language unless the account has one, it also saves that L2, the course's level and that L1.

Otherwise the app asks over the map which language they teach, starting on their most recently active course's, and their L1 too if they pick it. The question cannot be closed, and the first tutorial waits for it.

### Joining a course during onboarding

Onboarding takes the user's L2 and CEFR level from the joined course's content, and their L1 from the device. When the content fails to load, the L2 comes from the course's own record, the level page is shown, and the welcome page leaves out the course's details. Either way, if the course records no L2 or teaches the device's language, the languages and level pages are shown.

### The course request

A teacher gives their name, institution, and textbook or curriculum. Submitting it files the same request as the [website's educator form](../../../website/.github/instructions/course-request.instructions.md).

## Open questions

- Can the choreographer allow a user's L1 and L2 to match?

## Future work

- Keep choices on the device when a save fails offline, and save them once back online.
- Offer a learner with no class code or link a public course for their L2, as [where a learner lands](../../../.github/.github/instructions/course-spaces.instructions.md#where-a-learner-lands) describes.
