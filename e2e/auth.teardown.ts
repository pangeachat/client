import { expect, test, type APIResponse } from "@playwright/test";
import fs from "fs";
import { recordedSessionFiles, type Session } from "./sessions";

const requestTimeout = 10_000;

/**
 * Signs out every session the run created, whether its tests passed or not.
 * See sessions.ts.
 */
test("sign out", async ({ request }) => {
  const failures: string[] = [];
  let signedOut = 0;
  const files = recordedSessionFiles();
  // Time for every request to run out, so one stalled server cannot end the
  // test before the other sessions are tried.
  test.setTimeout(30_000 + files.length * requestTimeout);
  for (const file of files) {
    const session: Session = JSON.parse(fs.readFileSync(file, "utf-8"));
    let response: APIResponse;
    try {
      response = await request.post(
        `${session.homeserver}/_matrix/client/v3/logout`,
        {
          headers: { Authorization: `Bearer ${session.accessToken}` },
          data: {},
          timeout: requestTimeout,
        },
      );
    } catch {
      // Unreachable or stalled server. Keep the file and go on to the other sessions. The
      // error itself is not logged: Playwright's includes the token.
      failures.push(`${session.homeserver}: no answer`);
      continue;
    }
    if (response.ok()) {
      signedOut++;
    } else if (response.status() === 401) {
      // Already signed out by the test itself, or left by a stopped run so long
      // ago that its token expired. The second kind leaves its device behind.
      const body = await response.json().catch(() => ({}));
      if (body.soft_logout) {
        console.warn("[auth.teardown] a session expired before it was signed out; its device remains");
      }
    } else {
      // Keep the file, so a retry or the next run tries again.
      failures.push(`${session.homeserver}: HTTP ${response.status()}`);
      continue;
    }
    fs.rmSync(file);
  }
  console.log(`[auth.teardown] signed out ${signedOut} session(s)`);
  expect(failures, "sessions that could not be signed out").toEqual([]);
});
