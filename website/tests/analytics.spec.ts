import { expect, test, type Page } from "@playwright/test";
import { fileURLToPath } from "node:url";
import { translations } from "../app/locales";

const id = process.env.NEXT_PUBLIC_GA_MEASUREMENT_ID?.trim();
const enabled = id && /^G-[A-Z0-9]+$/.test(id);

function commands(page: Page) {
  return page.evaluate(() => (window.dataLayer ?? []).map(item => Array.from(item as IArguments)));
}

test("analytics respects the build setting and queues one page view before interactions", async ({ page }) => {
  const scripts: string[] = [];
  await page.route("https://www.googletagmanager.com/**", route => {
    scripts.push(route.request().url());
    return route.fulfill({ contentType: "application/javascript", body: "" });
  });
  await page.goto("/ja?private=hidden#fragment", { referer: "https://example.org/?token=hidden" });
  await page.getByTestId("customize").click();
  await expect(page.getByRole("dialog")).toBeVisible();

  if (!enabled) {
    expect(scripts).toEqual([]);
    expect(await commands(page)).toEqual([]);
    return;
  }

  await expect.poll(() => scripts).toEqual(["https://www.googletagmanager.com/gtag/js?id=" + id]);
  const queue = await commands(page);
  expect(queue.filter(([type]) => type === "config")).toEqual([
    ["config", id, expect.objectContaining({
      page_location: new URL("/ja", page.url()).href,
      site_locale: "ja",
    })],
  ]);
  expect(queue[1][2]).not.toHaveProperty("send_page_view", false);
  expect(queue).toContainEqual(["event", "panel_open", { panel: "editor" }]);
  expect(queue.some(([, name]) => name === "page_view")).toBe(false);
  expect(JSON.stringify(queue)).not.toMatch(/hidden|fragment/);

  await page.keyboard.press("Escape");
  await page.locator("#showcase-title").scrollIntoViewIfNeeded();
  await expect.poll(() => commands(page)).toContainEqual(["event", "section_view", { section_name: "showcase" }]);
});

test("both showcase links register the first click while scrolling into view", async ({ page }) => {
  await page.route("https://www.googletagmanager.com/**", route => route.abort());
  await page.route("https://update.vibehardware.dev/appcast.xml*", route => route.abort());
  const ready = page.waitForRequest("https://update.vibehardware.dev/appcast.xml*");
  await page.goto("/ja");
  await ready;
  await page.evaluate(() => {
    window.gtag = (...args) => (window.dataLayer ??= []).push(args);
    document.addEventListener("click", event => event.preventDefault());
  });
  const showcase = page.locator('section[aria-labelledby="showcase-title"]');
  for (const [destination, name] of [["mac_download", translations.ja.download], ["github", translations.ja.view]]) {
    await showcase.getByRole("link", { name }).click();
    expect(await commands(page)).toContainEqual(["event", "cta_click", { destination, placement: "showcase" }]);
  }
});

test("only saved designs count as submissions and no private design details are queued", async ({ page }) => {
  const account = { email: "maker@example.com", designs: [], limit: 20 };
  const design = {
    id: "private-id", name: "Private.vibehardware", status: "received", size: 120,
    createdAt: "2026-12-17T09:00:00Z", updatedAt: "2026-12-17T09:00:00Z", note: null,
  };
  let retry = false;
  await page.route("https://www.googletagmanager.com/**", route => route.abort());
  await page.route("**/api/waitlist/upload", route => route.fulfill({ json: { url: "/mock-put", id: design.id } }));
  await page.route("**/mock-put", route => route.fulfill({ status: 200 }));
  await page.route("**/api/waitlist", route => {
    if (route.request().method() === "GET") return route.fulfill({ json: account });
    if (!retry) return route.fulfill({ status: 503, json: { error: "unavailable" } });
    return route.fulfill({ json: { ...account, design, designs: [design] } });
  });
  await page.route("**/api/waitlist/private-id", route => route.fulfill({ status: 404 }));
  await page.goto("/dashboard?waitlist=open");
  await page.getByRole("button", { name: "Share a design" }).first().click();
  const archive = fileURLToPath(new URL("../../Demo/Voice Pad/Voice Pad.zip", import.meta.url));
  await page.locator('input[accept*=".zip"]').setInputFiles(archive);
  const submit = page.getByRole("button", { name: "Submit design" });
  await submit.click();
  await expect(page.getByRole("dialog").getByRole("alert")).toContainText("Couldn’t save");
  expect(await commands(page)).not.toContainEqual(["event", "design_submitted"]);
  retry = true;
  await page.getByRole("button", { name: "OK" }).click();
  await submit.click();
  await expect(page.getByRole("dialog", { name: design.name })).toBeVisible();
  const queue = await commands(page);
  expect(queue.filter(([type]) => type === "event")).toEqual(enabled ? [
    ["event", "design_upload_open"], ["event", "design_submitted"], ["event", "design_view"],
  ] : []);
  expect(JSON.stringify(queue)).not.toMatch(/private|maker@|Voice Pad|waitlist/i);
});
