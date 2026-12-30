---
applyTo: "lib/pangea/common/network/**,lib/pangea/common/utils/base_repo.dart,lib/pangea/common/utils/error_handler.dart,**/*_repo.dart"
description: "Client repo layer and error contract — repos own network access, reporting, and severity; callers own UI. What Requests throws, what repos return, who reports to Sentry, and what each status means."
---

# Client Repos & Error Handling

A **repo** is the only place the client talks to a backend. It owns the request, the failure and the Sentry report. A **caller** (a route, controller or widget) receives a value or an error and decides only what the user sees. The split exists because reporting spread across call sites drifted: the same 404 reached Sentry at two severities.

## The contract

- **Repos return `Result<T>`**, so a caller can tell "no data" from "failed" without a sentinel such as an empty list.
- **The repo reports; the caller does not.** A repo captures each failure to Sentry exactly once, then returns `Result.error`. A caller may raise the level when it has context the repo lacks, such as a failure that is routine in the background but visible on a tap, without creating a second event.
- **A repo returns an error only when the user can be told about it.** An expected failure that needs no action returns a successful empty value, with the reason documented.
- **A report never carries what the learner wrote.** A failed send is reported with the message's length, not its text, because the text is learner content; a message the moderation refused was refused for what it contains, such as a phone number.

Prefer `BaseRepo` for anything cached or request-shaped: it implements this contract, which repos built by hand have gotten wrong.

## What `Requests` throws

`Requests` turns any response of 400 or above into a `PangeaHttpException` (or a repo parser's more specific error) carrying the status, method, normalized path and the server's short `detail`, so failures group and read clearly in Sentry. The response body stays out, because bodies carry learner content.

Some failures are not reported, because they are the product working or nothing in code can prevent them; the caller still receives the error.

- `UnsubscribedException`: a learner without a subscription reaching a paid feature.
- The learner tapping "I have clicked on the link" before clicking the emailed link. The dialog tells them to click it.
- A request, or a read of the on-device analytics store, still running when the learner logs out. A store closed by anything else, such as another tab, is still reported. Background work outside `Requests` likewise stops without a report.

These rules have one home, the reporting sink in `ErrorHandler`; a second copy drifts.

## Build identity on every event

Every Sentry event carries tags naming the build that produced it (`build_channel`, `config_override`, and `build_commit` on CI builds), so triage can tell whether that build contains a fix. They are tags, not environments; the allow-list in the org [sentry.instructions.md](../../../.github/.github/instructions/sentry.instructions.md) is unchanged.

## Severity policy

Severity is a property of the failure, not of the author's judgment at the call site. The repo layer applies one table, `PangeaHttpException.severityOf`, whose comments and tests list each case, by three rules.

- **Error**: our code or a backend is wrong. A 403 means we asked for something we should not have, another 4xx that we sent something malformed, and a 5xx is the client's only signal that a backend is regressing.
- **Warning**: a normal or passing state with nothing in code to fix, such as a timeout, a 401 (token lifecycle), a 404 or 410 (the resource is gone), a 429 (expected under load), or a request that never reached a server (offline, DNS, CORS).
- **Info**: the server refused with an answer about the learner, their account or what they entered, which the app shows them, so only they can act on it. Examples: a username already taken, a message the moderation refused, a discussion the learner was removed from, and a free-year code claim refused because the account already has Pro or the code is used, expired or not a free-year code. Such a refusal is info whatever its status. A user profile that resolves empty is info too: the cause is data, and the ID is worth seeing.

A request that never reached a server is reported once per session, because a dead connection fails every request at once. A timeout is not reported while the app is in the background, where the device's sleep fires every pending timer on wake.

What each status means is a contract every Pangea service holds to, owned by the org [error-handling.instructions.md](../../../.github/.github/instructions/error-handling.instructions.md).

## Errors no caller handled

An uncaught error, such as one from a request never awaited, still goes through `ErrorHandler` with the same severity and grouping, on every platform. On web that needs a guarded zone around app startup, because Flutter web never calls the platform error hook ([flutter/flutter#100277](https://github.com/flutter/flutter/issues/100277)).

## Adoption

Binding for new repos and for any repo already being modified. Existing repos migrate when touched for other work, not in a sweep.
