import { expect, test } from "@playwright/test";

for (const viewport of [{ width: 1440, height: 900 }, { width: 390, height: 844 }]) {
  test(`showcase and delivery follow scroll in both directions at ${viewport.width}px`, async ({ page }) => {
    await page.setViewportSize(viewport);
    await page.emulateMedia({ reducedMotion: "no-preference" });
    await page.goto("/");
    const mac = page.locator('img[src="/studio/mac.webp"]');
    const phone = page.locator('img[src="/studio/iphone.webp"]');
    const reveal = (fraction: number) => mac.evaluate((img, progress) => {
      const bounds = img.parentElement!.getBoundingClientRect();
      window.scrollBy(0, bounds.top - innerHeight + bounds.height * progress);
    }, fraction);
    await reveal(.22);
    await expect(phone).toHaveCSS("opacity", "0");
    await expect.poll(() => mac.evaluate(el => Number(getComputedStyle(el).opacity))).toBeGreaterThan(.5);
    await reveal(1);
    await expect(phone).toHaveCSS("opacity", "1");
    await reveal(.2);
    await expect(phone).toHaveCSS("opacity", "0");

    const section = page.locator('[aria-labelledby="delivery-title"]');
    const canvas = section.locator("canvas");
    await section.evaluate(el => el.scrollIntoView());
    await expect(canvas).toBeVisible();
    const frame = async (fraction: number) => {
      await section.evaluate((el, progress) => {
        const distance = el.clientHeight - el.firstElementChild!.clientHeight;
        window.scrollBy(0, el.getBoundingClientRect().top + distance * progress);
      }, fraction);
      await expect(canvas).toBeInViewport({ ratio: .99 });
      return canvas.screenshot();
    };
    const open = await frame(0);
    const packed = await frame(.36);
    const van = await frame(.79);
    const delivered = await frame(1);
    expect(packed.equals(open)).toBe(false);
    expect(van.equals(packed)).toBe(false);
    expect(delivered.equals(van)).toBe(false);
    expect((await frame(.36)).equals(packed)).toBe(true);

    await page.emulateMedia({ reducedMotion: "reduce" });
    await expect(canvas).toBeHidden();
    await expect(section.locator("img")).toBeVisible();
    await expect(phone).toHaveCSS("animation-name", "none");
    expect(await section.evaluate(el => el.clientHeight - el.firstElementChild!.clientHeight)).toBeLessThan(2);
  });
}
