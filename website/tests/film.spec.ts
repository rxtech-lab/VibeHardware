import { expect, test, type Page } from "@playwright/test";

async function openFilm(page: Page, locale: string, renderer: "wasm" | "canvas") {
  const videos: string[] = [];
  page.on("request", request => {
    if (/\.mp4$/i.test(new URL(request.url()).pathname)) videos.push(request.url());
  });
  await page.goto(locale === "en" ? "/" : "/" + locale);
  await page.getByTestId("watch-film").click();
  const dialog = page.getByRole("dialog");
  const audio = dialog.locator("audio");
  const canvas = dialog.locator("canvas");
  await expect(dialog.locator("video")).toHaveCount(0);
  await expect(audio).toHaveAttribute("lang", "en");
  await expect(audio).toHaveAttribute("src", "/film/timer.mp3");
  await expect(audio.locator("track")).toHaveCount(4);
  await expect.poll(() => audio.evaluate((player: HTMLAudioElement) =>
    [...player.textTracks].filter(track => track.mode !== "disabled")
      .map(track => [track.language, track.mode])
  )).toEqual([[locale, "hidden"]]);
  await expect(canvas).toBeVisible();
  await expect(canvas).toHaveAttribute("data-renderer", renderer);
  const frame = () => canvas.evaluate((element: HTMLCanvasElement) => Number(element.dataset.frame));
  await expect.poll(frame).toBeGreaterThan(0);
  const first = await frame();
  await expect.poll(frame).toBeGreaterThan(first);

  async function close() {
    await page.keyboard.press("Escape");
    await expect(page.locator("dialog audio, dialog canvas")).toHaveCount(0);
    expect(videos).toEqual([]);
  }
  return { dialog, audio, canvas, close };
}

test("MotionSwift redraws the timer and captions on paused seeks in both directions", async ({ page }) => {
  const { dialog, audio, canvas, close } = await openFilm(page, "en", "wasm");
  await dialog.getByRole("button", { name: "Pause", exact: true }).click();
  await expect(audio).toHaveJSProperty("paused", true);
  const seek = async (seconds: number) => {
    await audio.evaluate((player: HTMLAudioElement, time) => { player.currentTime = time; }, seconds);
    await expect(canvas).toHaveAttribute("data-frame", String(seconds * 30));
  };
  const pixels = () => canvas.evaluate((element: HTMLCanvasElement) => element.toDataURL());

  await seek(15.5);
  await expect(dialog.getByText("Use a Raspberry Pi Pico.")).toBeVisible();
  const pico = await pixels();
  await seek(60);
  expect(await pixels()).not.toEqual(pico);
  await seek(15.5);
  expect(await pixels()).toEqual(pico);

  const captions = dialog.getByLabel("Captions", { exact: true });
  await captions.selectOption("ja");
  await expect(dialog.getByText("Raspberry Pi Pico を使って。")).toBeVisible();
  await expect(audio).toHaveAttribute("src", "/film/timer.mp3");
  await captions.selectOption("off");
  await expect(dialog.getByText("Raspberry Pi Pico を使って。")).not.toBeVisible();

  await dialog.getByRole("slider").press("Home");
  await expect(canvas).toHaveAttribute("data-frame", "0");
  await dialog.getByRole("button", { name: "Play", exact: true }).click();
  await expect.poll(() => audio.evaluate((player: HTMLAudioElement) => player.currentTime)).toBeGreaterThan(0);
  await close();
});

for (const locale of ["zh-CN", "zh-TW"]) {
  test(`${locale} plays English narration with local captions`, async ({ page }) => {
    const { close } = await openFilm(page, locale, "wasm");
    await close();
  });
}

test("Japanese captions and live playback survive an unavailable WASM renderer", async ({ page }) => {
  // Block the shared renderer before the Voice Pad has a chance to cache it.
  await page.route("**/renderer.wasm", route => route.abort());
  const { dialog, audio, canvas, close } = await openFilm(page, "ja", "canvas");
  await audio.evaluate((player: HTMLAudioElement) => {
    player.pause();
    player.currentTime = 15.5;
  });
  await expect(canvas).toHaveAttribute("data-frame", "465");
  await expect(dialog.getByText("Raspberry Pi Pico を使って。")).toBeVisible();
  await close();
});
