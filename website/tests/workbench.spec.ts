import { expect, test } from "@playwright/test";
import { translations } from "../app/locales";

for (const [locale, path, ogLocale] of [
  ["en", "/", "en_US"],
  ["zh-CN", "/zh-CN", "zh_CN"],
  ["zh-TW", "/zh-TW", "zh_TW"],
  ["ja", "/ja", "ja_JP"],
] as const) {
  test(`${locale} serves its own page and social preview`, async ({ page }) => {
    const response = await page.goto(path);
    expect(response?.status()).toBe(200);
    await expect(page.locator("html")).toHaveAttribute("lang", locale);
    const copy = translations[locale];
    await expect(page).toHaveTitle(new RegExp(copy.steps[0].title[0]));
    await expect(page.getByRole("navigation", { name: copy.layers })).toBeVisible();
    await expect(page.locator('meta[property="og:locale"]')).toHaveAttribute("content", ogLocale);
    await expect(page.locator('meta[name="description"]')).toHaveAttribute("content", copy.steps[0].text);
    const canonical = await page.locator('link[rel="canonical"]').getAttribute("href");
    expect(new URL(canonical!).pathname).toBe(path);
    const image = await page.locator('meta[property="og:image"]').getAttribute("content");
    await expect(page.locator('meta[name="twitter:image"]')).toHaveAttribute("content", image!);
    const preview = new URL(image!).pathname;
    expect(preview).toBe(`/og/${locale}.png`);
    const dimensions = await page.evaluate(async src => {
      const img = new Image();
      img.src = src;
      await img.decode();
      return [img.naturalWidth, img.naturalHeight];
    }, preview);
    expect(dimensions).toEqual([1200, 630]);
  });
}

test("the workbench survives a temporarily hidden layout", async ({ page }) => {
  const errors: string[] = [];
  page.on("pageerror", error => errors.push(error.message));
  await page.goto("/");
  await page.getByTestId("customize").click();
  await page.keyboard.press("Escape");
  await page.evaluate(async () => {
    const main = document.querySelector("main")!;
    main.style.display = "none";
    window.dispatchEvent(new Event("scroll"));
    await new Promise(requestAnimationFrame);
    main.style.display = "";
  });
  await expect(page.getByRole("heading", { level: 1 })).toBeVisible();
  expect(errors).toEqual([]);
});

