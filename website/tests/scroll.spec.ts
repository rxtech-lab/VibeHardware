import { expect, test } from "@playwright/test";

for (const viewport of [{ width: 1440, height: 900 }, { width: 390, height: 844 }]) {
  test(`section transitions reverse with scroll at ${viewport.width}px`, async ({ page }) => {
    await page.setViewportSize(viewport);
    await page.emulateMedia({ reducedMotion: "no-preference" });
    await page.goto("/");
    const hero = page.locator("main section").first();
    const showcase = page.locator('[aria-labelledby="showcase-title"]');
    const parcel = page.locator('[aria-labelledby="delivery-title"] canvas').locator("..");
    // Use layout dimensions so scaling the section doesn't change the scroll target.
    const scroll = (fraction: number) => showcase.evaluate((el: HTMLElement, progress) => {
      window.scrollTo(0, el.offsetTop - innerHeight + progress * (innerHeight + el.offsetHeight));
    }, fraction);
    const width = () => showcase.evaluate(el => el.getBoundingClientRect().width);
    await scroll(.2);
    await expect.poll(() => hero.evaluate(el => Number(getComputedStyle(el).opacity))).toBeLessThan(1);
    await expect.poll(width).toBeLessThan(viewport.width);
    const entering = await width();
    await scroll(.5);
    await expect.poll(width).toBe(viewport.width);
    await scroll(.8);
    await expect.poll(width).toBeLessThan(viewport.width);
    await scroll(1);
    await expect(parcel).toHaveCSS("opacity", "1");
    await scroll(.2);
    await expect(parcel).toHaveCSS("opacity", "0");
    await expect.poll(width).toBeCloseTo(entering, 1);

    await page.emulateMedia({ reducedMotion: "reduce" });
    await expect(hero).toHaveCSS("opacity", "1");
    await expect(showcase).toHaveCSS("transform", "none");
    await expect(parcel).toHaveCSS("opacity", "1");
  });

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
