---
applyTo: "**/*test*,**/test/**,**/integration_test/**"
---

# Testing Guide (Client)

Follows the [cross-repo testing strategy](../../../.github/.github/instructions/testing.instructions.md) — see that doc for the bucket framework (unit / integration / smoke / eval / load), conventions, and rationale. This doc covers client-specific details only.

## Stack

> **Run every `flutter` and `dart` command through `fvm` (`fvm flutter test`, `fvm flutter analyze`, `fvm dart format`), not bare, and run `fvm use` first in a fresh worktree.** The repo pins the Flutter SDK in `.fvmrc`. A bare `flutter` or `dart` runs whatever SDK is on your `PATH`: it resolves, compiles and passes against the wrong version, so the failure is a false pass, and it can churn `pubspec.lock`. If that lockfile shows up in your diff, you used the wrong SDK: revert it and re-run under `fvm`.

- **Framework**: `flutter test` (Dart test runner), Playwright Test (web E2E + axe-core a11y)
- **Language**: Dart, TypeScript (Playwright specs)
- **Unit/widget tests**: `test/` directory
- **Integration tests**: `integration_test/` (Flutter, not in CI), `e2e/scripts/` (Playwright, CI via `e2e-tests.yml`)

## File layout

```
test/
  *.dart                        # FluffyChat base tests — leave in place (base layer)
  utils/                        # FluffyChat base test helpers — leave in place
  pangea/                       # All Pangea unit/widget tests — safe to reorganize
    onboarding_tests/           # Example: feature-grouped subdir
    choreo_endpoint_test.dart   # Confirm client and choreo endpoint compatibility
integration_test/
  app_test.dart                 # Flutter integration (Matrix auth flows) — not in CI
e2e/
  scripts/                      # Browser Playwright specs (UI flows)
    login-logout.spec.ts
    a11y.spec.ts
    settings.spec.ts
    analytics.spec.ts
    course-chat-navigation.spec.ts
  auth.setup.ts                 # Login and save state for testing usage
  fixtures.ts                   # Shared browser fixture
  playwright.config.ts
  trigger-map.json              # CI: maps file globs → which specs to run
```

**Adding new browser specs** (`e2e/scripts/`): subdirectories are fine, Playwright recurses. Update `trigger-map.json`.

**Adding new Pangea unit tests**: `test/pangea/`. Feature subdirectories are fine — `flutter test` recurses. Don't add files to `test/` root (FluffyChat base layer; keep Pangea tests under `test/pangea/` so they stay greppable as ours).

## Where choreo/CMS tests live

The PR runner (`flutter test` via `integrate.yaml`) is a plain ubuntu-latest with no choreo credentials and no running server. Nothing in `test/` can make a real network call. Two tiers cover the space:

| Goal | Location | CI gate | Mock mechanism |
|---|---|---|---|
| Client-side logic: request serialization, response parsing, error handling | `test/pangea/` | Every PR | `http.MockClient` in Dart intercepts `Requests.post`/`.get`, returns a canned JSON fixture. No network. |
| End-to-end UI flows that trigger choreo | `e2e/scripts/` | Post-deploy + nightly | Playwright adds `mock: true` to the body of every choreo POST. |

### Endpoint tests — `test/pangea/choreo_endpoint_test.dart`

Unit tests in `choreo_endpoint_test.dart` directly send mock requests to the staging choreographer. Endpoint unit tests confirm compatibility between the sent mock requests and `2-step-choreographer`, and between received responses and their corresponding client `Response` classes.

Every choreographer endpoint accessed by client has an individual unit test. Emulate the structure of existing tests, with endpoint-specific values substituted in as needed. Add optional `mock` members to relevant Request classes, so sent requests always have `mock: true`.

Env vars required (set in the env profile `scripts/use-env.sh` copies to `.env` ([matrix-auth](matrix-auth.instructions.md)), or export before running): 
- `TEST_MATRIX_USERNAME` / `TEST_MATRIX_PASSWORD` — staging test account (same as browser specs)

