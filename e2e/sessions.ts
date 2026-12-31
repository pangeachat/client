import type { Page } from "@playwright/test";
import fs from "fs";
import path from "path";

/**
 * Every sign-in a run makes, so that `auth.teardown.ts` can sign it out.
 *
 * Each sign-in adds a device to the shared test account, and a device stays
 * until it is signed out. The setup's sign-in was never signed out, and in
 * December 2026 the account had about 2,900 devices left by these runs.
 *
 * One file per device, in the gitignored `.auth/`: workers write at the same
 * time, and a run that is stopped leaves its files for the next run's teardown.
 */
const sessionsDir = path.join(__dirname, ".auth", "sessions");

export type Session = { homeserver: string; accessToken: string };

/** Records every Matrix sign-in on [page]. Await the result before closing it. */
export function recordSignIns(page: Page): () => Promise<void> {
  const pending: Promise<void>[] = [];
  page.on("response", (response) => {
    const url = new URL(response.url());
    if (
      response.request().method() !== "POST" ||
      !/^\/_matrix\/client\/[^/]+\/login$/.test(url.pathname) ||
      !response.ok()
    ) {
      return;
    }
    pending.push(
      response.json().then((body) => {
        const session: Session = {
          homeserver: url.origin,
          accessToken: body.access_token,
        };
        fs.mkdirSync(sessionsDir, { recursive: true });
        fs.writeFileSync(
          path.join(sessionsDir, `${encodeURIComponent(body.device_id)}.json`),
          JSON.stringify(session),
          { mode: 0o600 },
        );
      }),
    );
  });
  return async () => {
    await Promise.all(pending);
  };
}

export function recordedSessionFiles(): string[] {
  if (!fs.existsSync(sessionsDir)) return [];
  return fs
    .readdirSync(sessionsDir)
    .filter((name) => name.endsWith(".json"))
    .map((name) => path.join(sessionsDir, name));
}
