import { test, expect } from "@playwright/test";
import { readdirSync, readFileSync, statSync } from "node:fs";
import { join } from "node:path";
import { fileURLToPath } from "node:url";
import { prepareDesign, validateDesign } from "../lib/design.js";
import { waitlistCopy } from "../components/waitlistCopy.js";

const folder = fileURLToPath(new URL("../../Demo/Button Display/Button Display.vibehardware", import.meta.url));

// Package the demo exactly as the browser uploads it, including its custom USDZ model.
function files(dir, prefix) {
  return readdirSync(dir).flatMap(name => {
    const path = join(dir, name);
    if (statSync(path).isDirectory()) return files(path, prefix + name + "/");
    const file = new File([readFileSync(path)], name);
    Object.defineProperty(file, "webkitRelativePath", { value: prefix + name });
    return [file];
  });
}
const { bytes } = await prepareDesign(files(folder, "Button Display.vibehardware/"));

const accepted = {
  id: "8f0e3c4a-0b6d-4c47-9a4e-1f2b3c4d5e6f", name: "Button Display.vibehardware", status: "accepted",
  note: "Ready for the first assembly batch.", size: bytes.length,
  createdAt: "2026-12-10T09:00:00Z", updatedAt: "2026-12-16T12:30:00Z",
};
const received = {
  id: "1a2b3c4d-5e6f-4a1b-8c2d-3e4f5a6b7c8d", name: "Voice Pad.vibehardware", status: "received",
  note: null, size: 52000, createdAt: "2026-12-17T09:00:00Z", updatedAt: "2026-12-17T09:00:00Z",
};

for (const [locale, copy] of Object.entries(waitlistCopy)) {
  test("signed-out visitors are asked to sign in and return to the dashboard in " + locale, async ({ page }) => {
    await page.setViewportSize({ width: 360, height: 780 });
    await page.route("**/api/waitlist", route => route.fulfill({ status: 401, json: { error: "sign-in" } }));
    await page.goto(locale === "en" ? "/dashboard" : "/" + locale + "/dashboard");
    await expect(page.getByRole("heading", { level: 1, name: copy.dashboard })).toBeVisible();
    await expect(page.getByRole("link", { name: copy.login }))
      .toHaveAttribute("href", "/api/auth/login?locale=" + locale);
    expect(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth)).toBe(true);
  });
}

test("list every design with its status, then open one in the page", async ({ page }) => {
  const errors = [];
  page.on("pageerror", error => errors.push(error.message));
  let downloads = 0;
  await page.route("**/api/waitlist", route => route.fulfill({
    json: { email: "maker@example.com", limit: 20, designs: [received, accepted] },
  }));
  await page.route("**/api/waitlist/" + accepted.id, route => {
    downloads++;
    return route.fulfill({ body: Buffer.from(bytes), headers: { "Content-Type": "application/zip" } });
  });
  await page.goto("/dashboard?waitlist=open");
  await expect(page.getByText("2 of 20 designs")).toBeVisible();
  expect(new URL(page.url()).search).toBe("");
  const rows = page.getByRole("listitem");
  await expect(rows).toHaveCount(2);
  await expect(rows.nth(0)).toContainText("Voice Pad.vibehardware");
  await expect(rows.nth(0)).toContainText("Received");
  await expect(rows.nth(1)).toContainText("Accepted");
  await expect(rows.nth(1)).toContainText(accepted.note);

  await rows.nth(1).getByRole("button").click();
  const dialog = page.getByRole("dialog", { name: accepted.name });
  await expect(dialog.getByText("Your design is ready for assembly when we open orders.")).toBeVisible();
  await expect(dialog.getByText(accepted.note)).toBeVisible();
  await expect(dialog.getByText("8 parts · 7 wires")).toBeVisible();
  await expect(dialog.getByRole("link", { name: "Download ZIP" })).toHaveAttribute("href", "/api/waitlist/" + accepted.id);
  expect(downloads).toBe(1);
  // Only the selected tab is shown.
  await expect(dialog.getByRole("slider")).toBeHidden();
  await expect(dialog.getByText("let button")).toBeHidden();

  await dialog.getByRole("tab", { name: "Assembly" }).click();
  const steps = dialog.getByRole("tabpanel", { name: "Assembly" }).getByRole("button");
  await expect(steps).toHaveCount(15);
  await expect(steps.first()).toContainText("Place the base on a flat surface.");
  await steps.filter({ hasText: "Seat the Pico" }).click();
  await expect(dialog.getByRole("tab", { name: "3D preview" })).toHaveAttribute("aria-selected", "true");
  await expect(dialog.getByText("Step 3 · Controller")).toBeVisible();
  await expect(dialog.getByText(accepted.note)).toBeHidden();
  await dialog.getByRole("slider").fill("1");

  await dialog.getByRole("tab", { name: "Firmware" }).click();
  await expect(dialog.getByText("let button = Input(pin: 14, pull: .up)")).toBeVisible();
  expect(errors).toEqual([]);
});

test("share another design from the dashboard and open it right away", async ({ page }) => {
  let state = { email: "maker@example.com", limit: 20, designs: [] };
  const url = "https://test.r2.cloudflarestorage.com/bucket/pending/new.zip";
  let uploaded;
  await page.route("**/api/waitlist", route => {
    if (route.request().method() === "POST") {
      const design = { ...accepted, id: route.request().postDataJSON().id, status: "received", note: null,
        updatedAt: accepted.createdAt };
      state = { ...state, designs: [design] };
      return route.fulfill({ json: { ...state, design } });
    }
    return route.fulfill({ json: state });
  });
  await page.route("**/api/waitlist/upload", route =>
    route.fulfill({ json: { url, id: "2b3c4d5e-6f7a-4b8c-9d0e-1f2a3b4c5d6e" } }));
  await page.route(url, route => {
    uploaded = validateDesign(new Uint8Array(route.request().postDataBuffer()));
    return route.fulfill({ status: 200, headers: { "Access-Control-Allow-Origin": "*" } });
  });
  await page.route("**/api/waitlist/2b3c4d5e-*", route => route.fulfill({ body: Buffer.from(bytes) }));
  await page.goto("/ja/dashboard");
  const copy = waitlistCopy.ja;
  await expect(page.getByText(copy.empty)).toBeVisible();
  await page.getByRole("button", { name: copy.share }).first().click();
  const dialog = page.getByRole("dialog", { name: copy.upload });
  await dialog.locator("input[webkitdirectory]").setInputFiles(folder);
  await dialog.getByRole("button", { name: copy.join }).click();
  await expect(page.getByRole("dialog", { name: accepted.name })).toBeVisible();
  expect(uploaded).toBe(accepted.name);
  await expect(page.getByRole("status").filter({ hasText: copy.saved })).toBeVisible();
  await page.keyboard.press("Escape");
  await expect(page.getByRole("listitem")).toHaveCount(1);
  await expect(page.getByRole("listitem")).toContainText(copy.status.received[0]);
});
