import type { Locale } from "../app/locales";
import type { Layer } from "@motionswift/wasm";

import { filmCopy } from "./filmCopy";
import { timerModel } from "./timerModel";

export type TimerLayer = Omit<Layer, "id" | "name" | "from" | "duration" | "expressions">;

// The cut points and camera moves follow Demo/Source/main.swift. Every shot
// is a function of the soundtrack position so scrubbing needs no prior frames.
export const fps = 30;
export const duration = 90 * fps;
const ink = "#10191d", green = "#83f7cc", red = "#ff6336", paper = "#f4f1e8";
const white = "#ffffff", mist = "#adc1c1", line = "#314045";
const sans = '"Inter Variable", system-ui, sans-serif';
const mono = '"IBM Plex Mono", monospace';

function ease(time: number, start: number, length: number) {
  const u = Math.max(0, Math.min(1, (time - start) / length));
  return u * u * (3 - 2 * u);
}

export function timerScene(t: number, locale: Locale = "en") {
  const copy = filmCopy[locale] ?? filmCopy.en;
  const layers: Layer[] = [];
  let background = ink;
  const sec = 1500 - Math.floor(Math.max(0, t - 44.5));
  const progress = (start: number, length: number) => ease(t, start, length);
  // Reveal each translation over the same interval, regardless of its length.
  const type = (s: string, start: number, seconds: number) => s.slice(0, Math.max(0, Math.floor((t - start) / seconds * s.length)));

  function add(layer: TimerLayer) {
    if ((layer.opacity ?? 1) <= .001) return;
    layers.push({
      id: String(layers.length), name: layer.kind, from: 0, duration, expressions: {}, ...layer,
    });
  }

  function box(x: number, y: number, width: number, height: number, color: string, radius = 0, opacity = 1) {
    if (width > 0 && height > 0) add({ kind: "shape", x, y, width, height, color, radius, opacity });
  }

  function outline(x: number, y: number, width: number, height: number, radius: number, stroke: string, strokeWidth: number, opacity = 1) {
    add({ kind: "shape", x, y, width, height, radius, stroke, strokeWidth, opacity });
  }

  function image(src: string, x: number, y: number, width: number, height: number, radius = 0, opacity = 1) {
    add({ kind: "image", src, x, y, width, height, radius, opacity, fit: "fill" });
  }

  function text(value: string, x: number, y: number, size: number, color = white, weight = 500, align: Layer["align"] = "left", opacity = 1, face = sans) {
    if (!value) return;
    add({
      kind: "text", text: value, x, y: y - size * .6, color, align, opacity,
      font: weight + " " + size + "px " + face,
    });
  }

  function label(value: string, x: number, y: number, color = green, opacity = 1) {
    text(value, x, y, 13, color, 500, "left", opacity, mono);
  }

  function badge(value: string, x: number, y: number, width: number, bg = line, fg = white, opacity = 1) {
    box(x, y, width, 30, bg, 15, opacity);
    text(value, x + width / 2, y + 15, 13, fg, 650, "center", opacity);
  }

  function row(title: string, value: string, x: number, y: number, width: number, color: string, opacity = 1) {
    text(title, x, y, 17, color, 500, "left", opacity);
    text(value, x + width, y, 16, color, 500, "right", opacity, mono);
    box(x, y + 19, width, 1, color, 0, opacity * .18);
  }

  function field(color: string) {
    background = color;
    image("/film/grid.svg", 0, 0, 960, 540, 0, .25);
  }

  function logo(x: number, y: number, size: number, color: string, opacity = 1) {
    for (let i = 0; i < 3; i++) {
      const points = [[0, 0], [30, 14], [60, 0], [60, 10], [30, 24], [0, 10]];
      add({
        kind: "shape", x, y: y + size * (i * .22 - .38), color: i ? color : red, opacity,
        points: points.map(([u, v]) => [u * size / 76, v * size / 76]),
      });
    }
    text("VibeHardware", x + 1.08 * size, y, size, color, 740, "left", opacity);
  }

  function wave(x: number, y: number, count: number) {
    for (let i = 0; i < count; i++) {
      const pulse = Math.sin(i * .27 + t * 4) * Math.cos(i * .1 - t * 6);
      const h = 4 + 25 * Math.abs(pulse) * Math.sin(Math.PI * i / count);
      box(x + i * 5, y - h / 2, 3, h, green, 1.5);
    }
  }

  function tap(x: number, y: number, at: number) {
    if (t < at - .45 || t > at + .8) return;
    const p = progress(at - .45, .45);
    const alpha = 1 - progress(at + .14, .64);
    const cx = x + 35 * (1 - p), cy = y + 50 * (1 - p);
    box(cx - 18, cy - 18, 36, 36, ink, 18, alpha * .25);
    box(cx - 13, cy - 13, 26, 26, white, 13, alpha * .92);
    const r = 16 + 52 * progress(at, .8);
    outline(x - r, y - r, 2 * r, 2 * r, r, white, 3, alpha * p);
  }

  function windowFrame(tab: string, sidebar: number) {
    background = "#adc8be";
    for (let i = 1; i <= 8; i++) {
      box(34 - i, 30, 892 + 2 * i, 451 + i * 2, ink, 17 + i, .035);
    }
    box(34, 28, 892, 449, "#202b30", 17);
    box(34, 77, 892, 400, ink, 17);
    box(34, 77, 892, 24, ink);
    box(34, 77, sidebar, 400, "#172327", 17);
    box(34, 77, sidebar, 24, "#172327");
    box(34 + sidebar - 18, 77, 18, 400, "#172327");
    ["#ff6159", "#ffbf32", "#29cc42"].forEach((c, i) => box(53 + 18 * i, 47, 12, 12, c, 6));
    badge(copy.pair, 796, 38, 110);
    image("/film/grid.svg", 34 + sidebar, 77, 892 - sidebar, 400, 0, .3);
    text("VibeHardware", 124, 53, 16, white, 700);
    text(copy.focus + "    /    " + tab, 480, 53, 15, paper, 600, "center");
  }

  function design() {
    windowFrame(copy.design, 306);
    wave(189, 156, 24);
    text(copy.designAgent, 60, 112, 21, white, 700);
    label(copy.voiceInput, 60, 156);
    copy.designLines.forEach((s, i) => {
      const line = type(s, [15, 17.2, 18.4, 19.2][i], [1.3, 1.2, .8, .65][i]);
      text(line, 60, 199 + i * 27, 19, paper);
    });
    const parts = ["Raspberry Pi Pico", copy.display, copy.button, copy.harness];
    parts.forEach((s, i) => {
      const a = progress([16.5, 18.4, 19.8, 22.2][i], .4);
      const y = 327 + i * 34 + 10 * (1 - a);
      box(63, y - 6, 12, 12, green, 6, a);
      text(s, 88, y, 16, paper, 500, "left", a);
    });
    label(copy.assembly3d, 371, 112, mist);
    const gap = progress(20.15, 1.46) - progress(24.4, 1.75);
    const reveal = progress(15.4, 1.1);
    if (reveal > 0) timerModel(add, {
      x: 630, y: 263 + 30 * (1 - reveal), size: (376 - 82 * gap) * (.7 + .3 * reveal),
      angle: -.48 + .095 * (t - 15), tilt: 1.21 - .67 * gap, gap: .89 * gap,
      inside: t < 20.23, cables: t >= 17.75,
    });
    if (reveal < 1) box(345, 133, 572, 273, ink, 0, 1 - reveal);
    badge(t < 20.23 ? copy.electronics : t < 25.4 ? copy.exploded : copy.assembled,
      553, 409, 154, line, green);
  }

  function firmware() {
    windowFrame(copy.firmware, 443);
    const running = t >= 29;
    if (running) box(48, 283, 410, 24, "#244a44", 5);
    label("main.py    /    MicroPython", 62, 112);
    const code = [
      "from machine import Pin", "from time import sleep", "from oled import display_time",
      "start = Pin(15, Pin.IN, Pin.PULL_UP)", "seconds = 25 * 60", "",
      "while start.value():", "    sleep(0.01)", "",
      "while seconds > 0:", "    display_time(seconds)", "    sleep(1)", "    seconds -= 1",
    ];
    code.forEach((s, i) => {
      const y = 151 + i * 24;
      text(String(i + 1), 79, y, 13, "#799793", 500, "right", 1, mono);
      text(s, 94, y, 15, /^(from|while)/.test(s) ? green : paper, 500, "left", 1, mono);
    });
    timerModel(add, { x: 702, y: 234, size: 338, angle: .24 - .06 * (t - 26), tilt: .88 });
    badge(running ? "■    " + copy.stop : "▶    " + copy.run, 637, 365, 130, green, ink);
    tap(702, 380, 29);
    label(running ? copy.waiting : copy.ready, 530, 430, running ? green : mist);
  }

  function pairing() {
    field(ink);
    wave(62, 395, 58);
    label(copy.local, 58, 70);
    text(copy.scan, 56, 192, 51, white, 730);
    text("iPhone  ↔  Mac", 58, 254, 29, mist);
    box(520, 80, 355, 355, white, 31);
    const paired = progress(35.25, .6);
    if (paired < 1) {
      image("/film/pair.png", 553, 113, 289, 289);
      box(506, 105 + 306 * progress(32.65, 2.45), 383, 5, "#01da9f", 2, 1 - paired);
    }
    box(520, 80, 355, 355, green, 31, paired);
    text("✓", 697, 220, 121, ink, 700, "center", paired);
    text(copy.connected, 697, 330, 32, ink, 700, "center", paired);
  }

  function phone(x: number, y: number, w: number, wide = 0) {
    const h = w / 2;
    const rim = w * .016;
    const r = w * .064;
    const cx = x + w / 2, cy = y + h / 2;
    box(x - rim, y - rim, w + rim * 2, h + rim * 2, "#969d9e", r + rim);
    box(x - rim + 2, y - rim + 2, w + rim * 2 - 4, h + rim * 2 - 4, "#050609", r + rim - 2);
    image("/film/desk.jpg", x, y, w, h, r);
    box(x + .02 * w, cy - .07 * w, .036 * w, .14 * w, "#030303", .018 * w);
    box(cx - w * .1, y + h - 12, w * .2, 4, white, 2);
    const placed = progress(38, 1.1);
    if (placed < 1) {
      outline(x + w * .23, y + h * .27, w * .54, h * .45, 33, white, 2.5, 1 - placed);
      badge(copy.place, cx - 72, y + h * .79, 144, white, ink, 1 - placed);
      tap(cx, y + h * .79 + 15, 38);
    }
    if (placed > 0) {
      const size = w * (.43 + .12 * placed);
      const tx = cx + Math.sin(t * .85) * .014 * w, ty = cy + .027 * w - 36 * (1 - placed);
      const angle = .055 * Math.sin(t), tilt = .97 + .03 * Math.sin(t);
      const at = t < 52 ? 44.5 : 63.4;
      const press = progress(at - .1, .14) - progress(at + .12, .2);
      timerModel(add, { x: tx, y: ty, size, angle, tilt, wide, press, sec });
      // Follow the projected center of the moving button.
      tap(tx + size * .294 * Math.cos(angle),
        ty - size * (.185 * Math.cos(tilt) + .294 * Math.sin(angle) * Math.sin(tilt)), at);
    }
    badge("●   " + copy.macConnected, x + 40, y + 16, 145, ink, green);
    badge("ARKit    /    1 : 1", x + w - 159, y + 16, 124, ink, paper);
  }

  function simulator() {
    field(paper);
    const p = progress(41.4, .64);
    phone(97 + 66 * p, 64 - 31 * p, 766 - 132 * p);
    if (p > 0) {
      const y = 376 + 12 * (1 - p);
      box(153, y, 654, 70, ink, 18, p);
      label(copy.simulator, 179, y + 22, green, p);
      text(t < 44.5 ? copy.waitingButton : copy.countdown, 179, y + 46, 16, white, 600, "left", p);
      label(t < 44.5 ? copy.high : copy.pressReceived, 410, y + 35, white, p);
      const clock = Math.floor(sec / 60) + ":" + String(sec % 60).padStart(2, "0");
      text(clock, 779, y + 35, 34, green, 500, "right", p, mono);
    }
  }

  function liveChat() {
    field(ink);
    label(copy.camera, 47, 61);
    phone(43, 123, 540, progress(59, 1.05));
    box(610, 43, 314, 411, "#1c292e", 23);
    text("Codex Live", 636, 83, 26, white, 720);
    label(copy.video, 636, 121);
    if (t < 63.6) {
      wave(636, 167, 51);
      copy.chatLines.forEach((s, i) => {
        const line = type(s, [52, 53, 56.3, 57.2][i], [.85, .75, .65, .55][i]);
        text(line, 636, 210 + i * 30, 24, white, 630);
      });
      const a = progress(58.7, .45);
      box(634, 346, 262, 75, "#304446", 13, a);
      text(copy.buttonDiameter, 653, 369, 16, mist, 500, "left", a);
      text("12 mm  →  18 mm", 653, 397, 22, green, 500, "left", a, mono);
    } else {
      text(copy.button, 636, 179, 25, white, 660);
      row(copy.diameter, "18 mm", 636, 232, 257, paper);
      row(copy.input, "GP15", 636, 280, 257, paper);
      row(copy.mode, copy.pullUp, 636, 328, 257, paper);
      badge("✓    " + copy.connected, 636, 386, 150, green, ink);
    }
  }

  function estimate() {
    field(paper);
    label(copy.partsList, 58, 62, ink);
    text(copy.estimate, 56, 124, 43, ink, 720);
    const items = [
      ["Raspberry Pi Pico", "$4.00"], [copy.display, "$5.50"], [copy.largeButton, "$1.20"],
      [copy.wires, "$0.80"], [copy.filament, "$1.00"],
    ];
    items.forEach(([name, cost], i) => {
      const p = progress(65.75 + i * .23, .54);
      row(name, cost, 61, 191 + i * 42 + 12 * (1 - p), 320, ink, p);
    });
    const a = progress(67, .6);
    text(copy.total, 61, 426, 22, ink, 700, "left", a);
    text("$12.50", 381, 426, 33, ink, 700, "right", a, mono);
    timerModel(add, { x: 671, y: 269, size: 432, angle: .32 - .11 * (t - 66), tilt: .95, wide: 1, sec });
  }

  function assembly() {
    field(ink);
    const p = progress(71.12, 1.85) - progress(80.32, 2.12);
    timerModel(add, {
      x: 303, y: 245, size: 438 - 71 * p, angle: -.36 + .058 * (t - 71),
      tilt: .98 - .55 * p, gap: 1.04 * p, wide: 1, sec,
    });
    label(copy.assembly, 616, 86);
    const a = progress(75.45, .6);
    text(a < .5 ? copy.inspect : copy.layered, 613, 146, 40, white, 700);
    const parts = a < .5 ? copy.layers : copy.instructions;
    parts.forEach((s, i) => {
      const u = progress(71.2 + i * .31, .61);
      const x = 616 + 20 * (1 - u), y = 218 + i * 41;
      label("0" + (i + 1), x, y, green, u);
      text(s, x + 42, y, 19, white, 500, "left", u);
    });
    badge(t < 79.3 ? copy.exportFile : "✓    " + copy.saved, 614, 401, 250, green, ink, a);
    tap(744, 416, 79.23);
  }

  if (t < 8) {
    field(paper);
    const p = progress(.6, 3.2), a = progress(2.3, .65);
    timerModel(add, {
      x: 475 + 174 * p, y: 262, size: 625 - 142 * p, angle: -.49 + .06 * t, tilt: .74 + .23 * p,
    });
    label(copy.concept, 57, 80, ink, a);
    text(copy.oneButton, 56, 211, 44, ink, 730, "left", a);
    text(copy.minutes, 56, 266, 44, ink, 730, "left", a);
    box(58, 325, 200 * progress(4, 2.4), 5, red, 2);
    logo(57, 423, 25, ink, a);
  } else if (t < 15) {
    const p = progress(10, .85);
    const size = 60 - 26 * p;
    logo(480 - 4.1 * size, 266 - 170 * p, size, white);
    if (p > 0) {
      const dy = 21 * (1 - p);
      text(copy.question, 480, 212 + dy, 44, white, 710, "center", p);
      box(172, 284 + dy, 616, 111, "#1e2b2f", 22, p);
      outline(172, 284 + dy, 616, 111, 22, "#405654", 1, p);
      text(type(copy.prompt, 11, 1.9), 202, 318, 22, paper);
      badge(copy.newProject, 202, 348 + dy, 108, line, white, p);
      if (p === 1) wave(620, 365, 20);
      box(730, 345 + dy, 40, 40, red, 20, p);
      text("↑", 750, 365 + dy, 26, white, 600, "center", p);
      tap(750, 365, 14.6);
    }
  } else if (t < 26.5) design();
  else if (t < 32) firmware();
  else if (t < 37) pairing();
  else if (t < 52) simulator();
  else if (t < 65.75) liveChat();
  else if (t < 71) estimate();
  else if (t < 82.5) assembly();
  else {
    field(paper);
    const p = progress(82.5, 1.2);
    timerModel(add, {
      x: 695, y: 264, size: 411 + 15 * p, angle: -.19 + .045 * (t - 83), tilt: .93 + .07 * p,
      wide: 1, sec,
    });
    const dy = 15 * (1 - p);
    label(copy.outro, 56, 136 + dy, ink, p);
    logo(56, 225 + dy, 44, ink, p);
    text(copy.tagline, 56, 310 + dy, 24, ink, 500, "left", p);
    box(57, 373, 173 * progress(84, 2.5), 5, red, 2);
  }
  return { background, layers };
}
