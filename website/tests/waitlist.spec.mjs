import { test, expect } from "@playwright/test";
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { validateDesign } from "../lib/design.js";
import { waitlistCopy } from "../components/waitlistCopy.js";

const project = fileURLToPath(new URL("../../Demo/Button Display/Button Display.vibehardware", import.meta.url));
const archive = fileURLToPath(new URL("../../Demo/Voice Pad/Voice Pad.zip", import.meta.url));
const account = { email: "maker@example.com", entry: null };

for (const [locale, copy] of Object.entries(waitlistCopy)) {
  test("RxLab sign-in and waitlist fit the header in " + locale, async ({ page }) => {
    await page.setViewportSize({ width: 360, height: 780 });
    await page.route("**/api/waitlist", route => route.fulfill({ status: 401, json: { error: "sign-in" } }));
    await page.goto(locale === "en" ? "/" : "/" + locale);
    const header = page.locator("header").first();
    expect(await header.evaluate(el => el.scrollWidth <= el.clientWidth)).toBe(true);
    await page.getByRole("button", { name: copy.trigger }).click();
    const dialog = page.getByRole("dialog", { name: copy.title });
    await expect(dialog.getByRole("link", { name: copy.login })).toHaveAttribute("href", "/api/auth/login?locale=" + locale);
    await expect(dialog.getByText(copy.terms)).toBeVisible();
    expect(await dialog.evaluate(el => el.scrollWidth <= el.clientWidth)).toBe(true);
  });
}

test("submit a project by direct PUT, then show the saved status and sign out", async ({ page }) => {
  let state = { ...account };
  let upload;
  const url = "https://test.r2.cloudflarestorage.com/bucket/pending/one.zip";
  await page.route("**/api/waitlist", route => {
    if (route.request().method() === "POST") {
      expect(route.request().postDataJSON()).toEqual({ id: "one" });
      expect(upload).toBe("Button Display.vibehardware");
      state.entry = { name: upload, joinedAt: "2026-12-17T09:00:00Z" };
    }
    return route.fulfill({ json: state });
  });
  await page.route("**/api/waitlist/upload", route => {
    const body = route.request().postDataJSON();
    expect(Object.keys(body)).toEqual(["size"]);
    expect(body.size).toBeGreaterThan(500);
    return route.fulfill({ json: { url, id: "one" } });
  });
  await page.route(url, route => {
    const req = route.request();
    expect(req.method()).toBe("PUT");
    expect(req.headers()["content-type"]).toBe("application/zip");
    expect(req.headers()["if-none-match"]).toBe("*");
    upload = validateDesign(new Uint8Array(req.postDataBuffer()));
    return route.fulfill({ status: 200, headers: { "Access-Control-Allow-Origin": "*" } });
  });
  await page.route("**/api/auth/logout", route => route.fulfill({ json: { ok: true } }));
  await page.goto("/?waitlist=open");
  const dialog = page.getByRole("dialog");
  await expect(dialog.getByText(account.email)).toBeVisible();
  expect(new URL(page.url()).search).toBe("");
  const submit = dialog.getByRole("button", { name: "Join waitlist" });
  await expect(submit).toBeDisabled();
  await dialog.locator("input[webkitdirectory]").setInputFiles(project);
  await expect(submit).toBeEnabled();
  expect(upload).toBeUndefined();
  await submit.click();
  await expect(dialog.getByText("You’re on the waitlist")).toBeVisible();
  await page.keyboard.press("Escape");
  await page.getByRole("button", { name: "Assembly waitlist" }).click();
  await expect(dialog.getByText(upload)).toBeVisible();
  await dialog.getByRole("button", { name: "Sign out" }).click();
  await expect(dialog.getByRole("link", { name: "Sign in with RxLab" })).toBeVisible();
});

test("a failed ZIP upload can be retried, an invalid file never uploads", async ({ page }) => {
  let attempts = 0;
  await page.route("**/api/waitlist", route => route.fulfill({ json: account }));
  await page.route("**/api/waitlist/upload", route => {
    attempts++;
    return route.fulfill({ status: 503, json: { error: "unavailable" } });
  });
  await page.goto("/?waitlist=open");
  const input = page.locator('input[accept*=".zip"]');
  await input.setInputFiles({ name: "broken.zip", mimeType: "application/zip", buffer: readFileSync(new URL("../package.json", import.meta.url)) });
  await expect(page.getByRole("dialog").getByRole("alert")).toContainText("Choose one complete");
  expect(attempts).toBe(0);
  await input.setInputFiles(archive);
  await page.getByRole("button", { name: "Join waitlist" }).click();
  await expect(page.getByRole("dialog").getByRole("alert")).toContainText("Couldn’t save");
  expect(attempts).toBe(1);
  await expect(page.getByText("Voice Pad.vibehardware")).toBeVisible();
  await page.getByRole("button", { name: "Remove design" }).click();
  await expect(page.getByRole("button", { name: "Join waitlist" })).toBeDisabled();
});
