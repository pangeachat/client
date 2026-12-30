---
applyTo: ""
description: "Which platforms a client change can break, and so which platforms the developer ticks on an issue whose TO TEST has items for a person."
---

# QA Platform Labeling (Client)

When a client issue's `TO TEST` has items for a person, the developer whose PR closes it ticks **Evaluated** and the platforms in the issue's TESTING PLATFORMS checklist. Ticking is the developer's whole part: when the issue closes, a workflow reads the ticked boxes and adds the `needs <platform> testing` labels. NEVER add those labels yourself. The org [qa-testing-process](../../../.github/.github/instructions/qa-testing-process.instructions.md) owns everything else.

**INVARIANT: every unclear case resolves to more testing.** Tagged `TO TEST` items with a missing or unevaluated checklist get all four labels. NEVER change this so that ambiguity yields fewer labels.

Default to **web alone**, then add only what the change can break:

| If the change touches… | Test on |
|---|---|
| Layout, spacing, responsive breakpoints, fonts, text scaling | Web, iPad, and one phone |
| Touch gestures, scroll physics, keyboard / IME, text input | All four |
| Mic, audio, camera, file picker, OS permissions | All four |
| Push notifications | Android, iOS, iPad |
| Deep links | All four |
| Login, session, local storage or persistence | All four |
| Timers, backgrounding and resuming, offline behavior | All four |
| Paywall display, entitlement gating, billing management UI | All four |
| Native project files, Firebase setup, or a dependency upgrade | All four |
| Any file containing `kIsWeb`, `Platform.is`, or `defaultTargetPlatform` | All four |

One phone covers layout because a phone layout bug reproduces on either. Deep links include web because [routing](routing.instructions.md) makes the URL the source of panel state. Phones pause and close apps in ways a browser tab does not, and each platform has its own native build.

Absence of `kIsWeb` does not prove a change renders the same everywhere: Flutter differs beneath us on font metrics, safe areas, scroll physics and IME. Add a platform outside the table only when you can say what it could break.
