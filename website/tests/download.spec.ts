import { expect, test } from "@playwright/test";
import { repositoryUrl, route, translations, type Locale } from "../app/locales";

const feed = "https://update.vibehardware.dev/appcast.xml*";
const latest = `${repositoryUrl}/releases/latest/download/VibeHardware.dmg`;
const dmg = (version: string) => `${repositoryUrl}/releases/download/v${version}/VibeHardware.dmg`;

function appcast(version: string, url = dmg(version)) {
  return {
    contentType: "application/xml",
    headers: { "Access-Control-Allow-Origin": "*" },
    body: `<rss xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
      <channel><item>
        <sparkle:version>912</sparkle:version>
        <sparkle:shortVersionString>${version}</sparkle:shortVersionString>
        <enclosure url="${url}" />
      </item></channel>
    </rss>`,
  };
}

test("the hero and showcase share one Mac release check and update together", async ({ page }) => {
  await page.clock.install();
  let release = appcast("2.3.4");
  let checks = 0;
  await page.route(feed, request => {
    checks++;
    return request.fulfill(release);
  });
  await page.goto("/");
  const links = page.getByRole("link", { name: /Download for macOS/ });
  async function expectRelease(version?: string) {
    const text = translations.en.download + (version ? "v" + version : "");
    await expect(links).toHaveText([text, text]);
    for (const link of await links.all()) {
      await expect(link).toHaveAttribute("href", version ? dmg(version) : latest);
    }
  }
  await expectRelease("2.3.4");

  release = appcast("2.4.0");
  await page.clock.fastForward(60_000);
  await expectRelease("2.4.0");
  expect(checks).toBe(2);

  release = appcast("2.5.0", "https://example.org/VibeHardware.dmg");
  await page.clock.fastForward(60_000);
  await expectRelease();
});

for (const locale of Object.keys(translations) as Locale[]) {
  test(`${locale} keeps a usable Mac download on small screens when the feed fails`, async ({ page }) => {
    await page.setViewportSize({ width: 320, height: 568 });
    await page.route(feed, request => request.abort());
    const failed = page.waitForEvent("requestfailed", req => req.url().startsWith(feed.slice(0, -1)));
    await page.goto(route(locale));
    await failed;
    const links = page.getByRole("link", { name: translations[locale].download, exact: true });
    await expect(links).toHaveCount(2);
    await expect(links.first()).toHaveAttribute("href", latest);
    await expect(links.first()).toBeInViewport({ ratio: 1 });
    await expect(page.getByRole("navigation", { name: translations[locale].layers })).toBeInViewport({ ratio: 1 });
    const showcase = page.locator('[aria-labelledby="showcase-title"]').getByRole("link", { name: translations[locale].download });
    await expect(showcase).toHaveAttribute("href", latest);
    await showcase.scrollIntoViewIfNeeded();
    await expect(showcase).toBeInViewport({ ratio: 1 });
  });
}