### Endpoint tests — `synapse_endpoint_test.dart`, `cms_endpoint_test.dart`

Same idea as the choreo endpoint tests, for the other two backends the client calls — they drive the real client call layer (`Requests`, `LanguageRepo`, the `KnockSpaceResponse` model) against a live Synapse / Payload CMS at the `SYNAPSE_URL` / `CMS_API` from `.env`, so the same file runs against the local stack or staging.

The contract that differs from choreo: Synapse and CMS are **internal** services with no paid third-party API, so there is **no `mock: true`** — the calls run for real. Choreo needs the mock seam only because it reaches paid LLMs. These need a reachable server, so they are local-only / not a hard PR gate; tests skip (not fail) when their env vars are absent.

All three endpoint suites resolve their target URLs through one helper, [`endpoint_test_env.dart`](../../test/pangea/endpoint_test_env.dart) (the `.env` layer of `Environment`, minus the GetStorage-backed runtime override), so they always point at the **same** environment. `.env` is a switched copy of an env profile (`scripts/use-env.sh`, [matrix-auth.instructions.md](matrix-auth.instructions.md)), which is what keeps `SYNAPSE_URL` / `CHOREO_API` / `CMS_API` — and the `TEST_MATRIX_*` credentials the suites log in with — aimed at one environment together; a hand-edited mix (one env's homeserver, the other's credentials) makes these suites 403 on login. There's no single base URL because locally the three services use different ports, and on staging and production Synapse has its own `matrix.` host while the choreographer and CMS share `api.`. Pointing the suite at the local stack will surface any endpoint your local choreo/CMS can't serve that staging can — that's the harness working, not a client bug.

`synapse_endpoint_test.dart` also doubles as a local seeding tool: with `TEST_COURSE_CODE` + `SEED_USERS` set in `.env`, its seed test registers (best-effort) and joins several learners to a course via the real `knock_with_code` call, so you can see a multi-user course locally. Creating brand-new accounts still needs the operator path (`register_new_matrix_user`) when open registration is off.

### Contract tests — `test/pangea/synapse_contract/`

Synapse contract tests exercise the exact requests the Pangea client sends to the homeserver — the layer above matrix-dart-sdk, which is tested upstream. A test belongs here iff Pangea changes the bytes on the wire or the request sequence: custom room-creation shapes, `pangea.*` event and account-data types, non-spec content keys (`access_code` in join rules, custom `m.room.create` content), Pangea module endpoints, and multi-request orchestration. Vanilla SDK calls are deliberately out of scope — re-testing SDK plumbing is redundant.

Two mechanisms: raw-endpoint tests (the `synapse_endpoint_test.dart` pattern) for `_synapse/client/pangea/*` module endpoints, and live-SDK tests that instantiate a real `Client`, log in, and call the client's own extension methods — so the wire bytes are exactly what the app sends and no fixture can drift. Writes assert success **plus a server-side state read-back** (a 200 alone hides silent normalization); reads must parse into the client's own model classes; the typed error contracts client code branches on (e.g. `ORG.PANGEA.BANNED_FROM_ROOM`) get named tests.

Same tier and env plumbing as the other endpoint suites (`endpoint_test_env.dart`; local-only, skips without `.env`). **Before any Synapse version bump, this suite must pass against both the current and the target version on the local stack** — that run is a listed precondition in the upgrade's deploy note. The suite assumes the stock local stack: open registration (m.login.dummy), a non-zero `delete_room_purge_delay_seconds`, an on-domain bot account, and — on Synapse ≥1.159 — an `rc_room_creation` override above the suite's room churn; the harness refuses non-localhost targets unless `CONTRACT_SUITE_ALLOW_REMOTE=1`.

## Current State