for (const mobile of [false, true]) {
  test.describe(mobile ? "mobile" : "desktop", () => {
    test.use({
      viewport: mobile ? { width: 390, height: 844 } : { width: 1440, height: 900 },
      hasTouch: mobile,
    });

    test("the intro lasts through the first half screen and the enclosure stays pinned", async ({ page }) => {
      await page.goto("/");
      const pad = page.locator("[data-scroll]");
      const header = page.locator("header").first();
      const headerTop = async () => (await header.boundingBox())!.y;
      const start = await headerTop();
      const height = page.viewportSize()!.height;
      const scroll = (top: number) => page.evaluate(y => window.scrollTo(0, y), top);

      await scroll(height / 2);
      const tray = pad.locator('[data-layer="tray"]');
      const opacity = () => tray.evaluate(el => Number(getComputedStyle(el).opacity));
      await expect.poll(opacity).toBeLessThan(1);
      await expect(pad).toHaveAttribute("data-step", "0");

      await page.getByRole("button", { name: "Enclosure" }).click();
      await expect(pad).toHaveAttribute("data-step", "3");
      await expect.poll(opacity).toBeGreaterThan(0.999);
      const stop = await page.evaluate(() => window.scrollY);
      await scroll(stop + height / 2);
      expect(await headerTop()).toBe(start);
      await expect(pad).toBeInViewport({ ratio: 1 });
      await scroll(stop + height);
      await expect(page.locator("#showcase-title")).toBeInViewport();
    });

    test("layer buttons and manual scrolling stay in sync", async ({ page }) => {
      await page.emulateMedia({ reducedMotion: "reduce" });
      await page.goto("/");
      const nav = page.getByRole("navigation", { name: "Hardware layers" });
      const button = (name: string) => nav.getByRole("button", { name });
      const current = (name: string) => expect(button(name)).toHaveAttribute("aria-current", "step");
      await current("Assembly");
      // Discover each stop through the controls, so the test works at any scroll distance.
      const stops = [];
      for (const name of ["Faceplate", "Circuit board", "Enclosure"]) {
        await button(name).click();
        await current(name);
        const y = await page.evaluate(() => window.scrollY);
        expect(y).toBeGreaterThan(stops.at(-1)?.y ?? 0);
        stops.push({ name, y });
      }
      await page.evaluate(() => window.scrollTo(0, 0));
      await current("Assembly");
      for (const { name, y } of stops) {
        await page.evaluate(top => window.scrollTo(0, top), y);
        await current(name);
      }
    });

    test("MotionSwift animates the display and applies the selected content and color", async ({ page }) => {
      await page.goto("/");
      const display = page.locator("main canvas[data-display]");
      const frame = async () => Number(await display.getAttribute("data-frame"));
      await expect.poll(frame).toBeGreaterThan(0);
      const first = await frame();
      await expect.poll(frame).toBeGreaterThan(first);

      await page.getByTestId("customize").click();
      const dialog = page.getByRole("dialog", { name: "Customize Voice Pad" });
      const screen = dialog.locator("canvas[data-display]");
      await expect(screen).toHaveAttribute("data-frame", /\d+/);
      for (const [name, mode] of [["OLED", "wave"], ["LCD", "meter"], ["E Ink", "clock"], ["LED", "matrix"]]) {
        await dialog.getByRole("button", { name, exact: true }).click();
        await expect(screen).toHaveAttribute("data-display", mode);
      }
      await dialog.getByRole("combobox", { name: "Content" }).selectOption({ label: "Clock" });
      await expect(screen).toHaveAttribute("data-display", "clock");
      await dialog.getByLabel("Custom color").fill("#ff00ff");
      await expect.poll(() => screen.evaluate((canvas: HTMLCanvasElement) => {
        const { data } = canvas.getContext("2d")!.getImageData(0, 0, canvas.width, canvas.height);
        for (let i = 0; i < data.length; i += 4) {
          if (data[i] === 255 && data[i + 1] === 0 && data[i + 2] === 255 && data[i + 3] === 255) return true;
        }
        return false;
      })).toBe(true);
      await page.keyboard.press("Escape");
      await expect(dialog).not.toBeVisible();
      await expect(display).toHaveAttribute("data-display", "clock");
    });

    test("pick a part on the device and customize parts independently across layers", async ({ page }) => {
      await page.goto("/");
      const display = page.locator("canvas[data-display]");
      await expect(display).toHaveAttribute("data-frame", /\d+/);
      const { x, y, width, height } = (await display.boundingBox())!;
      if (mobile) await page.touchscreen.tap(x + width / 2, y + height / 2);
      else await page.mouse.click(x + width / 2, y + height / 2);
      const dialog = page.getByRole("dialog", { name: "Customize Voice Pad" });
      const part = dialog.getByRole("combobox", { name: "Part" });
      const color = dialog.getByLabel("Custom color");
      await expect(part.locator("option:checked")).toHaveText("Display");
      await expect(part.locator("option")).toHaveCount(32);
      await part.selectOption({ label: "Voice button" });
      const original = await color.inputValue();
      await dialog.getByRole("button", { name: "#437aff" }).click();
      await expect(color).toHaveValue("#437aff");
      await dialog.getByRole("button", { name: "PCB" }).click();
      await expect(part.locator("option:checked")).toHaveText("Circuit board");
      const board = await color.inputValue();
      await color.fill("#ff11cc");
      await part.selectOption({ label: "Voice button" });
      await expect(color).toHaveValue("#437aff");
      await dialog.getByRole("button", { name: "Original color" }).click();
      await expect(color).toHaveValue(original);
      await part.selectOption({ label: "Circuit board" });
      await expect(color).toHaveValue("#ff11cc");
      await dialog.getByRole("button", { name: "Reset all" }).click();
      await part.selectOption({ label: "Circuit board" });
      await expect(color).toHaveValue(board);
    });
  });
}
