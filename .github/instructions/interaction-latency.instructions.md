---
applyTo: ""
description: "How the app's response times and loading are checked: the developer's check before a PR, and the pass a person makes before each client release."
---

# Interaction Latency (Client)

How quickly the app responds, and what it shows while it waits, follow the shared [UI standard](../../../.github/.github/instructions/ui-standard.instructions.md#loads-well). This doc adds what is specific to the app.

The 10-second rules in [activities](activities.instructions.md) and [session-lifetime](session-lifetime.instructions.md) follow the shared rule that a wait ends. How errors surface is owned by [repos-and-error-handling](repos-and-error-handling.instructions.md).

## Who checks

**The developer**, before the PR, whenever a change affects something a learner taps or waits on. Run the flow in a profile or release build, since debug builds are too slow to judge. Throttle the network to a slow mobile connection and compare against the shared targets.

**A person, once per client release**, on the staging build before it is published ([qa-testing-process](../../../.github/.github/instructions/qa-testing-process.instructions.md#responsiveness-and-sampling)). They use the flows the release changes on web and one phone. They also open the same core pages every release, just after starting the app and on a slow connection: a word, an activity from the map, a chat, a course and the add-course list. Seeing any of the following is a failure, filed as an issue before the release is published:

- a tap with no visible response
- a blank or frozen screen with no loading indicator
- content jumping as it loads
- stutter while scrolling or animating

Two more are filed as issues and do not hold the release, because screens built before the shared standard still show them:

- a spinner where a page's content should be
- content that was just on screen disappearing while it loads again

Testers judge by feel, not with a stopwatch. The millisecond targets are the developer's check.
