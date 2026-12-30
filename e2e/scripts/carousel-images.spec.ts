import fs from "fs";
import path from "path";
import { expect, test } from "../fixtures";

/**
 * The sign-in carousel shows each picture again the second time round
 * (#9891).
 *
 * On Flutter 3.47 web, a picture drawn by CachedNetworkImage turned into a
 * black box the second time it was shown: the engine had emptied the <img>
 * behind it, and the browser logged "texImage2D: no image" as it drew it. The
 * guard against that is in web/index.html. The carousel shows it without
 * signing in: it moves on every 8 seconds through its 6 slides, so slide 1 is
 * back after about 48 seconds.
 *
 * Triggers:
 * - web/index.html
 * - .fvmrc, pubspec.yaml, pubspec.lock (a new engine or image package)
 * - lib/routes/home/login_or_signup_view.dart
 */

const intl = JSON.parse(
  fs.readFileSync(
    path.resolve(__dirname, "../../lib/l10n/intl_en.arb"),
    "utf-8",
  ),
);

test.describe("Sign-in carousel", () => {
  test.use({ storageState: { cookies: [], origins: [] } });

  test("shows each picture again the second time round", async ({ page }) => {
    test.setTimeout(150_000);

    const emptyImageDraws: string[] = [];
    page.on("console", (message) => {
      if (message.text().includes("texImage2D: no image")) {
        emptyImageDraws.push(message.text());
      }
    });

    // The last slide is in the tree while it shows; once it has left again,
    // the carousel is back on slide 1.
    const lastSlide = page.getByRole("img", {
      name: intl.practiceTailoredForYou,
      exact: true,
    });
    let sawLastSlide = false;
    let cameRound = false;
    let blackest = 0;
    let watchUntil = Date.now() + 100_000;
    while (Date.now() < watchUntil) {
      await page.waitForTimeout(2_000);
      const screenshot = await page.screenshot();
      blackest = Math.max(
        blackest,
        await page.evaluate(blackShare, screenshot.toString("base64")),
      );
      const lastSlideShows = (await lastSlide.count()) > 0;
      sawLastSlide ||= lastSlideShows;
      if (sawLastSlide && !lastSlideShows && !cameRound) {
        cameRound = true;
        // Watch slides 1 and 2 show for the second time.
        watchUntil = Date.now() + 12_000;
      }
    }

    expect(cameRound, "the carousel never came back round").toBe(true);
    expect
      .soft(emptyImageDraws, "a picture was drawn from an emptied <img>")
      .toEqual([]);
    // The page has no pure black of its own; a blacked-out slide is over a
    // quarter of the screen.
    expect(blackest, "share of the screen that was pure black").toBeLessThan(
      0.05,
    );
  });
});

/** The share of pixels in a PNG that are pure black. Runs in the page. */
async function blackShare(base64Png: string): Promise<number> {
  const bytes = Uint8Array.from(atob(base64Png), (c) => c.charCodeAt(0));
  const bitmap = await createImageBitmap(
    new Blob([bytes], { type: "image/png" }),
  );
  const canvas = new OffscreenCanvas(bitmap.width, bitmap.height);
  const context = canvas.getContext("2d")!;
  context.drawImage(bitmap, 0, 0);
  const { data } = context.getImageData(0, 0, bitmap.width, bitmap.height);
  let black = 0;
  for (let i = 0; i < data.length; i += 4) {
    if (data[i] < 6 && data[i + 1] < 6 && data[i + 2] < 6) black++;
  }
  return black / (data.length / 4);
}
