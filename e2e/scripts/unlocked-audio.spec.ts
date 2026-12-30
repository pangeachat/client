import fs from "fs";
import path from "path";
import { expect, test } from "@playwright/test";

/**
 * The page's unlocked audio elements report how each sound ended (#9994).
 *
 * web/index.html unlocks long-lived audio elements on the first tap so an
 * iPhone browser lets the app play a bot reply that no tap started. The app
 * awaits `pangeaUnlockedAudio.play`: the read-aloud queue does not move on
 * until it settles, and only `true` counts the sound as heard. So the promise
 * must settle on every way a sound can end. This loads that script alone into
 * a blank page; it needs no app and no account.
 *
 * Triggers:
 * - web/index.html
 */

const indexHtml = fs.readFileSync(
  path.resolve(__dirname, "../../web/index.html"),
  "utf-8",
);
const bridgeScript = (() => {
  const marker = indexHtml.indexOf("window.pangeaUnlockedAudio");
  const start = indexHtml.lastIndexOf("<script>", marker);
  const end = indexHtml.indexOf("</script>", marker) + "</script>".length;
  if (marker < 0 || start < 0 || end < marker) {
    throw new Error("web/index.html has no pangeaUnlockedAudio script");
  }
  return indexHtml.slice(start, end);
})();

test.describe("Unlocked audio bridge", () => {
  test.use({ storageState: { cookies: [], origins: [] } });

  test.beforeEach(async ({ page }) => {
    // Loaded ahead of the bridge: keep each element the bridge creates, so a
    // test can pause one the way a phone call or Control Center would, and
    // make test tones.
    const helpers = `<script>
      const NativeAudio = window.Audio;
      window.madeAudio = [];
      window.Audio = function (src) {
        const audio = new NativeAudio(src);
        window.madeAudio.push(audio);
        return audio;
      };
      // A 440 Hz tone of [seconds] as an 8-bit WAV data URL.
      window.tone = function (seconds) {
        const rate = 8000;
        const samples = Math.round(rate * seconds);
        const bytes = new Uint8Array(44 + samples);
        const view = new DataView(bytes.buffer);
        const text = (offset, value) => {
          for (let i = 0; i < value.length; i++) bytes[offset + i] = value.charCodeAt(i);
        };
        text(0, "RIFF"); view.setUint32(4, 36 + samples, true); text(8, "WAVEfmt ");
        view.setUint32(16, 16, true); view.setUint16(20, 1, true); view.setUint16(22, 1, true);
        view.setUint32(24, rate, true); view.setUint32(28, rate, true);
        view.setUint16(32, 1, true); view.setUint16(34, 8, true);
        text(36, "data"); view.setUint32(40, samples, true);
        for (let i = 0; i < samples; i++) {
          bytes[44 + i] = 128 + Math.round(100 * Math.sin((2 * Math.PI * 440 * i) / rate));
        }
        let binary = "";
        bytes.forEach((b) => (binary += String.fromCharCode(b)));
        return "data:audio/wav;base64," + btoa(binary);
      };
    </script>`;
    await page.setContent(
      `<!DOCTYPE html><html><head>${helpers}${bridgeScript}</head><body style="height:200px">tap</body></html>`,
    );
    // The learner's first tap unlocks the elements.
    await page.mouse.click(50, 50);
  });

  test("a sound that plays to its end resolves true", async ({ page }) => {
    const reachedEnd = await page.evaluate(() =>
      window.pangeaUnlockedAudio.play("tts", window.tone(0.3), 1, 1),
    );
    expect(reachedEnd).toBe(true);
  });

  test("stop resolves the sound false", async ({ page }) => {
    const reachedEnd = await page.evaluate(async () => {
      const playing = window.pangeaUnlockedAudio.play("tts", window.tone(2), 1, 1);
      await new Promise((r) => setTimeout(r, 300));
      window.pangeaUnlockedAudio.stop("tts");
      return playing;
    });
    expect(reachedEnd).toBe(false);
  });

  test("a newer sound cuts the old one off and plays to its own end", async ({
    page,
  }) => {
    const results = await page.evaluate(async () => {
      const first = window.pangeaUnlockedAudio.play("tts", window.tone(2), 1, 1);
      await new Promise((r) => setTimeout(r, 300));
      const second = window.pangeaUnlockedAudio.play("tts", window.tone(0.3), 1, 1);
      return Promise.all([first, second]);
    });
    expect(results).toEqual([false, true]);
  });

  test("a pause from outside the app resolves the sound false", async ({
    page,
  }) => {
    const reachedEnd = await page.evaluate(async () => {
      const playing = window.pangeaUnlockedAudio.play("tts", window.tone(2), 1, 1);
      await new Promise((r) => setTimeout(r, 300));
      // tts is the first element the bridge makes.
      window.madeAudio[0].pause();
      return Promise.race([
        playing,
        new Promise((r) => setTimeout(() => r("still pending"), 1500)),
      ]);
    });
    expect(reachedEnd).toBe(false);
  });

  test("a sound the browser cannot play rejects", async ({ page }) => {
    const outcome = await page.evaluate(() =>
      window.pangeaUnlockedAudio
        .play("tts", "data:audio/mpeg;base64,AAAA", 1, 1)
        .then(
          (value: boolean) => `resolved ${value}`,
          () => "rejected",
        ),
    );
    expect(outcome).toBe("rejected");
  });

  test("the two channels play side by side", async ({ page }) => {
    const results = await page.evaluate(() =>
      Promise.all([
        window.pangeaUnlockedAudio.play("tts", window.tone(0.4), 1, 1),
        window.pangeaUnlockedAudio.play("effects", window.tone(0.3), 1, 0.25),
      ]),
    );
    expect(results).toEqual([true, true]);
  });

  test("the playback speed is kept after the source loads", async ({ page }) => {
    const rate = await page.evaluate(async () => {
      const playing = window.pangeaUnlockedAudio.play("tts", window.tone(1), 1.5, 1);
      await new Promise((r) => setTimeout(r, 200));
      const current = window.madeAudio[0].playbackRate;
      window.pangeaUnlockedAudio.stop("tts");
      await playing;
      return current;
    });
    expect(rate).toBe(1.5);
  });
});

declare global {
  interface Window {
    pangeaUnlockedAudio: {
      play(name: string, url: string, rate: number, volume: number): Promise<boolean>;
      stop(name: string): void;
    };
    madeAudio: HTMLAudioElement[];
    tone(seconds: number): string;
  }
}
