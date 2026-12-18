// Run with `bun scripts/social.ts` on a machine with CJK fonts and
// Playwright Chromium. Set CHANNEL=chrome to use installed Google Chrome.
import { mkdir, readFile } from "node:fs/promises";
import { fileURLToPath } from "node:url";
import { chromium } from "@playwright/test";

const titles = {
  en: ["Hardware,", "in motion", "."],
  "zh-CN": ["硬件设计，", "动起来", "。"],
  "zh-TW": ["硬體設計，", "動起來", "。"],
  ja: ["ハードウェアに", "動きを", "。"],
};

const publicDir = new URL("../public/", import.meta.url);
await mkdir(new URL("og/", publicDir), { recursive: true });
const encode = (url: URL) => readFile(url, "base64");
const [inter, mono, face, tray] = await Promise.all([
  encode(new URL(import.meta.resolve("@fontsource-variable/inter/files/inter-latin-wght-normal.woff2"))),
  encode(new URL(import.meta.resolve("@fontsource/ibm-plex-mono/files/ibm-plex-mono-latin-500-normal.woff2"))),
  encode(new URL("pad/face.webp", publicDir)),
  encode(new URL("pad/tray.webp", publicDir)),
]);

// Project the amplitude bars into the same plane as the Voice Pad screen.
const wave = [4, 7, 4, 9, 16, 10, 17, 29, 14, 7, 12, 21, 42, 54, 37, 18, 9,
  14, 26, 35, 23, 16, 8, 6, 14, 26, 13, 8, 11, 5, 4];
const bars = wave.map((h, i) =>
  `<rect x="${6.2 * (i - 15) - 1.8}" y="${-h / 2}" width="3.6" height="${h}" rx="1.8"/>`
).join("");

const browser = await chromium.launch({ channel: process.env.CHANNEL });
try {
  const page = await browser.newPage({ viewport: { width: 1200, height: 630 } });
  for (const [lang, [line1, line2, period]] of Object.entries(titles)) {
    await page.setContent(`<!doctype html><html lang="${lang}"><meta charset="utf-8">
      <style>
        @font-face { font-family: Inter; font-weight: 100 900; src: url(data:font/woff2;base64,${inter}); }
        @font-face { font-family: Plex; src: url(data:font/woff2;base64,${mono}); }
        body { background: #f7f7f4; color: #1b1c1a; margin: 0; font-family: Inter, "PingFang SC", sans-serif; }
        :lang(zh-TW) body { font-family: Inter, "PingFang TC", sans-serif; }
        :lang(ja) body { font-family: Inter, "Hiragino Sans", sans-serif; }
        main { position: absolute; inset: 0 0 0 410px; display: grid; place-items: center; }
        main::before {
          content: ""; position: absolute; inset: 0;
          background: radial-gradient(#c3c3bb 1px, transparent 1.2px) 50% 50% / 20px 20px;
          mask-image: radial-gradient(ellipse 68% 70%, black 40%, transparent 86%);
        }
        figure { position: relative; margin: 0; left: 32px; top: -11px; width: 696px; aspect-ratio: 5 / 4; }
        img, svg { position: absolute; inset: 0; width: 100%; }
        img:first-child { filter: drop-shadow(-3px 7px 6px #211b1442) drop-shadow(0 19px 18px #312d2345); }
        svg { filter: drop-shadow(0 0 4px #56ffb884); }
        header, footer { position: absolute; left: 66px; display: flex; align-items: center; }
        header { top: 62px; font-size: 32px; font-weight: 700; letter-spacing: -.05em; }
        i { transform: skewX(-19deg); width: 8px; height: 26px; background: currentColor; margin-right: 4px; }
        i:last-of-type { margin-right: 17px; background: #ff591f; }
        h1 { position: absolute; left: 59px; top: 50%; transform: translateY(-50%); margin: 0;
          font-size: 90px; font-weight: 700; letter-spacing: -.055em; line-height: 1.02; }
        :lang(zh) h1 { font-size: 88px; letter-spacing: -.025em; line-height: 1.17; }
        :lang(ja) h1 { font-size: 61px; letter-spacing: -.025em; line-height: 1.3; }
        span { color: #ff591f; }
        footer { bottom: 68px; font: 20px Plex; letter-spacing: .03em; color: #555751; }
        footer span { margin: 0 13px; }
      </style>
      <main>
        <figure>
          <img src="data:image/webp;base64,${tray}">
          <img src="data:image/webp;base64,${face}">
          <svg viewBox="0 0 840 672">
            <g fill="#85ffca" transform="matrix(.866 -.315 .5 .545 259 291)">${bars}</g>
          </svg>
        </figure>
      </main>
      <header><i></i><i></i><i></i>VibeHardware</header>
      <h1>${line1}<br>${line2}<span>${period}</span></h1>
      <footer>macOS <span>+</span> iOS</footer>
    </html>`);
    await page.evaluate(() => Promise.all([document.fonts.ready, ...Array.from(document.images, i => i.decode())]));
    await page.screenshot({ path: fileURLToPath(new URL(`og/${lang}.png`, publicDir)) });
  }
} finally {
  await browser.close();
}