- **Unit tests**: Dart tests in `test/` and `test/pangea/` — model parsing, schema validation, data transforms, and choreo/synapse/cms endpoint tests.
- **Integration tests**:
  - **Playwright browser** (`e2e/scripts/`): Login flow + axe-core WCAG 2.1 AA. Runs post-deploy, nightly, and on manual dispatch. See [playwright-testing.instructions.md](playwright-testing.instructions.md) and [`e2e/README.md`](../../e2e/README.md).
  - **Flutter** (`integration_test/app_test.dart`): Matrix login/logout/nav only, not in CI, no choreo coverage.
  - **Performance benchmark** (`integration_test/perf/`): frame build and raster times per screen, on real devices. See [Performance benchmark](#performance-benchmark).
- **E2E tests**: Playwright tests in `e2e/` navigate the app along defined flows, using mocked values for paid third-party calls.

## Performance benchmark

This is a Flutter integration-test suite that measures how smoothly the app draws, so a change in performance shows up as a number instead of a hunch (#9231). It runs locally on a real phone or browser, never in CI, because the numbers depend on the hardware.

- **What it measures:** for each scenario, the build and raster time of every frame, reported as p50, p90 and worst, plus the count of frames that missed the display's budget. Build is widget work on the UI thread; raster is drawing on the GPU thread. They have different causes and different fixes, so they're always reported separately. Interaction scenarios also report, for each kind of action, such as a keystroke or opening the word card, the total build and raster time of the frames that action caused, as the median over the pass's actions: a one-off cost lands in too few frames to move a percentile across the whole pass, but it adds directly to its action's total.
- **Scenarios:** each scenario opens one screen through the router, the same way on web, Android and iOS, then scrolls it, pans it or acts on it with real touch and typing input. Launch is the exception: it measures the first 15 seconds after the app starts, as a returning user who is already signed in: the first frame's build and raster time, the total build time in that window, and the frames that missed their budget. Each run is one launch, so launch comparisons need at least five rounds. Three scenarios measure what a learner does rather than scrolling:
  - **Typing:** type a fixed sentence into the chat with the bot and clear it before writing assistance starts, so no backend call is made.
  - **Word tap:** tap the same words in a named chat to open and close the word card, with word audio and read aloud on click turned off.
  - **Practice:** open a practice session up to its first exercise, without answering.

  A scenario never changes the account's data, apart from the one-time record the first time a word is tapped. The core set is launch, home map, chat list, a chat, an activity session, a course page, the analytics panels, typing, tapping a word, and opening practice.
- **Account:** the suite never signs in and never holds a password. It runs as whichever account is already signed in on the device (on web, in a saved browser profile). A tester signs in once with a realistic account, with many chats and a history of analytics, and later runs reuse that session. If nobody is signed in, the run stops and says so.
- **Comparing results:** each run writes a result file. Results are comparable only on the same device and the same account, so the tool shows change over time, not a ranking of devices. To compare two versions, alternate their runs in one session (A, B, A, B…), at least three rounds of each. Each round gives one before-and-after difference, and a metric counts as changed only when it moved the same way in every round: by more than 5% of the baseline and at least 0.1 ms for a time, and by more than a quarter of the baseline and at least 3 frames for a count of frames over budget. A time whose change in every round is under 0.5 ms needs at least five rounds to count. Counts swing much more than times between identical runs. Comparing within rounds cancels slowdowns that affect the whole device for a while, which otherwise hide real changes.
- **Builds:** profile builds only, with semantics off. Debug builds are several times slower, and semantics adds cost the release app doesn't have.
- **Web:** measure only in a hardware-accelerated browser; a software renderer inflates raster time by an order of magnitude.

## CI

- `flutter test` runs on every PR via `integrate.yaml` — discovers all tests in `test/`
- `e2e-tests.yml` runs Playwright specs against staging in three modes:
  - **smoke**: login spec only (manual)
  - **diff**: post-deploy, browser specs selected by `trigger-map.json`
  - **full**: nightly 6am UTC + manual — all browser specs
  - Failures on post-deploy runs comment on the triggering PR

## Asserting a path reported NOTHING to Sentry

`ErrorHandler.logError` calls `Sentry.captureException` without awaiting it, so the test harness's `beforeSend` runs several turns after the code that reported. `expect(sentry.events, isEmpty)` therefore passes in two different situations — nothing was reported, and something was reported but has not arrived yet. The second is a false green, the direction that hides a regression: client#8742 merged with CI green while carrying the bug those assertions existed to catch, and the disagreement then read as a macOS-only platform quirk that cost two sessions to rule out.

Use `SentryCaptureHarness.expectNoReport(work)` instead of a bare `isEmpty`. It runs the work, reports a sentinel of its own, and waits for the sentinel to reach `beforeSend`: anything the work enqueued was enqueued first, so once the sentinel arrives, anything real has arrived too. That is an ordering argument rather than a delay, so there is no duration to tune and nothing to go flaky on a slower host. The ordering holds only because the harness strips Sentry's enricher event processor: on Linux it shells out to `/proc/meminfo` before `beforeSend`, so two captures racing two processes can finish in either order — a reorder that would never appear on a macOS laptop and would flake only on CI, where a green run is not read. A test asserts the installed processors against an **allowlist** of ones known to be synchronous, rather than filtering for the enricher by name — a name filter would agree with the removal code by construction and could never catch a rename or a newly added async processor. An unrecognised processor fails that test, and the fix is to confirm it does no I/O and add it, or strip it in the harness. Positive assertions do not need it — `capture()` already waits on a completer, and `hasLength(1)` cannot false-green the same way.

## Mock mode — bypassing paid choreo/CMS calls

When Playwright is run, the fixture adds `mock: true` to the JSON body of every choreo POST. This tells the choreographer to run the full handler path but swap every paid third-party call for a canned response. No individual request class needs to be modified ([playwright-testing](playwright-testing.instructions.md#bypassing-paid-backend-calls---mocktrue)).

**Scope**: CMS reads use `Requests.get` and do not send `mock`; CMS doesn't have paid third-party calls so this is fine. If a choreo route returns 500 under `mock=true`, the handler likely lacks a registered mock producer — see the [playwright-testing instructions § Bypassing paid backend calls](playwright-testing.instructions.md#bypassing-paid-backend-calls---mocktrue) for how to file and fix.

## Commands

```bash
# Unit/widget tests (Dart)
fvm flutter test -j 2 test/pangea/<area>/       # The normal local run: the folders your change touches
fvm flutter test -j 2 --name "test description" # Run a specific test by name
fvm flutter test -j 2                      # Whole suite, only when the developer asks: two files at a time

# Playwright browser specs (UI flows)
npm install && npx playwright install chromium           # One-time setup
npx playwright test --config e2e/playwright.config.ts --project=setup --project=chromium
npx playwright test e2e/scripts/login-logout.spec.ts --config e2e/playwright.config.ts  # Single spec
BASE_URL=https://app.staging.pangea.chat npx playwright test --config e2e/playwright.config.ts --project=setup --project=chromium
```

On a shared machine, never run more than two test files at once (`-j 2`). Each one is a separate program of about 400 MB, on top of a compiler of 1.5 GB or more. CI runs the whole suite on every PR.

## Manual Testing

- **Device testing**: `flutter run` on physical device or emulator for full app flows
- **Responsiveness**: check anything a learner taps or waits on against [interaction-latency.instructions.md](interaction-latency.instructions.md) in a profile build on a throttled network.
- **Playwright MCP**: Interactive browser exploration of the Flutter web build via Playwright MCP tools. Uses accessibility snapshots (`browser_snapshot`) to interact with Flutter's CanvasKit-rendered UI. Useful for authoring new specs and debugging semantics gaps.
- **Agent browser QA**: An AI agent drives the live web client through the Claude-in-Chrome extension (not scripted Playwright, not Playwright MCP) for exploratory bug-finding against local or staging. The canvas semantics-tree wake recipe and round structure live in the [`agent-browser-qa`](../skills/agent-browser-qa/SKILL.md) skill; local env / staging switch via [`run-flutter-web-local`](../skills/run-flutter-web-local/SKILL.md).

## Future Work

- **Flutter integration CI** — `integration_test/app_test.dart` is not in CI; needs a device/emulator runner. Low priority given Playwright covers the same flows.
