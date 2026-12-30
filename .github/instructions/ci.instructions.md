---
applyTo: "**/.github/workflows/**"
description: "What must pass before a client change merges, when the native apps are built, and how a build is numbered and identified in Settings, the stores and Sentry."
---

# CI (client)

CI is the set of automatic checks and builds that run on every client change. It exists to catch a broken change before it reaches `main`, without making people wait long to merge, and to make every build we ship traceable to its code.

The reasons behind each job, cache and step are in comments in the workflow files. Measurements from the caching work are in pangeachat/client#6781.

## What gates a merge

A PR merges when these required checks pass:

| Check | What it covers |
|---|---|
| `code_tests` | Formatting, import order, licenses, static analysis and the whole Dart test suite. It passes only if both `code_lint` and `code_test_shards` do. |
| `accessibility_floor_check` | Icon buttons, floating action buttons and images in the source have an accessible name, or are marked decorative. It is a minimum, not a full accessibility check. See [accessibility.instructions.md](accessibility.instructions.md). |

- **Web build:** `build_debug_web` runs on every PR and shows red when it breaks, but does not block. It is among the slowest jobs, and requiring it would slow every merge, including doc-only ones. `e2e_locator_check` is also visible and not required.
- **Android and iOS builds:** these run after a merge to `main`. A native break is found soon after it lands, without paying for a native build on every push to a PR.
- **Up-to-date branches:** a PR does not have to be rebased on the latest `main`. At our merge rate, that would mean a rebase and another wait for nearly every PR.
- **Admin override:** a repo admin can merge past a failing check. It leaves no record per merge, so it is for unblocking the team, not routine use.

The test suite is split across four machines to shorten the wait. Our GitHub plan runs 20 jobs at once across all our repos, so more machines per PR means more queueing for everyone.

## Version, build number and commit

Settings shows the version, the build number and the commit a build was made from. Each answers a different question.

- **Version** (`5.2.0`): which release this is. It is bumped by hand; [deployment.instructions.md](deployment.instructions.md) says when.
- **Build number:** which build is newer. It is stamped when the build is made.
- **Commit:** what code is in the build. **This is what to capture in a bug report**, along with the platform. It is empty on a build made on a developer's machine.

| Platform | Build number in Settings |
|---|---|
| Web | the UTC build time, `YYMMDDHHmm`, the same on staging and production |
| Android, iOS | a date code, `YYMMDDnn`: `26081103` is the third build on 2026-08-11 |

- **One date code serves both stores.** Google and Apple each require a number that rises with every upload. We use the date code, or one more than the latest test build in that store (Google's internal track, Apple's TestFlight), whichever is higher.
- **Sentry gets one stamp from every platform.** Each staging and production build reports its UTC build time, `YYMMDDHHmm`, to Sentry as its build number. Sentry orders web and mobile builds together, so they must share one clock, or a returning error can stay closed. On web this is also the number in Settings. The stores keep their own number, because this one is over Google's limit.
- **Update prompts are meant to go by version, not build number.** The app still compares build numbers when the versions match, so a server that sent a real build number would trigger prompts. See [client-version-gating.instructions.md](https://github.com/pangeachat/2-step-choreographer/blob/main/.github/instructions/client-version-gating.instructions.md).

## Changing CI

- **A required check has to report on every PR.** GitHub waits forever for a required check that a path filter kept from starting, and counts a skipped job as passed. So a required job runs on every PR and is not path-filtered, and the native builds stay not required. To run a job only sometimes, put an `if:` on the job.
- **Required checks are named in GitHub's branch protection settings, not in this repo.** Renaming a required job means changing both together, or PRs wait on a check that no longer exists.
- **Measure a step before speeding it up.** We once spent two rounds of work on a cache for a 2-second step, while the step beside it took four minutes.
