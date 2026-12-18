import { test, expect } from "@playwright/test";
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { waitlistCopy } from "../components/waitlistCopy";

const archive = fileURLToPath(new URL("../../Demo/Voice Pad/Voice Pad.zip", import.meta.url));
const account = { email: "maker@example.com", limit: 20, designs: [] };
const dashboard = (locale: string) => (locale === "en" ? "" : "/" + locale) + "/dashboard";

for (const [locale, copy] of Object.entries(waitlistCopy)) {
  test("the header and delivery section fit and link to the dashboard in " + locale, async ({ page }) => {
    await page.setViewportSize({ width: 360, height: 780 });
    await page.goto(locale === "en" ? "/" : "/" + locale);
    const header = page.locator("header").first();
    expect(await header.evaluate(el => el.scrollWidth <= el.clientWidth)).toBe(true);
    await expect(header.getByRole("link", { name: copy.trigger })).toHaveAttribute("href", dashboard(locale));
    const delivery = page.getByRole("region").filter({ hasText: copy.title });
    const submit = delivery.getByRole("link", { name: copy.join });
    await expect(submit).toHaveAttribute("href", dashboard(locale));
    expect(await delivery.evaluate(el => el.scrollWidth <= el.clientWidth)).toBe(true);
    await expect(page.getByRole("dialog")).toHaveCount(0);
  });
}

test("old waitlist links open the dashboard with their status", async ({ page }) => {
  await page.route("**/api/waitlist", route => route.fulfill({ status: 401, json: { error: "sign-in" } }));
  await page.goto("/ja?waitlist=auth-error");
  await expect(page).toHaveURL(/\/ja\/dashboard$/);
  await expect(page.getByRole("alert").filter({ hasText: waitlistCopy.ja["auth-error"] })).toBeVisible();
});

test("the dashboard explains how to configure the local API", async ({ page }) => {
  await page.route("**/api/waitlist", route => route.fulfill({
    status: 503, json: { error: "unconfigured", missing: ["RXLAB_CLIENT_ID", "SESSION_SECRET"] },
  }));
  await page.goto("/dashboard");
  await expect(page.getByText("Add RXLAB_CLIENT_ID, SESSION_SECRET to website/.env")).toBeVisible();
});

test("a failed ZIP upload can be retried, an invalid file never uploads", async ({ page }) => {
  let attempts = 0;
  await page.route("**/api/waitlist", route => route.fulfill({ json: account }));
  await page.route("**/api/waitlist/upload", route => {
    attempts++;
    return route.fulfill({ status: 503, json: { error: "unavailable" } });
  });
  await page.goto("/dashboard");
  await page.getByRole("button", { name: "Share a design" }).first().click();
  const dialog = page.getByRole("dialog");
  const input = dialog.locator('input[accept*=".zip"]');
  await input.setInputFiles({ name: "broken.zip", mimeType: "application/zip", buffer: readFileSync(new URL("../package.json", import.meta.url)) });
  await expect(dialog.getByRole("alert")).toContainText("Choose one complete");
  expect(attempts).toBe(0);
  await input.setInputFiles(archive);
  await dialog.getByRole("button", { name: "Submit design" }).click();
  await expect(dialog.getByRole("alert")).toContainText("Couldn’t save");
  expect(attempts).toBe(1);
  await expect(dialog.getByText("Voice Pad.vibehardware")).toBeVisible();
  await dialog.getByRole("button", { name: "Remove design" }).click();
  await expect(dialog.getByRole("button", { name: "Submit design" })).toBeDisabled();
});
